import SwiftUI

/// Every spacing, radius and type size in DevNest comes from here, so the whole app
/// re-skins or re-scales from one file.
enum Theme {
    enum Spacing {
        static let hairline: CGFloat = 2
        static let tight: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
        static let section: CGFloat = 24
    }

    enum Radius {
        static let small: CGFloat = 6
        static let medium: CGFloat = 10
        static let large: CGFloat = 14
    }

    enum Size {
        static let menuBarWidth: CGFloat = 360
        static let menuBarMaxListHeight: CGFloat = 320
        static let iconTile: CGFloat = 26
        static let statusDot: CGFloat = 7
        static let minimumWindowWidth: CGFloat = 900
        static let minimumWindowHeight: CGFloat = 560
        /// A range rather than one pinned value, so the split view owns its own geometry
        /// and nothing re-asserts an exact width over an animation in flight.
        static let sidebarMinimumWidth: CGFloat = 180
        static let sidebarWidth: CGFloat = 196
        static let sidebarMaximumWidth: CGFloat = 260
    }

    enum Typography {
        static let rowTitle = Font.system(size: 13, weight: .medium)
        static let rowSubtitle = Font.system(size: 11, weight: .regular)
        static let metric = Font.system(size: 11, weight: .regular, design: .monospaced)
        static let sectionTitle = Font.system(size: 11, weight: .semibold)
        static let cardValue = Font.system(size: 26, weight: .semibold, design: .rounded)
        static let cardCaption = Font.system(size: 11, weight: .regular)
        static let tag = Font.system(size: 9, weight: .semibold)
    }

    enum Motion {
        /// Used for every state change in the app so transitions feel like one system.
        static let standard = Animation.easeInOut(duration: 0.18)
    }
}

extension Color {
    /// Resolves a semantic tone to a system color, so light and dark mode are handled by macOS.
    init(tone: AccentTone) {
        switch tone {
        case .blue: self = .blue
        case .teal: self = .teal
        case .green: self = .green
        case .mint: self = .mint
        case .orange: self = .orange
        case .red: self = .red
        case .purple: self = .purple
        case .pink: self = .pink
        case .yellow: self = .yellow
        case .gray: self = .secondary
        }
    }
}
