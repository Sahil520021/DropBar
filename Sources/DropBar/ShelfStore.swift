import AppKit
import Combine
import ImageIO
import UniformTypeIdentifiers

struct ShelfItem: Identifiable {
    let id: UUID
    let url: URL
    let name: String
    var details: String
    var preview: NSImage
    var unavailable = false
}

/// A held file and any in-flight preview share one balanced security scope.
/// Unsandboxed files often need no extension, so a false return is not a denial.
private final class FileAccess {
    let url: URL
    private let scoped: Bool
    var metadata: URLResourceValues?

    init(_ url: URL) {
        self.url = url
        scoped = url.startAccessingSecurityScopedResource()
        metadata = Self.readMetadata(url)
    }

    deinit {
        if scoped { url.stopAccessingSecurityScopedResource() }
    }

    static func readMetadata(_ url: URL) -> URLResourceValues? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        guard let values = try? fresh.resourceValues(forKeys: [
            .isRegularFileKey, .isAliasFileKey, .isSymbolicLinkKey, .isReadableKey,
            .fileResourceIdentifierKey, .volumeIsLocalKey, .ubiquitousItemDownloadingStatusKey,
            .fileSizeKey, .contentModificationDateKey, .contentTypeKey
        ]), values.isRegularFile == true, values.isReadable == true, values.volumeIsLocal == true,
            values.isAliasFile != true, values.isSymbolicLink != true,
            values.ubiquitousItemDownloadingStatus != .notDownloaded,
            values.fileResourceIdentifier != nil, values.fileSize != nil else { return nil }
        return values
    }
}

@MainActor
final class ShelfStore: ObservableObject {
    @Published private(set) var items: [ShelfItem] = []
    @Published private(set) var selected: Set<UUID> = []
    @Published private(set) var issue: String?

    private var files: [UUID: FileAccess] = [:]
    private var previews: [UUID: Task<Void, Never>] = [:]

    private func validated(_ url: URL) -> FileAccess? {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else { return nil }
        let file = FileAccess(url)
        return file.metadata == nil ? nil : file
    }

    @discardableResult
    func acceptOutput(_ result: ProcessingResult) -> Bool {
        accept(result.urls, selectingOnlyIncoming: true, expected: result.stamps)
    }

    @discardableResult
    func accept(_ urls: [URL], selectingOnlyIncoming: Bool = false,
                expected: [ProcessingJob.Stamp]? = nil) -> Bool {
        // Stage first. A single rejected file must not change the current batch.
        var incoming: [FileAccess] = []
        var seen = Set<String>()
        for (index, url) in urls.enumerated() {
            guard let file = validated(url) else {
                issue = "Choose readable local files only."
                return false
            }
            // Exclusive rename preserves the original inode. A file later
            // substituted at this path must never inherit the output selection.
            if let expected {
                guard expected.count == urls.count,
                      (try? ProcessingJob.Stamp(url)) == expected[index] else {
                    issue = "Output changed. Choose the file again."
                    return false
                }
            }
            if seen.insert(url.standardizedFileURL.path).inserted { incoming.append(file) }
        }
        guard !incoming.isEmpty else {
            issue = "Choose at least one file."
            return false
        }

        var next = items
        var selection: Set<UUID> = selectingOnlyIncoming ? [] : selected
        let positions = Dictionary(uniqueKeysWithValues: items.indices.map { (items[$0].url.standardizedFileURL.path, $0) })
        for file in incoming {
            if let index = positions[file.url.standardizedFileURL.path] {
                let id = next[index].id
                // An explicit drop can replace a file whose identity changed at the same path.
                next[index] = display(file, id: id)
                selection.insert(id)
            } else {
                let item = display(file, id: UUID())
                next.append(item)
                selection.insert(item.id)
            }
        }
        items = next
        selected = selection
        issue = nil
        return true
    }

    func refresh() {
        for index in items.indices {
            let id = items[index].id
            // A new file at the same path must not silently become the export.
            guard let file = files[id], let previous = file.metadata,
                  let fresh = FileAccess.readMetadata(file.url),
                  previous.fileResourceIdentifier?.isEqual(fresh.fileResourceIdentifier) == true else {
                previews.removeValue(forKey: id)?.cancel()
                if !items[index].unavailable { items[index].unavailable = true }
                continue
            }
            if items[index].unavailable || fresh.contentModificationDate != previous.contentModificationDate
                || fresh.fileSize != previous.fileSize {
                file.metadata = fresh
                items[index] = display(file, id: id)
            }
        }
    }

