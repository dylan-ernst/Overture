import SwiftUI

/// A workspace's icon: the project's own favicon when it wears one, otherwise its symbol.
struct WorkspaceIconTile: View {
    let symbolName: String
    let faviconURL: URL?
    let tone: AccentTone
    var size: CGFloat = Theme.Size.iconTile

    var body: some View {
        if let image = faviconURL.flatMap({ FaviconCache.shared.image(at: $0) }) {
            FaviconImage(image: image, size: size)
        } else {
            ServiceIconTile(symbolName: symbolName, tone: tone, size: size)
        }
    }
}

/// A favicon drawn at the tile's size. A favicon brings its own colors and shape, so it gets
/// no tint and no backing, only the tile's corner radius.
struct FaviconImage: View {
    let image: NSImage
    let size: CGFloat

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
            .accessibilityHidden(true)
    }
}
