import Foundation

let pullRequestQuery = """
query($cursor: String) {
  search(query: "is:pr is:open author:@me archived:false", type: ISSUE, first: 25, after: $cursor) {
    pageInfo { hasNextPage endCursor }
    nodes { ... on PullRequest {
      id number title url isDraft updatedAt mergeable mergeStateStatus reviewDecision
      headRefName baseRefName
      repository { nameWithOwner defaultBranchRef { name } }
      reviewThreads(first: 100) { nodes { isResolved } }
      comments(last: 30) { nodes { author { login } url updatedAt body } }
      commits(last: 1) { nodes { commit { committedDate statusCheckRollup { state
        contexts(first: 100) { nodes {
          __typename
          ... on CheckRun { databaseId name status conclusion detailsUrl checkSuite { workflowRun { workflow { name } } } }
          ... on StatusContext { context state targetUrl }
        } }
      } } } }
    } }
  }
}
"""

struct GraphQLResponse: Decodable {
    struct Failure: Decodable { var message: String }
    struct Payload: Decodable { var search: Search }
    struct Search: Decodable { var pageInfo: PageInfo; var nodes: [Node?] }
    struct PageInfo: Decodable { var hasNextPage: Bool; var endCursor: String? }
    struct List<T: Decodable>: Decodable { var nodes: [T?]? }
    struct Named: Decodable { var name: String }
    struct Repository: Decodable { var nameWithOwner: String; var defaultBranchRef: Named? }
    struct Thread: Decodable { var isResolved: Bool }
    struct Author: Decodable { var login: String }
    struct Comment: Decodable { var author: Author?; var url: String; var updatedAt: Date; var body: String }
    struct CommitNode: Decodable { var commit: Commit }
    struct Commit: Decodable { var committedDate: Date; var statusCheckRollup: Rollup? }
    struct Rollup: Decodable { var state: String; var contexts: List<Context> }
    struct Suite: Decodable { var workflowRun: Run? }
    struct Run: Decodable { var workflow: Named }
    struct Context: Decodable {
        var databaseId: Int?
        var name: String?
        var status: String?
        var conclusion: String?
        var detailsUrl: String?
        var checkSuite: Suite?
        var context: String?
        var state: String?
        var targetUrl: String?
    }
    struct Node: Decodable {
        var id: String
        var number: Int
        var title: String
        var url: URL
        var isDraft: Bool
        var updatedAt: Date
        var mergeable: String
        var mergeStateStatus: String
        var reviewDecision: String?
        var headRefName: String
        var baseRefName: String
        var repository: Repository
        var reviewThreads: List<Thread>?
        var comments: List<Comment>?
        var commits: List<CommitNode>?
    }

    var data: Payload?
    var errors: [Failure]?

    static func decode(_ data: Data) throws -> GraphQLResponse {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(GraphQLResponse.self, from: data)
    }
}

func webURL(_ text: String?) -> URL? {
    guard let text, let url = URL(string: text), url.scheme == "https" else { return nil }
    return url
}

extension Check {
    init?(_ raw: GraphQLResponse.Context) {
        if let context = raw.context {
            let states: [String: State] = ["SUCCESS": .passed, "PENDING": .running, "EXPECTED": .running]
            self.init(id: "\(context)-\(raw.targetUrl ?? "")", name: context,
                      state: states[raw.state ?? ""] ?? .failed, url: webURL(raw.targetUrl))
            return
        }
        guard let name = raw.name else { return nil }
        let state: State
        if raw.status != "COMPLETED" {
            state = .running
        } else {
            switch raw.conclusion {
            case "SUCCESS": state = .passed
            case "SKIPPED", "NEUTRAL", "STALE": state = .skipped
            default: state = .failed
            }
        }
        self.init(id: raw.databaseId.map(String.init) ?? name, runID: raw.databaseId, name: name,
                  workflow: raw.checkSuite?.workflowRun?.workflow.name, state: state, url: webURL(raw.detailsUrl))
    }
}

extension PullRequest {
    init(_ node: GraphQLResponse.Node) {
        let commit = node.commits?.nodes?.compactMap { $0 }.last?.commit
        let all = (commit?.statusCheckRollup?.contexts.nodes ?? []).compactMap { $0.flatMap { Check($0) } }

        // A rerun keeps the old result in the list, so only the newest run counts.
        var latest: [String: Check] = [:]
        for check in all {
            let key = "\(check.workflow ?? "")/\(check.name)"
            if let seen = latest[key], (seen.runID ?? 0) > (check.runID ?? 0) { continue }
            latest[key] = check
        }
        let rollup = commit?.statusCheckRollup?.state
        let checks = latest.values.sorted { $0.name < $1.name }

        self.init(
            id: node.id, number: node.number, title: node.title, url: node.url,
            repo: node.repository.nameWithOwner, head: node.headRefName, base: node.baseRefName,
            defaultBranch: node.repository.defaultBranchRef?.name ?? "main",
            isDraft: node.isDraft, updatedAt: node.updatedAt,
            conflict: ["MERGEABLE": .none, "CONFLICTING": .conflicting][node.mergeable] ?? .checking,
            mergeState: node.mergeStateStatus, reviewDecision: node.reviewDecision,
            openThreads: (node.reviewThreads?.nodes ?? []).filter { $0?.isResolved == false }.count,
            checks: checks,
            checksFailedOverall: all.count >= 100 && (rollup == "FAILURE" || rollup == "ERROR"),
            claude: ClaudeReview(comments: (node.comments?.nodes ?? []).compactMap { $0 }, headDate: commit?.committedDate)
        )
    }
}

extension ClaudeReview {
    init?(comments: [GraphQLResponse.Comment], headDate: Date?) {
        for comment in comments.reversed() where comment.author?.login == "claude" {
            guard let match = comment.body.firstMatch(of: #/\|\s*Verdict\s*\|\s*([^|\n]+?)\s*\|/#) else { continue }
            self.init(verdict: String(match.1), url: webURL(comment.url),
                      outdated: headDate.map { comment.updatedAt < $0 } ?? false)
            return
        }
        return nil
    }
}
