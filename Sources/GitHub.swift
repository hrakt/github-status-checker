import Foundation

enum GitHubError: LocalizedError {
    case ghMissing
    case notLoggedIn
    case rateLimited(until: Date)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .ghMissing: "The GitHub CLI (gh) is not installed."
        case .notLoggedIn: "Not signed in to GitHub. Run gh auth login in a terminal."
        case .rateLimited(let date): "GitHub rate limit reached. Trying again at \(date.formatted(date: .omitted, time: .shortened))."
        case .failed(let message): message
        }
    }
}

// Job logs redirect to storage on another host, which must never see the token.
final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        var request = request
        if request.url?.host != "api.github.com" { request.setValue(nil, forHTTPHeaderField: "Authorization") }
        return request
    }
}

actor GitHub {
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
    }()
    private var tokens: [String: String] = [:]
    private var details: [Int: [String]] = [:]

    struct Answer {
        var accounts: [String] = []
        var pullRequests: [PullRequest] = []
        var complete = true
        var failures: [String: Error] = [:]
    }

    func openPullRequests() async throws -> Answer {
        var answer = Answer()
        let accounts = try await accounts()
        answer.accounts = accounts
        for account in accounts {
            do {
                let (found, complete) = try await openPullRequests(of: account)
                answer.pullRequests += found
                if !complete { answer.complete = false }
            } catch {
                answer.failures[account] = error
                answer.complete = false
            }
        }
        if answer.failures.count == accounts.count, let error = answer.failures.values.first { throw error }
        return answer
    }

    private func openPullRequests(of account: String) async throws -> ([PullRequest], complete: Bool) {
        var result: [PullRequest] = []
        var complete = true
        var cursor: String?
        repeat {
            let body = try JSONSerialization.data(withJSONObject: [
                "query": pullRequestQuery, "variables": ["cursor": cursor as Any? ?? NSNull()],
            ])
            let response = try GraphQLResponse.decode(try await request("graphql", account: account, body: body))
            guard let search = response.data?.search else {
                throw GitHubError.failed(response.errors?.first?.message ?? "GitHub sent an empty answer.")
            }
            if response.errors?.isEmpty == false { complete = false }
            result += search.nodes.compactMap { node in
                node.map {
                    var pr = PullRequest($0)
                    pr.account = account
                    return pr
                }
            }
            cursor = search.pageInfo.hasNextPage ? search.pageInfo.endCursor : nil
        } while cursor != nil
        return (result, complete)
    }

    private func accounts() async throws -> [String] {
        struct Status: Decodable {
            struct Account: Decodable { var login: String }
            var hosts: [String: [Account]]
        }
        guard let ghPath else { throw GitHubError.ghMissing }
        let result = try await run(ghPath, ["auth", "status", "--json", "hosts"])
        guard let status = try? JSONDecoder().decode(Status.self, from: Data(result.output.utf8)),
              let accounts = status.hosts["github.com"], !accounts.isEmpty else { throw GitHubError.notLoggedIn }
        return accounts.map(\.login)
    }

    func failureDetail(repo: String, account: String, check: Check) async -> [String] {
        guard let id = check.runID else { return [] }
        if let known = details[id] { return known }
        struct Annotation: Decodable { var annotation_level: String?; var message: String? }

        guard let data = try? await request("repos/\(repo)/check-runs/\(id)/annotations?per_page=100", account: account),
              let annotations = try? JSONDecoder().decode([Annotation].self, from: data) else { return [] }
        var lines = usefulFailureLines(annotations.filter { $0.annotation_level == "failure" }.compactMap(\.message))
        if lines.isEmpty, check.url?.path.contains("/actions/runs/") == true {
            guard let log = try? await request("repos/\(repo)/actions/jobs/\(id)/logs", account: account) else { return [] }
            lines = failureLines(fromLog: String(decoding: log, as: UTF8.self))
        }
        details[id] = lines
        return lines
    }

    private func request(_ path: String, account: String, body: Data? = nil, retry: Bool = true) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://api.github.com/\(path)")!)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody = body
        request.setValue("Bearer \(try await token(for: account))", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("pr-status", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.failed("GitHub did not answer.") }
        switch http.statusCode {
        case 200..<300:
            return data
        case 401:
            tokens[account] = nil
            if retry { return try await self.request(path, account: account, body: body, retry: false) }
            throw GitHubError.notLoggedIn
        case 403 where http.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0", 429:
            let reset = http.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(TimeInterval.init)
            throw GitHubError.rateLimited(until: reset.map { Date(timeIntervalSince1970: $0) } ?? Date().addingTimeInterval(300))
        default:
            throw GitHubError.failed("GitHub answered with an error (\(http.statusCode)).")
        }
    }

    func token(for account: String) async throws -> String {
        if let token = tokens[account] { return token }
        guard let ghPath else { throw GitHubError.ghMissing }
        let result = try await run(ghPath, ["auth", "token", "--hostname", "github.com", "--user", account])
        let value = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.code == 0, !value.isEmpty else { throw GitHubError.notLoggedIn }
        tokens[account] = value
        return value
    }
}
