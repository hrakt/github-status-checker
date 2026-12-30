import AppKit
import Observation

@MainActor @Observable
final class Store {
    private(set) var pullRequests: [PullRequest] = []
    private(set) var details: [String: [String]] = [:]
    private(set) var trialMerges: [String: TrialMerge] = [:]
    private(set) var lastUpdated: Date?
    private(set) var errorMessage: String?
    private(set) var isRefreshing = false
    private(set) var accounts: [String] = []
    var selectedID: String?

    var hiddenRepos: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "hiddenRepos") ?? []) {
        didSet {
            UserDefaults.standard.set(hiddenRepos.sorted(), forKey: "hiddenRepos")
            updateBadge()
        }
    }
    var notificationsOn = UserDefaults.standard.object(forKey: "notificationsOn") as? Bool ?? true {
        didSet { UserDefaults.standard.set(notificationsOn, forKey: "notificationsOn") }
    }

    @ObservationIgnored private let gitHub = GitHub()
    @ObservationIgnored private let conflictFinder = ConflictFinder()
    @ObservationIgnored private let notifier = Notifier()
    @ObservationIgnored private var saved: [PullRequest]?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var lastTrial: Task<Void, Never>?
    @ObservationIgnored private var retryAfter: Date?
    @ObservationIgnored private let savedURL = supportDirectory.appendingPathComponent("last-seen.json")

    var visible: [PullRequest] { pullRequests.filter { !hiddenRepos.contains($0.repo) } }
    var knownRepos: [String] { Set(pullRequests.map(\.repo)).union(hiddenRepos).sorted() }
    var needsYouCount: Int { visible.filter { status(of: $0, in: pullRequests).category == .needsYou }.count }

    var hasSeveralOwners: Bool { Set(visible.compactMap { $0.repo.split(separator: "/").first }).count > 1 }
    var groups: [RepoGroup] { grouped(visible, in: pullRequests) }
    var ordered: [PullRequest] { groups.flatMap { $0.stacks.flatMap { $0 } } }
    var selected: PullRequest? {
        ordered.first { $0.id == selectedID } ?? pullRequests(in: .needsYou).first ?? ordered.first
    }

    func nextStep(for pr: PullRequest) -> String {
        describeNextStep(for: pr, in: pullRequests, details: details)
    }

    func moveSelection(by offset: Int) {
        let items = ordered
        guard let index = items.firstIndex(where: { $0.id == selected?.id }), items.indices.contains(index + offset) else { return }
        selectedID = items[index + offset].id
    }

    func pullRequests(in category: Category) -> [PullRequest] {
        visible
            .filter { status(of: $0, in: pullRequests).category == category }
            .sorted { ($0.repo, $0.number) < ($1.repo, $1.number) }
    }

    func start() {
        guard loop == nil else { return }
        notifier.start()
        saved = (try? Data(contentsOf: savedURL)).flatMap { try? JSONDecoder().decode([PullRequest].self, from: $0) }
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Checking pull requests")
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.restartLoop() }
            }
        restartLoop()
    }

    func refreshIfStale() {
        if lastUpdated.map({ Date().timeIntervalSince($0) > 10 }) ?? true { restartLoop() }
    }

    func restartLoop() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                let wait = self.nextDelay
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    private var nextDelay: TimeInterval {
        if let retryAfter, retryAfter > Date() { return retryAfter.timeIntervalSinceNow + 1 }
        return errorMessage == nil && visible.contains(where: \.isRunning) ? 20 : 60
    }

    private func refresh() async {
        guard !isRefreshing, retryAfter.map({ $0 <= Date() }) ?? true else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            // Unstructured, so restarting the timer cannot cancel a request half way.
            let answer = try await Task { [gitHub] in try await gitHub.openPullRequests() }.value
            retryAfter = nil
            errorMessage = answer.failures.sorted { $0.key < $1.key }.first.map { "\($0.key): \($0.value.localizedDescription)" }
            lastUpdated = Date()
            accounts = answer.accounts
            pullRequests = answer.pullRequests + pullRequests.filter { answer.failures[$0.account ?? ""] != nil }
            trialMerges = trialMerges.filter { key, _ in answer.pullRequests.contains { key.hasPrefix(trialPrefix($0)) } }
            updateBadge()
            for pr in visible where pr.conflict == .conflicting && trialMerge(pr, into: pr.base) == nil {
                runTrialMerge(pr, into: pr.base)
            }
            await loadDetails()
            announce(answer.pullRequests, complete: answer.complete)
        } catch {
            if case GitHubError.rateLimited(let date) = error { retryAfter = date }
            errorMessage = error.localizedDescription
        }
    }

    private func loadDetails() async {
        var next: [String: [String]] = [:]
        for pr in visible {
            for check in pr.failures.prefix(5) {
                next[check.id] = await gitHub.failureDetail(repo: pr.repo, account: pr.account ?? "", check: check)
            }
        }
        details = next
    }

    private func announce(_ current: [PullRequest], complete: Bool) {
        let previous = Dictionary((saved ?? []).map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let remembered = current.map { remembering($0, previous: previous[$0.id]) }

        // With nothing saved this is the first run, and every PR would look new.
        if let saved, notificationsOn {
            for pr in remembered where !hiddenRepos.contains(pr.repo) {
                for change in changes(from: previous[pr.id], to: pr, oldAll: saved, newAll: remembered) {
                    notifier.post(change, repo: pr.repo, detail: change.check.flatMap { details[$0.id]?.first })
                }
            }
        }

        var next = remembered
        if !complete { next += previous.values.filter { old in !remembered.contains { $0.id == old.id } } }
        saved = next
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(next).write(to: savedURL, options: .atomic)
    }

    private func updateBadge() {
        NSApp.dockTile.badgeLabel = needsYouCount > 0 ? "\(needsYouCount)" : nil
    }

    private func trialPrefix(_ pr: PullRequest) -> String { "\(pr.id)|\(pr.updatedAt.timeIntervalSince1970)|" }

    func trialMerge(_ pr: PullRequest, into base: String) -> TrialMerge? { trialMerges[trialPrefix(pr) + base] }

    func runTrialMerge(_ pr: PullRequest, into base: String) {
        let key = trialPrefix(pr) + base
        guard trialMerges[key] != .checking else { return }
        trialMerges[key] = .checking
        let previous = lastTrial
        lastTrial = Task {
            await previous?.value
            do {
                let token = try await gitHub.token(for: pr.account ?? "")
                trialMerges[key] = await conflictFinder.merge(repo: pr.repo, number: pr.number, into: base, token: token)
            } catch {
                trialMerges[key] = .failed(error.localizedDescription)
            }
        }
    }
}
