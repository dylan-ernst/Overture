import AppKit

/// Finds a project's own favicon, so a workspace can wear the icon its site already has.
///
/// Only a fixed list of places is checked, never a recursive walk: a project folder can hold
/// `node_modules` with thousands of icons that are not the project's, and a walk would be slow
/// on every redraw. The list comes from where real projects keep theirs.
enum FaviconLocator {
    /// Best first. A sharper file wins over a likelier location, so names are the outer loop:
    /// `apple-touch-icon.png` is 180px, a vector scales to any size, and `.ico` is often 16px.
    static let fileNames = [
        "apple-touch-icon.png",
        "icon.svg", "favicon.svg",
        "icon.png", "favicon.png",
        "favicon-192.png", "favicon-32x32.png", "favicon-32.png",
        "favicon.ico",
    ]

    /// Relative to the project folder. `public` is Vite, React and Next, `static` is
    /// SvelteKit and Django, `app` is the Next app router, `assets` is Expo.
    static let folders = [
        "public", "static", "app", "src/app", "src", "assets", "assets/images",
        "content", "images", "web/public", "",
    ]

    /// Anything bigger is not a favicon, and decoding it on the main thread would stall a redraw.
    static let maximumFileSize = 2 * 1024 * 1024

    /// The project's favicon, or nil when none of the known places hold a usable one.
    static func favicon(in directory: String, fileManager: FileManager = .default) -> URL? {
        guard !directory.isEmpty else { return nil }
        let root = URL(fileURLWithPath: directory, isDirectory: true)

        for name in fileNames {
            for folder in folders {
                let url = folder.isEmpty
                    ? root.appendingPathComponent(name)
                    : root.appendingPathComponent(folder, isDirectory: true).appendingPathComponent(name)
                if isUsableImage(at: url, fileManager: fileManager) { return url }
            }
        }
        return nil
    }

    /// A regular file of a sane size that actually decodes. A broken or empty file is skipped
    /// so the next candidate gets its chance instead of the tile drawing nothing.
    static func isUsableImage(at url: URL, fileManager: FileManager = .default) -> Bool {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int,
              size > 0, size <= maximumFileSize
        else { return false }
        return NSImage(contentsOf: url)?.isValid ?? false
    }
}
