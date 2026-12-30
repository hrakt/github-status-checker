import Foundation

struct Check: Codable, Equatable, Identifiable {
    enum State: String, Codable { case passed, failed, running, skipped }

    var id: String
    var runID: Int?
    var name: String
    var workflow: String?
    var state: State
    var url: URL?
}

struct ClaudeReview: Codable, Equatable {
    enum Color: String, CaseIterable {
        case green = "🟢", yellow = "🟡", orange = "🟠", red = "🔴"
    }

    var verdict: String
    var url: URL?
    var outdated: Bool

    var color: Color? { Color.allCases.first { verdict.contains($0.rawValue) } }
    var colorName: String { color.map { "\($0)" } ?? verdict }
    var needsWork: Bool { !outdated && color != .green }
}

struct PullRequest: Codable, Equatable, Identifiable {
    enum Conflict: String, Codable { case none, conflicting, checking }

    var id: String
    var number: Int
    var title: String
    var url: URL
    var repo: String
    var head: String
    var base: String
    var defaultBranch: String
    var isDraft: Bool
    var updatedAt: Date
    var conflict: Conflict
    var mergeState: String
    var reviewDecision: String?
    var openThreads: Int
    var checks: [Check]
    var checksFailedOverall: Bool
    var claude: ClaudeReview?
    var account: String?

    var isStacked: Bool { base != defaultBranch }
    var isRunning: Bool { checks.contains { $0.state == .running } }

    // An "all checks" gate job fails whenever another job does, so it is only
    // worth naming when it is the only failure in its workflow.
    var failures: [Check] {
        let failed = checks.filter { $0.state == .failed }
        return failed.filter { check in
            let isGate = check.name.lowercased().hasSuffix("result")
            return !isGate || !failed.contains { $0.id != check.id && $0.workflow == check.workflow }
        }
    }
}

enum Category: String, CaseIterable, Identifiable {
    case needsYou = "Needs you"
    case ready = "Ready to merge"
    case running = "Running"
    case waiting = "Waiting"

    var id: String { rawValue }
}

struct Reason: Equatable, Identifiable {
    enum Kind { case problem, good, info }

    var id: String
    var kind: Kind
    var text: String
    var url: URL?
    var check: Check?
}

struct Status: Equatable {
    var category: Category
    var reasons: [Reason]
}

func parent(of pr: PullRequest, in all: [PullRequest]) -> PullRequest? {
    guard pr.isStacked else { return nil }
    return all.first { $0.id != pr.id && $0.repo == pr.repo && $0.head == pr.base }
}

func stack(containing pr: PullRequest, in all: [PullRequest]) -> [PullRequest] {
    var chain = [pr]
    while let next = parent(of: chain[0], in: all), !chain.contains(where: { $0.id == next.id }) {
        chain.insert(next, at: 0)
    }
    var index = 0
    while index < chain.count {
        let current = chain[index]
        for child in all where parent(of: child, in: all)?.id == current.id {
            if !chain.contains(where: { $0.id == child.id }) { chain.append(child) }
        }
        index += 1
    }
    return chain
}

