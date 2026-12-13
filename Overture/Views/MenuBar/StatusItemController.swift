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
    private var host: NSViewController?
    private let viewModel: MenuBarViewModel
    private let activation: AppActivationController
    private let systemUsage: SystemUsageMonitor

    init(environment: AppEnvironment, activation: AppActivationController) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.viewModel = MenuBarViewModel(coordinator: environment.coordinator, settings: environment.settings)
        self.activation = activation
        self.systemUsage = environment.systemUsage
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
        let root = content
            // The popover reads workspaces through `@Query`, from the same store as the window.
            .modelContainer(environment.modelContainer)
            // Measured at its natural height whatever size the window is at that moment.
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { [weak self] height in
                self?.contentHeightDidChange(height)
            }
            // Pinned to the top, so a window edge a frame behind can never shift the content.
            .frame(maxHeight: .infinity, alignment: .top)
        let host = NSHostingController(rootView: root)
        // The popover is sized from the height SwiftUI reports, not from Auto Layout. Driven
        // by `preferredContentSize`, each window resize re-ran SwiftUI's layout inside the
        // same commit, and while a card folds every layout pass yields a new height, so the
        // window resized and laid out again until the fold was over: about 150ms with no
        // frame drawn, then the popover snapped to its final size.
        host.sizingOptions = []
        self.host = host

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
        // Before the first show nothing has been laid out in a window yet, so the size comes
        // from the content's own fitting size.
        if popover.contentSize.height < 1, let view = host?.view {
            popover.contentSize = NSSize(width: Theme.Size.menuBarWidth, height: view.fittingSize.height)
        }
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        sender.highlight(true)
    }

    /// Follows every frame of a fold, and every scan that adds or removes a row, so the
    /// window and the cards move on one curve: SwiftUI's.
    ///
    /// The popover's own animation is off for the resize. With `animates` on, every frame's
    /// new size started an AppKit resize animation of its own on top of SwiftUI's, a second
    /// animator: each set took 6 to 15ms (once 51ms) inside SwiftUI's frame, so a fold ran
    /// at about 30 Hz and stalled at the start of a collapse. Off, a set is about 3.5ms and
    /// the fold steps at 60 Hz. It goes straight back on for the native open and close.
    private func contentHeightDidChange(_ height: CGFloat) {
        let size = NSSize(width: Theme.Size.menuBarWidth, height: height)
        guard height > 0, popover.contentSize != size else { return }
        popover.animates = false
        popover.contentSize = size
        popover.animates = true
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

    /// The usage bars sample quickly only while someone can see them.
    func popoverWillShow(_ notification: Notification) {
        systemUsage.setVisible(true)
    }

    func popoverDidClose(_ notification: Notification) {
        statusItem.button?.highlight(false)
        systemUsage.setVisible(false)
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
