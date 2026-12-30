import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static let store = Store()

    func applicationDidFinishLaunching(_ notification: Notification) { Self.store.start() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct PRStatusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let store = AppDelegate.store

    var body: some Scene {
        Window("PR Status", id: "pull-requests") {
            MainWindow().environment(store)
        }
        .defaultSize(width: 920, height: 620)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Refresh") { store.restartLoop() }.keyboardShortcut("r")
            }
        }

        MenuBarExtra {
            MenuContent().environment(store)
        } label: {
            Image(systemName: store.errorMessage != nil ? "exclamationmark.triangle" : "arrow.triangle.pull")
            if store.needsYouCount > 0 { Text("\(store.needsYouCount)") }
        }
        .menuBarExtraStyle(.window)

        Settings { SettingsView().environment(store) }
    }
}

struct MainWindow: View {
    @Environment(Store.self) private var store

    var body: some View {
        NavigationSplitView {
            PRListView().navigationSplitViewColumnWidth(min: 270, ideal: 330, max: 420)
        } detail: {
            if let pr = store.selected {
                PRDetailView(pr: pr).id(pr.id)
            } else if store.lastUpdated != nil {
                ContentUnavailableView("No open pull requests", systemImage: "checkmark.circle",
                                       description: Text("New ones show up here within a minute."))
            } else if let message = store.errorMessage {
                ContentUnavailableView("Could not load pull requests", systemImage: "exclamationmark.triangle",
                                       description: Text(message))
            } else {
                ProgressView("Checking GitHub")
            }
        }
        .frame(minWidth: 700, minHeight: 380)
    }
}

struct MenuContent: View {
    @Environment(Store.self) private var store
    @Environment(\.openWindow) private var openWindow

    @AppStorage("menuRepo") private var chosenRepo = ""

    private var repos: [String] { store.groups.map(\.id) }
    private var repo: String { repos.contains(chosenRepo) ? chosenRepo : "" }
    private var urgent: [PullRequest] { items(.needsYou, in: repo) }
    private var ready: [PullRequest] { items(.ready, in: repo) }

    private func items(_ category: Category, in repo: String) -> [PullRequest] {
        store.pullRequests(in: category).filter { repo.isEmpty || $0.repo == repo }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let message = store.errorMessage { ErrorBanner(message: message) }
            if repos.count > 1 {
                picker
                Divider()
            }
            if urgent.count + ready.count > 6 {
                ScrollView { rows }.frame(height: 420)
            } else {
                rows
            }
            Divider().padding(.top, 6)
            HStack {
                Button("Open window") { show(nil) }
                Spacer()
                SettingsLink { Text("Settings") }
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .frame(width: 340)
        .onAppear { store.refreshIfStale() }
    }

    private var picker: some View {
        Picker("Repository", selection: Binding(get: { repo }, set: { chosenRepo = $0 })) {
            Text(label("All repositories", items(.needsYou, in: "").count)).tag("")
            Divider()
            ForEach(repos, id: \.self) { repo in
                let name = store.hasSeveralOwners ? repo : repo.split(separator: "/").last.map(String.init) ?? repo
                Text(label(name, items(.needsYou, in: repo).count)).tag(repo)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func label(_ name: String, _ count: Int) -> String { count > 0 ? "\(name) (\(count))" : name }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(heading).font(.headline).padding(.horizontal, 8).padding(.bottom, 4)
            ForEach(urgent) { pr in PRRow(pr: pr, isSelected: false) { show(pr) } }
            if !ready.isEmpty {
                Text("Ready to merge").font(.headline).padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 4)
                ForEach(ready) { pr in PRRow(pr: pr, isSelected: false) { show(pr) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.top, 12)
    }

    private var heading: String {
        if store.lastUpdated == nil { return "Checking GitHub" }
        return switch urgent.count {
        case 0: "Nothing needs you"
        case 1: "1 pull request needs you"
        default: "\(urgent.count) pull requests need you"
        }
    }

    private func show(_ pr: PullRequest?) {
        if let pr { store.selectedID = pr.id }
        openWindow(id: "pull-requests")
        NSApp.activate()
    }
}