func status(of pr: PullRequest, in all: [PullRequest]) -> Status {
    var problems: [Reason] = []
    var notes: [Reason] = []

    if pr.conflict == .conflicting {
        problems.append(Reason(id: "conflict", kind: .problem, text: "Merge conflict with \(pr.base)", url: pr.url))
    }
    for check in pr.failures {
        problems.append(Reason(id: check.id, kind: .problem, text: "\(check.shortName) failed", url: check.url, check: check))
    }
    if pr.failures.isEmpty && pr.checksFailedOverall {
        problems.append(Reason(id: "checks", kind: .problem, text: "A check failed", url: pr.url.appendingPathComponent("checks")))
    }
    if pr.reviewDecision == "CHANGES_REQUESTED" {
        problems.append(Reason(id: "changes", kind: .problem, text: "A reviewer requested changes", url: pr.url))
    }
    if let claude = pr.claude {
        if claude.needsWork {
            problems.append(Reason(id: "claude", kind: .problem, text: "Claude review: \(claude.colorName)", url: claude.url))
        } else if claude.outdated {
            notes.append(Reason(id: "claude", kind: .info, text: "Claude review: \(claude.colorName), from before the latest commit", url: claude.url))
        } else {
            notes.append(Reason(id: "claude", kind: .good, text: "Claude review: green", url: claude.url))
        }
    }

    let approved = pr.reviewDecision == "APPROVED"
    if approved { notes.append(Reason(id: "approved", kind: .good, text: "Approved", url: pr.url)) }
    if approved && pr.mergeState == "BEHIND" {
        problems.append(Reason(id: "behind", kind: .problem, text: "Branch needs an update from \(pr.base)", url: pr.url))
    }
    if pr.openThreads > 0 {
        let noun = pr.openThreads == 1 ? "comment thread" : "comment threads"
        notes.append(Reason(id: "threads", kind: .info, text: "\(pr.openThreads) open \(noun)", url: pr.url))
    }
    if pr.isRunning {
        let count = pr.checks.filter { $0.state == .running }.count
        notes.append(Reason(id: "running", kind: .info, text: "\(count) \(count == 1 ? "check" : "checks") running", url: pr.url.appendingPathComponent("checks")))
    }
    if pr.isDraft { notes.append(Reason(id: "draft", kind: .info, text: "Draft", url: pr.url)) }
    if pr.reviewDecision == "REVIEW_REQUIRED" {
        notes.append(Reason(id: "review", kind: .info, text: "Needs review", url: pr.url))
    }
    if pr.conflict == .checking {
        notes.append(Reason(id: "checking", kind: .info, text: "GitHub is checking for conflicts", url: pr.url))
    }
    if let below = parent(of: pr, in: all) {
        notes.append(Reason(id: "parent", kind: .info, text: "Merge #\(below.number) first", url: below.url))
    } else if pr.isStacked {
        notes.append(Reason(id: "parent", kind: .info, text: "Targets \(pr.base), not \(pr.defaultBranch)", url: pr.url))
    }

    let reviewed = approved || pr.reviewDecision == nil
    let mergeable = pr.conflict == .none && ["CLEAN", "HAS_HOOKS", "UNSTABLE"].contains(pr.mergeState)
    let category: Category
    if !problems.isEmpty {
        category = .needsYou
    } else if pr.isRunning {
        category = .running
    } else if reviewed && mergeable && !pr.isDraft && !pr.isStacked {
        category = .ready
    } else {
        category = .waiting
        if notes.allSatisfy({ $0.kind == .good }) {
            notes.append(Reason(id: "blocked", kind: .info, text: "Blocked by the branch rules", url: pr.url))
        }
    }
    return Status(category: category, reasons: problems + notes)
}

struct Change: Equatable {
    var id: String
    var title: String
    var body: String
    var url: URL
    var check: Check?
}

func changes(from old: PullRequest?, to new: PullRequest, oldAll: [PullRequest], newAll: [PullRequest]) -> [Change] {
    var result: [Change] = []
    let label = "#\(new.number) \(new.title)"
    func add(_ kind: String, _ title: String, url: URL? = nil, check: Check? = nil) {
        result.append(Change(id: "\(new.id)-\(kind)", title: title, body: label, url: url ?? new.url, check: check))
    }

    if new.conflict == .conflicting && old?.conflict != .conflicting {
        add("conflict", "Merge conflict with \(new.base)")
    }
    let known = Set((old?.failures ?? []).map(\.id))
    let fresh = new.failures.filter { !known.contains($0.id) }
    if let first = fresh.first {
        let title = fresh.count == 1 ? "\(first.shortName) failed" : "\(fresh.count) checks failed"
        add("checks", title, url: first.url, check: first)
    }
    if new.reviewDecision == "CHANGES_REQUESTED" && old?.reviewDecision != "CHANGES_REQUESTED" {
        add("changes", "Changes requested")
    }
    if let claude = new.claude, claude.needsWork, old?.claude != claude {
        add("claude", "Claude review: \(claude.colorName)", url: claude.url)
    }
    let isReady = status(of: new, in: newAll).category == .ready
    let wasReady = old.map { status(of: $0, in: oldAll).category == .ready } ?? false
    if isReady && !wasReady {
        add("ready", "Ready to merge")
    } else if new.reviewDecision == "APPROVED" && old?.reviewDecision != "APPROVED" {
        add("approved", "Approved")
    }
    return result
}

