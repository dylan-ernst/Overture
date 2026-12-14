import AppKit

/// Remembers where each project's favicon is and the decoded image, because the popover
/// redraws on every scan and on every frame of a card fold.
///
/// Reads never touch the disk. They answer from memory and, when the answer is missing or
/// stale, start a lookup in the background; views redraw when it lands, since the cache is
/// observed. A folder macOS gates behind a privacy prompt (Desktop, Documents) holds a file
/// call until the prompt is answered, which on the main thread froze the whole app.
///
/// Shared rather than injected: it holds nothing but what is already on disk, and every view
/// drawing a workspace icon has to agree on it.
@MainActor
@Observable
final class FaviconCache {
    static let shared = FaviconCache()

    /// A favicon added, changed or deleted in the project shows up within this long, without
    /// watching the folder.
    static let lookupLifetime: TimeInterval = 10

    private struct Lookup {
        let url: URL?
        let checkedAt: Date
    }

    private struct Decoded {
        let modifiedAt: Date?
        let image: NSImage
        let checkedAt: Date
    }

    private var lookups: [String: Lookup] = [:]
    private var images: [String: Decoded] = [:]
    /// What is being read right now, so a redraw every frame starts one read, not sixty.
    @ObservationIgnored private var lookupsInFlight: Set<String> = []
    @ObservationIgnored private var decodesInFlight: Set<String> = []

    /// The favicon last found in `directory`, straight from memory. Nil until the first
    /// background lookup lands.
    func favicon(in directory: String, now: Date = Date()) -> URL? {
        let cached = lookups[directory]
        if cached.map({ now.timeIntervalSince($0.checkedAt) >= Self.lookupLifetime }) ?? true {
            startLookup(directory)
        }
        return cached?.url
    }

    /// Looks now, off the main thread, and waits for the answer. For the editor, which has just
    /// been given a folder, and for tests.
    @discardableResult
    func lookUp(_ directory: String) async -> URL? {
        let url = await Task.detached(priority: .utility) {
            FaviconLocator.favicon(in: directory)
        }.value
        lookups[directory] = Lookup(url: url, checkedAt: Date())
        return url
    }

    /// The decoded image, straight from memory. Read again in the background when it is
    /// missing or stale, and decoded again only when the file changed.
    func image(at url: URL, now: Date = Date()) -> NSImage? {
        let cached = images[url.path]
        if cached.map({ now.timeIntervalSince($0.checkedAt) >= Self.lookupLifetime }) ?? true {
            startDecode(url)
        }
        return cached?.image
    }

    /// Reads and decodes now, the file work off the main thread, and waits for the image.
    @discardableResult
    func loadImage(at url: URL) async -> NSImage? {
        let previous = images[url.path]
        let previousModified = previous?.modifiedAt
        let read = await Task.detached(priority: .utility) { () -> (modifiedAt: Date?, data: Data?) in
            let modifiedAt = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            // The bytes are only read again when the file changed since the last decode.
            if let previousModified, previousModified == modifiedAt {
                return (modifiedAt, nil)
            }
            return (modifiedAt, try? Data(contentsOf: url))
        }.value

        if read.data == nil, let previous, previous.modifiedAt == read.modifiedAt {
            images[url.path] = Decoded(modifiedAt: previous.modifiedAt, image: previous.image, checkedAt: Date())
            return previous.image
        }
        guard let data = read.data, let image = NSImage(data: data), image.isValid else {
            images[url.path] = nil
            return nil
        }
        images[url.path] = Decoded(modifiedAt: read.modifiedAt, image: image, checkedAt: Date())
        return image
    }

    /// Looks again next time, for when the user has just picked or changed a folder.
    func forget(_ directory: String) {
        lookups[directory] = nil
    }

    // MARK: Private

    /// Called from view bodies, so it changes nothing observed until the read is back.
    private func startLookup(_ directory: String) {
        guard lookupsInFlight.insert(directory).inserted else { return }
        Task {
            await lookUp(directory)
            lookupsInFlight.remove(directory)
        }
    }

    private func startDecode(_ url: URL) {
        guard decodesInFlight.insert(url.path).inserted else { return }
        Task {
            await loadImage(at: url)
            decodesInFlight.remove(url.path)
        }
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
