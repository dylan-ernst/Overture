import Foundation

/// The icons and colors a workspace can wear. One place, so the editor's grid and the
/// defaults cannot drift apart.
enum WorkspaceAppearance {
    static let defaultSymbol = "folder.fill"

    /// Picked to cover the kinds of project a developer runs locally, not to be exhaustive.
    /// More than this is a scroll, not a choice.
    static let symbols: [String] = [
        "folder.fill", "globe", "server.rack", "terminal.fill",
        "hammer.fill", "shippingbox.fill", "cube.fill", "bolt.fill",
        "leaf.fill", "flame.fill", "gamecontroller.fill", "music.note",
        "chart.bar.fill", "cart.fill", "book.fill", "paintbrush.fill",
    ]

    /// Gray is left out: it is what the app uses for "unknown", not a color to pick.
    static let tones: [AccentTone] = AccentTone.allCases.filter { $0 != .gray }

    /// The color a new workspace starts with: the first one no workspace uses yet, so each
    /// new one is told apart from the rest without the user having to choose.
    static func nextTone(after used: [AccentTone]) -> AccentTone {
        let taken = Set(used)
        if let free = tones.first(where: { !taken.contains($0) }) { return free }
        return tones[used.count % tones.count]
    }
}
