import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(Store.self) private var store
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle("Notify me when something changes", isOn: $store.notificationsOn)
                Toggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: setOpensAtLogin))
                if let loginError { Text(loginError).foregroundStyle(.red) }
            }
            Section {
                ForEach(store.accounts, id: \.self) { Text($0) }
            } header: {
                Text("GitHub accounts")
            } footer: {
                Text("To add an account, run gh auth login in Terminal. It shows up here within a minute.")
                    .foregroundStyle(.secondary)
            }
            Section("Repositories") {
                if store.knownRepos.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                ForEach(store.knownRepos, id: \.self) { repo in
                    Toggle(repo, isOn: Binding(
                        get: { !store.hiddenRepos.contains(repo) },
                        set: { shown in
                            if shown { store.hiddenRepos.remove(repo) } else { store.hiddenRepos.insert(repo) }
                        }))
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 460)
    }

    private func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}
