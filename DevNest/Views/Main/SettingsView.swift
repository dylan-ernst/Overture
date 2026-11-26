import SwiftUI

struct SettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section("Refresh") {
                Picker("Scan for changes", selection: $settings.refreshInterval) {
                    ForEach(RefreshInterval.allCases) { interval in
                        Text(interval.displayName).tag(interval)
                    }
                }
                Text("Each scan runs lsof and ps once. Slower intervals use less power on battery.")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
            }

            Section("Stopping services") {
                Toggle("Ask before stopping a service", isOn: $settings.confirmBeforeTerminating)
                Toggle("Force quit if it ignores the request", isOn: $settings.forceQuitUnresponsive)
                Text("DevNest sends a normal quit request first and waits three seconds. It never signals system processes or processes owned by another user.")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(.secondary)
            }

            Section("Browser") {
                Toggle("Open localhost over HTTPS", isOn: $settings.openUsingHTTPS)
            }

            Section("Appearance") {
                Picker("Theme", selection: $settings.appearance) {
                    ForEach(AppearancePreference.allCases) { preference in
                        Text(preference.displayName).tag(preference)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("Show the service count in the menu bar", isOn: $settings.showPortCountInMenuBar)
                Toggle("Show system ports", isOn: $settings.showSystemPorts)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
