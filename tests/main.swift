import Foundation

var failed = 0
func expect(_ condition: Bool, _ name: String) {
    print("\(condition ? "ok  " : "FAIL") \(name)")
    if !condition { failed += 1 }
}

func make(_ number: Int = 1, head: String = "a", base: String = "main", conflict: PullRequest.Conflict = .none,
          mergeState: String = "CLEAN", review: String? = "APPROVED", checks: [Check] = [],
          claude: ClaudeReview? = nil) -> PullRequest {
    PullRequest(id: "\(number)", number: number, title: "T", url: URL(string: "https://github.com/o/r/pull/\(number)")!,
                repo: "o/r", head: head, base: base, defaultBranch: "main", isDraft: false, updatedAt: .distantPast,
                conflict: conflict, mergeState: mergeState, reviewDecision: review, openThreads: 0,
                checks: checks, checksFailedOverall: false, claude: claude)
}
func check(_ id: Int, _ name: String, _ state: Check.State) -> Check {
    Check(id: "\(id)", runID: id, name: name, workflow: "CI", state: state)
}
func category(_ pr: PullRequest, _ all: [PullRequest] = []) -> Category { status(of: pr, in: all + [pr]).category }
func alerts(_ old: PullRequest?, _ new: PullRequest) -> [String] {
    changes(from: old, to: new, oldAll: old.map { [$0] } ?? [], newAll: [new]).map(\.title)
}

let red = make(checks: [check(1, "api", .failed), check(2, "✅ CI result", .failed)])
let running = make(mergeState: "BLOCKED", checks: [check(3, "api", .running)])
let bottom = make(1, head: "a"), top = make(2, head: "b", base: "a")

expect(category(make()) == .ready, "approved and clean is ready")
expect(category(make(conflict: .conflicting)) == .needsYou, "a conflict needs you")
expect(category(make(conflict: .checking)) == .waiting, "an unknown conflict state is never ready")
expect(category(running) == .running, "running checks")
expect(category(top, [bottom]) == .waiting, "a stacked PR is not ready before its parent")
expect(red.failures.map(\.name) == ["api"], "the gate job is hidden behind the real failure")
expect(make(checks: [check(2, "CI result", .failed)]).failures.count == 1, "a gate job failing alone still shows")
expect(stack(containing: top, in: [top, bottom]).map(\.number) == [1, 2], "stack runs from the bottom up")

expect(alerts(running, red) == ["api failed"], "a new failure alerts")
expect(alerts(red, red).isEmpty, "an unchanged failure stays quiet")
expect(alerts(red, make(checks: [check(9, "api", .failed)])) == ["api failed"], "a rerun that fails again alerts")
expect(alerts(running, make()) == ["Ready to merge"], "ready alerts")
let conflicted = make(conflict: .conflicting)
let rechecking = remembering(make(conflict: .checking), previous: conflicted)
expect(alerts(rechecking, conflicted).isEmpty, "a conflict does not alert again after GitHub rechecks it")

expect(usefulFailureLines(["[xUnit.net 00:00:13.46]     A.B [FAIL]", "Process completed with exit code 1."]) == ["A.B [FAIL]"],
       "failure lines drop the noise")

let table = """
2026-12-23T22:33:28.6650343Z ├──────┼──────┤
2026-12-23T22:33:28.6650343Z │ domutils │ CVE-1 │ HIGH │ needs 4.1.0 │
2026-12-23T22:33:28.6650343Z │          │       │      │ more words  │
2026-12-23T22:33:28.6650343Z ##[error]Process completed with exit code 1.
"""
expect(failureLines(fromLog: table) == ["domutils · CVE-1 · HIGH · needs 4.1.0"], "a scanner table reads as plain lines")
expect(failureLines(fromLog: "2026-12-15T22:34:56.2Z 2026-12-15 22:34:56 [ERROR]   Lint errors") == ["Lint errors"],
       "a log with only [ERROR] lines still gives a reason")

let json = """
{"data":{"search":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[{"id":"x","number":7,"title":"T",
"url":"https://github.com/o/r/pull/7","isDraft":false,"updatedAt":"2026-12-23T22:00:00Z","mergeable":"UNKNOWN",
"mergeStateStatus":"UNKNOWN","reviewDecision":null,"headRefName":"a","baseRefName":"main",
"repository":{"nameWithOwner":"o/r","defaultBranchRef":{"name":"main"}},"reviewThreads":{"nodes":[{"isResolved":false}]},
"comments":{"nodes":[{"author":{"login":"claude"},"url":"https://github.com/c","updatedAt":"2026-12-23T21:00:00Z","body":"| Verdict | 🟡 |"},
{"author":{"login":"someone"},"url":"https://github.com/d","updatedAt":"2026-12-23T21:30:00Z","body":"| Verdict | 🔴 |"}]},
"commits":{"nodes":[{"commit":{"committedDate":"2026-12-23T20:00:00Z","statusCheckRollup":{"state":"SUCCESS","contexts":{"nodes":[
{"__typename":"CheckRun","databaseId":2,"name":"api","status":"COMPLETED","conclusion":"SUCCESS"},
{"__typename":"CheckRun","databaseId":1,"name":"api","status":"COMPLETED","conclusion":"CANCELLED"},
{"__typename":"StatusContext","context":"deploy","state":"PENDING","targetUrl":null}]}}}}]}}]}}}
"""
let parsed = PullRequest(try GraphQLResponse.decode(Data(json.utf8)).data!.search.nodes[0]!)
expect(parsed.checks.map(\.state) == [.passed, .running], "an older run of the same check is ignored")
expect(parsed.conflict == .checking, "UNKNOWN reads as checking")
expect(parsed.claude?.verdict == "🟡" && parsed.claude?.needsWork == true, "only the verdict from Claude counts")

exit(failed == 0 ? 0 : 1)