    func checkedURLs() -> [URL]? {
        guard !selected.isEmpty else {
            issue = "Select a file first."
            return nil
        }
        refresh()
        let chosen = items.filter { selected.contains($0.id) }
        guard chosen.count == selected.count, !chosen.contains(where: \.unavailable) else {
            issue = "Locate or deselect unavailable files."
            return nil
        }
        issue = nil
        return chosen.map(\.url)
    }

    @discardableResult
    func locate(_ id: UUID, at url: URL) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id && $0.unavailable }),
              let file = validated(url) else {
            issue = "Choose a readable local file."
            return false
        }
        guard !items.contains(where: { $0.id != id && $0.url.standardizedFileURL.path == url.standardizedFileURL.path })
        else {
            issue = "That file is already on the shelf."
            return false
        }
        items[index] = display(file, id: id)
        issue = nil
        return true
    }

    /// The caller supplies only completed moves. Failed entries keep their old references.
    func applyMoves(_ moved: [URL: URL]) {
        guard !moved.isEmpty else { return }
        let destinations = Set(moved.values.map { $0.standardizedFileURL.path })
        var next: [ShelfItem] = []
        var completed = Set<UUID>()
        for item in items {
            if let url = moved[item.url] {
                completed.insert(item.id)
                let destination = FileAccess(url)
                let original = files[item.id]?.metadata
                if let current = destination.metadata,
                   original?.fileResourceIdentifier?.isEqual(current.fileResourceIdentifier) == true {
                    next.append(display(destination, id: item.id))
                } else {
                    // A different file may already occupy the destination. Retain
                    // the old identity for recovery, never the replacement's.
                    discard(item.id)
                    destination.metadata = original
                    files[item.id] = destination
                    next.append(ShelfItem(id: item.id, url: url, name: url.lastPathComponent,
                                          details: item.details, preview: item.preview, unavailable: true))
                }
            } else if destinations.contains(item.url.standardizedFileURL.path) {
                // A stale reference to a previously deleted destination can no longer be used.
                discard(item.id)
            } else {
                next.append(item)
            }
        }
        items = next
        selected.formIntersection(items.map(\.id))
        let pending = selected.subtracting(completed)
        if !pending.isEmpty { selected = pending }
        if let only = items.first, items.count == 1 { selected = [only.id] }
        issue = nil
    }

    func toggle(_ id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
        issue = nil
    }

    func selectOnly(_ id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        selected = [id]
        issue = nil
    }

    func selectAll() {
        selected = Set(items.map(\.id))
        issue = nil
    }

    func deselectAll() {
        selected.removeAll()
        issue = nil
    }

    func clearIssue() { issue = nil }

    private func discard(_ id: UUID) {
        previews.removeValue(forKey: id)?.cancel()
        files[id] = nil
    }

    func remove(_ id: UUID) {
        discard(id)
        items.removeAll { $0.id == id }
        selected.remove(id)
        if let only = items.first, items.count == 1 { selected = [only.id] }
        issue = nil
    }

    func remove() {
        for preview in previews.values { preview.cancel() }
        previews.removeAll()
        files.removeAll()
        items.removeAll()
        deselectAll()
    }

    private func display(_ file: FileAccess, id: UUID) -> ShelfItem {
        previews.removeValue(forKey: id)?.cancel()
        files[id] = file
        let type = file.metadata?.contentType ?? .data
        let bytes = Int64(file.metadata?.fileSize ?? 0)
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        let initial = ShelfItem(id: id, url: file.url, name: file.url.lastPathComponent, details: size,
                                preview: NSWorkspace.shared.icon(for: type), unavailable: file.metadata == nil)
        guard type.conforms(to: .image), bytes <= 100_000_000 else { return initial }

        previews[id] = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let preview = await PreviewDecoder.shared.load(file.url)
            guard !Task.isCancelled, let self, self.files[id] === file else { return }
            self.previews[id] = nil
            guard let preview, let index = self.items.firstIndex(where: { $0.id == id }) else { return }
            var updated = initial
            updated.details += "  ·  " + preview.dimensions
            if let thumbnail = preview.thumbnail {
                updated.preview = NSImage(cgImage: thumbnail, size: .zero)
            }
            self.items[index] = updated
        }
        return initial
    }
}

private struct ImagePreview {
    let dimensions: String
    let thumbnail: CGImage?
}

/// Keep a large drop from launching an image decoder per file.
private actor PreviewDecoder {
    static let shared = PreviewDecoder()

    func load(_ url: URL) -> ImagePreview? {
        guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0 else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let dimensions = (5...8).contains(orientation) ? "\(height) × \(width)" : "\(width) × \(height)"
        guard !Task.isCancelled, width <= 100_000_000 / height else {
            return ImagePreview(dimensions: dimensions, thumbnail: nil)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return ImagePreview(dimensions: dimensions,
                            thumbnail: CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary))
    }
}
