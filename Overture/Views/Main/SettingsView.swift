import SwiftUI

struct SettingsView: View {
    @Bindable var settings: AppSettings

    /// Read only, and only for the hidden port count. Settings changes nothing about a scan.
    let coordinator: ScanCoordinator
    let chrome: SectionChrome

    @State private var isConfirmingReset = false

    /// How many ports the relevance filter is holding back at this moment, so the toggle
    /// below is about a real number rather than an abstraction.
    private var hiddenBackgroundCount: Int {
        coordinator.backgroundServices.count
    }

    var body: some View {
        VStack(spacing: 0) {
            SectionHeader(section: .settings, subtitle: MainSection.settings.subtitle, chrome: chrome)
            form
        }
    }

    private var form: some View {
        Form {
            refreshSection
            visibilitySection
            stoppingSection
            browserSection
            menuBarSection
            appearanceSection
            aboutSection
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .confirmationDialog(
            "Put every setting back to its default?",
            isPresented: $isConfirmingReset,
            titleVisibility: .visible
        ) {
            Button("Reset Settings") { settings.resetToDefaults() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This changes preferences only. It never touches a running service.")
        }
    }

    // MARK: Sections

    private var refreshSection: some View {
        Section("Refresh") {
            Picker("Scan for changes", selection: $settings.refreshInterval) {
                ForEach(RefreshInterval.allCases) { interval in
                    Text(interval.displayName).tag(interval)
                }
            }

            note("Each scan runs lsof and ps once. Slower intervals use less power on battery, and a change here takes effect straight away.")
        }
    }

    /// What Overture shows is not an appearance preference: it decides which rows exist at
    /// all, which is why it has a section of its own rather than sitting under Appearance.
    private var visibilitySection: some View {
        Section("What Overture shows") {
            Toggle("Show every listening port", isOn: $settings.showAllPorts)

            note("Off by default. Overture hides macOS daemons, menu bar agents and GUI apps such as OneDrive, and shows your own toolchain, your projects and anything it recognizes as a framework.")

            if hiddenBackgroundCount > 0 {
                HStack(spacing: Theme.Spacing.tight) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 9))

                    Text(settings.showAllPorts
                        ? "\(hiddenBackgroundCount) background \(hiddenBackgroundCount == 1 ? "port" : "ports") would be hidden with this off."
                        : "\(hiddenBackgroundCount) background \(hiddenBackgroundCount == 1 ? "port" : "ports") hidden right now.")
                }
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var stoppingSection: some View {
        Section("Stopping services") {
            Toggle("Ask before stopping a service", isOn: $settings.confirmBeforeTerminating)
            Toggle("Force quit if it ignores the request", isOn: $settings.forceQuitUnresponsive)

            note("Overture sends a normal quit request first and waits three seconds. It never signals system processes or processes owned by another user.")

            note("A service something else keeps alive, such as a Homebrew launchd job, comes back on the same port within a moment. Overture re-checks the port and tells you when that happens instead of reporting success.")
        }
    }

    private var browserSection: some View {
        Section("Opening in the browser") {
            Toggle("Open localhost over HTTPS", isOn: $settings.openUsingHTTPS)

            note("Turn this on when your dev server runs TLS locally. It applies to the open and copy actions on every row.")
        }
    }

    private var menuBarSection: some View {
        Section("Menu bar") {
            Toggle("Show the service count next to the icon", isOn: $settings.showPortCountInMenuBar)
            Toggle("Hide inactive workspaces in the popover", isOn: $settings.hideInactiveWorkspacesInPopover)

            note("A workspace is inactive when none of its services is running, starting or stopping. One that just failed to start stays, so the error is not hidden.")
        }
    }

    private var appearanceSection: some View {
        Section("Appearance") {
            Picker("Theme", selection: $settings.appearance) {
                ForEach(AppearancePreference.allCases) { preference in
                    Text(preference.displayName).tag(preference)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var aboutSection: some View {
        Section("About") {
            LabeledContent("Version", value: Self.versionSummary)

            note("Overture runs entirely on this machine. No account, no telemetry, no network call, and it never asks for root.")

            Button("Reset All Settings") { isConfirmingReset = true }
                .disabled(settings.isUsingDefaults)
                .help(settings.isUsingDefaults
                    ? "Nothing has been changed from the defaults"
                    : "Put every preference back to its default")
        }
    }

    // MARK: Pieces

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.rowSubtitle)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Read from the bundle rather than written here, so it cannot disagree with the build.
    private static var versionSummary: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(version) (\(build))"
    }
}