// GitHub drops back to "unknown" after every push to the base branch. Keeping
// the last real answer in the saved copy stops the same conflict alerting twice.
func remembering(_ new: PullRequest, previous: PullRequest?) -> PullRequest {
    guard new.conflict == .checking, let previous else { return new }
    var copy = new
    copy.conflict = previous.conflict
    copy.mergeState = previous.mergeState
    return copy
}

func usefulFailureLines(_ messages: [String]) -> [String] {
    var seen = Set<String>()
    return messages.compactMap { message in
        let line = message
            .replacingOccurrences(of: #"\u{1B}\[[0-9;]*m"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^\s*\[xUnit\.net [^\]]*\]\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d \[ERROR\]\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let isNoise = line.isEmpty
            || line.hasPrefix("Process completed with exit code")
            || line.hasSuffix("has thrown an exception")
        guard !isNoise, seen.insert(line).inserted else { return nil }
        return String(line.prefix(400))
    }
}

func vulnerabilityLines(_ lines: [String]) -> [String] {
    var order: [String] = []
    var found: [String: (count: Int, fix: String)] = [:]
    var current: String?
    for line in lines where line.contains("│") {
        let cells = line.split(separator: "│", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }.dropFirst()
        guard let id = cells.firstIndex(where: { $0.hasPrefix("CVE-") || $0.hasPrefix("GHSA-") }), id > cells.startIndex else { continue }
        let package = cells[id - 1]
        if !package.isEmpty, cells.endIndex > id + 4 {
            let key = "\(package) \(cells[id + 3])"
            if found[key] == nil {
                order.append(key)
                found[key] = (0, cells[id + 4])
            }
            current = key
        }
        if let current { found[current]?.count += 1 }
    }
    return order.map { key in
        let (count, fix) = found[key]!
        let noun = count == 1 ? "vulnerability" : "vulnerabilities"
        return "\(key): \(count) \(noun)" + (fix.isEmpty ? "" : ", fixed in \(fix)")
    }
}

func failureLines(fromLog log: String) -> [String] {
    let lines = log.split(whereSeparator: \.isNewline).map {
        $0.replacingOccurrences(of: #"^\S+Z "#, with: "", options: .regularExpression)
    }
    guard let end = lines.firstIndex(where: { $0.hasPrefix("##[error]") }) else {
        return usefulFailureLines(lines.filter { $0.contains("[ERROR]") })
    }
    let vulnerabilities = vulnerabilityLines(Array(lines[..<end]))
    if !vulnerabilities.isEmpty { return vulnerabilities }
    return usefulFailureLines(Array(lines[..<end].filter { !$0.hasPrefix("##[") }.suffix(8)))
}

struct RepoGroup: Identifiable {
    var id: String
    var stacks: [[PullRequest]]
}

// Each stack is listed top first, so its last PR is the one to merge first.
func grouped(_ visible: [PullRequest], in all: [PullRequest]) -> [RepoGroup] {
    Dictionary(grouping: visible, by: \.repo).sorted { $0.key < $1.key }.map { repo, items in
        var placed = Set<String>()
        let roots = items.filter { parent(of: $0, in: all) == nil }.sorted { $0.number > $1.number }
        var stacks: [[PullRequest]] = []
        for pr in roots + items where !placed.contains(pr.id) {
            let chain = stack(containing: pr, in: all).filter { !placed.contains($0.id) }
            placed.formUnion(chain.map(\.id))
            stacks.append(chain.reversed())
        }
        func rank(_ stack: [PullRequest]) -> Int {
            stack.compactMap { Category.allCases.firstIndex(of: status(of: $0, in: all).category) }.min() ?? 0
        }
        return RepoGroup(id: repo, stacks: stacks.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element))
    }
}
