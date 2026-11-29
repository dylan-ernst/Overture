import AppKit
import Observation
import SwiftUI

/// The menu bar icon and the popover it opens. AppKit rather than `MenuBarExtra`, because
/// only `NSPopover` gives the native open and close animation and the arrow pointing at
/// the icon.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    /// Internal rather than private so tests can assert how it is configured.
    let popover = NSPopover()
    private let viewModel: MenuBarViewModel
    private let activation: AppActivationController

    init(environment: AppEnvironment, activation: AppActivationController) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.viewModel = MenuBarViewModel(coordinator: environment.coordinator, settings: environment.settings)
        self.activation = activation
        super.init()

        configurePopover(environment: environment)
        configureButton()
        renderLabel()
    }

    private func configurePopover(environment: AppEnvironment) {
        let content = MenuBarContentView(
            environment: environment,
            willOpenMainWindow: { [weak self] in self?.prepareForMainWindow() }
        )
        let host = NSHostingController(rootView: content)
        // The list grows and shrinks with every scan, so the popover follows SwiftUI's size.
        host.sizingOptions = .preferredContentSize

        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(togglePopover(_:))
        button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    }

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }

        // An accessory app is not active when its icon is clicked. Activating first is
        // what lets the search field take typing, and what makes a click anywhere else
        // count as "outside" so the transient popover closes itself.
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        sender.highlight(true)
    }

    private func prepareForMainWindow() {
        popover.performClose(nil)
        activation.mainWindowWillOpen()
    }

    /// Set again once the popover is up, because a button clears its own highlight when the
    /// click that fired the action ends, which `performClick` and VoiceOver both do after
    /// the action returns. Measured: without this the icon is not highlighted while open.
    func popoverDidShow(_ notification: Notification) {
        statusItem.button?.highlight(true)
    }

    func popoverDidClose(_ notification: Notification) {
        statusItem.button?.highlight(false)
    }

    // MARK: - Label

    /// Redraws the icon and count, then re-arms itself on whatever the drawing read, so
    /// the label follows every scan without a timer of its own.
    private func renderLabel() {
        withObservationTracking {
            applyLabel()
        } onChange: { [weak self] in
            Task { @MainActor in self?.renderLabel() }
        }
    }

    private func applyLabel() {
        guard let button = statusItem.button else { return }

        let count = viewModel.totalServiceCount
        button.image = viewModel.conflicts.isEmpty ? Self.idleIcon : Self.conflictIcon

        // A count only appears when something is running, so an idle machine shows a
        // quiet single glyph.
        if viewModel.showsCount, count > 0 {
            button.title = "\(count)"
            button.imagePosition = .imageLeading
        } else {
            button.title = ""
            button.imagePosition = .imageOnly
        }

        button.setAccessibilityLabel("Overture, \(count) service\(count == 1 ? "" : "s") running")
    }

    /// Template images, so macOS tints them for the menu bar they sit in.
    private static let idleIcon: NSImage? = {
        let image = NSImage(named: "MenuBarIcon")
        image?.isTemplate = true
        return image
    }()

    private static let conflictIcon: NSImage? = {
        let image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Port conflict")
        image?.isTemplate = true
        return image
    }()
}
