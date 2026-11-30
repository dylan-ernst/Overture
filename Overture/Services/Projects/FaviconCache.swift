import AppKit

/// Remembers where each project's favicon is and the decoded image, because the popover
/// redraws on every scan and on every frame of a card fold.
///
/// Shared rather than injected: it holds nothing but what is already on disk, and every view
/// drawing a workspace icon has to agree on it.
@MainActor
final class FaviconCache {
    static let shared = FaviconCache()

    /// A favicon added or deleted in the project shows up within this long, without watching
    /// the folder.
    static let lookupLifetime: TimeInterval = 10

    private struct Lookup {
        let url: URL?
        let checkedAt: Date
    }

    private struct Decoded {
        let modifiedAt: Date?
        let image: NSImage
    }

    private var lookups: [String: Lookup] = [:]
    private var images: [String: Decoded] = [:]
    private let fileManager: FileManager

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    func favicon(in directory: String, now: Date = Date()) -> URL? {
        if let lookup = lookups[directory], now.timeIntervalSince(lookup.checkedAt) < Self.lookupLifetime {
            return lookup.url
        }
        let url = FaviconLocator.favicon(in: directory, fileManager: fileManager)
        lookups[directory] = Lookup(url: url, checkedAt: now)
        return url
    }

    /// The decoded image, decoded again only when the file changed.
    func image(at url: URL) -> NSImage? {
        let modifiedAt = (try? fileManager.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if let cached = images[url.path], cached.modifiedAt == modifiedAt {
            return cached.image
        }
        guard let image = NSImage(contentsOf: url), image.isValid else {
            images[url.path] = nil
            return nil
        }
        images[url.path] = Decoded(modifiedAt: modifiedAt, image: image)
        return image
    }

    /// Looks again next time, for when the user has just picked or changed a folder.
    func forget(_ directory: String) {
        lookups[directory] = nil
    }
}

extension Workspace {
    /// The favicon this workspace shows, or nil when it shows its symbol: either the user
    /// picked a symbol, or the project has no favicon.
    @MainActor
    var shownFaviconURL: URL? {
        prefersSymbol ? nil : FaviconCache.shared.favicon(in: directoryPath)
    }
}
