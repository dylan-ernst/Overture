import Foundation

/// Semantic color slot. The design system owns the actual values so models stay free of SwiftUI.
enum AccentTone: String, CaseIterable, Sendable, Hashable {
    case blue
    case teal
    case green
    case mint
    case orange
    case red
    case purple
    case pink
    case yellow
    case gray
}
