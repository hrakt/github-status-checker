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
        Window("PR Status", id: "main") {
            PRListView()
                .environment(store)
                .frame(minWidth: 420, minHeight: 320)
                .toolbar {
                    ToolbarItem { UpdatedLabel().environment(store) }
                    ToolbarItem {
                        Button("Refresh", systemImage: "arrow.clockwise") { store.restartLoop() }
                            .keyboardShortcut("r")
                            .disabled(store.isRefreshing)
                    }
                }
        }
        .defaultSize(width: 620, height: 760)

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

struct UpdatedLabel: View {
    @Environment(Store.self) private var store

    var body: some View {
        if let date = store.lastUpdated {
            Text("Updated \(date.formatted(date: .omitted, time: .shortened))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
    }
}

struct MenuContent: View {
    @Environment(Store.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            PRListView()
            Divider()
            HStack {
                Button("Open window") {
                    openWindow(id: "main")
                    NSApp.activate()
                }
                SettingsLink { Text("Settings") }
                Spacer()
                UpdatedLabel()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .padding(10)
        }
        .frame(width: 440, height: 560)
        .onAppear { store.refreshIfStale() }
    }
}
