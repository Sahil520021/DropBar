import AppKit
import Combine
import ImageIO
import UniformTypeIdentifiers

struct ShelfItem: Identifiable {
    let id: UUID
    var url: URL
    var name: String
    var bytes: Int64
    var details: String
    var preview: NSImage
    var unavailable = false
    /// The preview shows the file itself, not a type icon, so it can fill its frame.
    var isPhoto = false
    /// Versions of one file share a group and sit together, newest first.
    var group: UUID
    /// DropBar made this file from another one in its group.
    var isCopy = false

    var size: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

/// One line on the shelf. A file and the copies made from it share it.
struct ShelfRow: Identifiable {
    let current: ShelfItem
    let earlier: [ShelfItem]
    var id: UUID { current.group }
    /// The file the copies came from, if it is still held.
    var original: ShelfItem? { earlier.last.flatMap { $0.isCopy ? nil : $0 } }
    /// Measured against the original, so it stays true if either file changes later.
    var change: SizeChange? {
        original.map { SizeChange(input: $0.bytes, output: current.bytes) }
    }

    /// Names the control that shows the earlier versions.
    var earlierLabel: String {
        guard earlier.count == 1 else { return "\(earlier.count) earlier" }
        return original == nil ? "Earlier copy" : "Original"
    }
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
    @Published private(set) var items: [ShelfItem] = [] { didSet { lines = nil } }
    @Published private(set) var selected: Set<UUID> = []
    @Published private(set) var issue: String?
    /// Groups whose earlier versions are showing.
    @Published private(set) var revealed: Set<UUID> = [] { didSet { lines = nil } }
    /// The newest arrival, so a long list can scroll to it.
    @Published private(set) var latest: UUID?
    /// Where a Shift selection starts.
    private var anchor: UUID?
    /// What the last Shift selection added, so the next one can shrink it.
    private var extent: Set<UUID> = []

    /// Every row asks for these while drawing, so work them out once per change.
    private struct Lines {
        var rows: [ShelfRow] = []
        var visible: [ShelfItem] = []
        var sharedNames: Set<String> = []
    }
    private var lines: Lines?

    private var current: Lines {
        if let lines { return lines }
        var fresh = Lines()
        var start = items.startIndex
        while start < items.endIndex {
            let group = items[start].group
            let end = items[start...].firstIndex { $0.group != group } ?? items.endIndex
            let row = ShelfRow(current: items[start], earlier: Array(items[(start + 1)..<end]))
            fresh.rows.append(row)
            fresh.visible.append(row.current)
            if revealed.contains(group) { fresh.visible += row.earlier }
            start = end
        }
        var names = Set<String>()
        for file in fresh.visible where !names.insert(file.name).inserted { fresh.sharedNames.insert(file.name) }
        lines = fresh
        return fresh
    }

    var rows: [ShelfRow] { current.rows }

    /// Every file with a line of its own right now. Only these can be selected.
    var visible: [ShelfItem] { current.visible }

    /// Names used by more than one line, which need their folder beside them.
    var sharedNames: Set<String> { current.sharedNames }

    private var files: [UUID: FileAccess] = [:]
    private var previews: [UUID: Task<Void, Never>] = [:]

    private func validated(_ url: URL) -> FileAccess? {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else { return nil }
        let file = FileAccess(url)
        return file.metadata == nil ? nil : file
    }

    /// Pass the inputs when each output is a new version of the file at the same position.
    /// It then takes over that file’s row. Other outputs get rows of their own.
    @discardableResult
    func acceptOutput(_ result: ProcessingResult, versionsOf inputs: [URL] = []) -> Bool {
        guard !inputs.isEmpty, inputs.count == result.urls.count else {
            return accept(result.urls, selectingOnlyIncoming: true, expected: result.stamps)
        }
        guard let outputs = stage(result.urls, expected: result.stamps) else { return false }
        // The names were free, so a row already using one points at a file that is gone.
        let paths = Set(result.urls.map { $0.standardizedFileURL.path })
        for item in items where paths.contains(item.url.standardizedFileURL.path) { discard(item.id) }
        var next = items.filter { !paths.contains($0.url.standardizedFileURL.path) }
        var selection = Set<UUID>()
        for (input, file) in zip(inputs, outputs) {
            let source = next.first { $0.url == input }
            let item = display(file, id: UUID(), group: source?.group, isCopy: source != nil)
            let index = source.flatMap { source in next.firstIndex { $0.group == source.group } }
            next.insert(item, at: index ?? next.endIndex)
            revealed.remove(item.group)
            selection.insert(item.id)
            latest = item.id
        }
        items = next
        selected = selection
        extent = []
        revealSelected() // Two versions of one file can go through a tool together.
        issue = nil
        settle()
        return true
    }

    /// Give a file that is no longer related to its group a row of its own, just below.
    private func detach(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var next = items
        var item = next.remove(at: index)
        let end = next.lastIndex { $0.group == item.group }
        guard item.isCopy || end != nil else { return }
        item.group = UUID()
        item.isCopy = false
        next.insert(item, at: end.map { $0 + 1 } ?? index)
        items = next
    }

    private func revealSelected() {
        for row in rows where row.earlier.contains(where: { selected.contains($0.id) }) { revealed.insert(row.id) }
    }

    /// Keep the selection on files that can be seen. A lone file is always selected.
    private func settle() {
        let rows = rows
        revealed.formIntersection(rows.filter { !$0.earlier.isEmpty }.map(\.id))
        for row in rows where !revealed.contains(row.id) {
            let hidden = row.earlier.map(\.id)
            guard !selected.isDisjoint(with: hidden) else { continue }
            selected.subtract(hidden)
            selected.insert(row.current.id)
        }
        selected.formIntersection(items.map(\.id))
        let visible = visible
        if visible.count == 1 { selected = [visible[0].id] }
    }

    func toggleEarlier(_ group: UUID) {
        if revealed.contains(group) { revealed.remove(group) } else { revealed.insert(group) }
        issue = nil
        settle()
    }

    /// Point each replaced row at its new file. Rows keep their place and selection.
    /// Returns false if an output changed before it could be bound.
    @discardableResult
    func applyReplacements(_ result: ProcessingResult) -> Bool {
        let outputs = Dictionary(zip(result.replaced, zip(result.urls, result.stamps)), uniquingKeysWith: { $1 })
        let destinations = Set(result.urls.map { $0.standardizedFileURL.path })
        var next: [ShelfItem] = []
        var completed = Set<UUID>()
        var unrelated: [UUID] = []
        var intact = true
        for item in items {
            if let (url, stamp) = outputs[item.url] {
                completed.insert(item.id)
                if let file = validated(url), (try? ProcessingJob.Stamp(url)) == stamp {
                    next.append(display(file, id: item.id))
                } else {
                    // Never adopt a different file that took the output's place.
                    intact = false
                    discard(item.id)
                    next.append(item.missing(at: url))
                }
                // A replaced original is no longer the file its copies came from.
                if !item.isCopy { unrelated.append(item.id) }
            } else if destinations.contains(item.url.standardizedFileURL.path) {
                // The name was free, so this row pointed at a file that no longer exists.
                discard(item.id)
            } else {
                next.append(item)
            }
        }
        items = next
        unrelated.forEach(detach)
        selected.formIntersection(items.map(\.id))
        if result.issue != nil { selected.subtract(completed) }
        settle()
        issue = intact ? nil : "Output changed. Choose the file again."
        return intact
    }

    /// Check every file first. A single rejected file must not change the current batch.
    private func stage(_ urls: [URL], expected: [ProcessingJob.Stamp]?) -> [FileAccess]? {
        var incoming: [FileAccess] = []
        var seen = Set<String>()
        for (index, url) in urls.enumerated() {
            guard let file = validated(url) else {
                issue = "Choose readable local files only."
                return nil
            }
            // Exclusive rename preserves the original inode. A file later
            // substituted at this path must never inherit the output selection.
            if let expected {
                guard expected.count == urls.count,
                      (try? ProcessingJob.Stamp(url)) == expected[index] else {
                    issue = "Output changed. Choose the file again."
                    return nil
                }
            }
            if seen.insert(url.standardizedFileURL.path).inserted { incoming.append(file) }
        }
        guard !incoming.isEmpty else {
            issue = "Choose at least one file."
            return nil
        }
        return incoming
    }

    @discardableResult
    func accept(_ urls: [URL], selectingOnlyIncoming: Bool = false,
                expected: [ProcessingJob.Stamp]? = nil) -> Bool {
        guard let incoming = stage(urls, expected: expected) else { return false }
        var next = items
        var unrelated: [UUID] = []
        var selection: Set<UUID> = selectingOnlyIncoming ? [] : selected
        let positions = Dictionary(uniqueKeysWithValues: items.indices.map { (items[$0].url.standardizedFileURL.path, $0) })
        for file in incoming {
            if let index = positions[file.url.standardizedFileURL.path] {
                let id = next[index].id
                if !isSame(file, as: id) { unrelated.append(id) }
                // An explicit drop can replace a file whose identity changed at the same path.
                next[index] = display(file, id: id)
                selection.insert(id)
                latest = id
            } else {
                let item = display(file, id: UUID())
                next.append(item)
                selection.insert(item.id)
                latest = item.id
            }
        }
        items = next
        unrelated.forEach(detach)
        selected = selection
        extent = []
        // Adding a hidden original again brings it back into view.
        revealSelected()
        issue = nil
        settle()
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
            issue = visible.count == 1 ? "File unavailable" : "Locate or deselect unavailable files."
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
        let same = isSame(file, as: id)
        items[index] = display(file, id: id)
        if !same { detach(id) }
        settle()
        issue = nil
        return true
    }

    /// A moved file keeps its identity. A different one at the same path does not.
    private func isSame(_ file: FileAccess, as id: UUID) -> Bool {
        files[id]?.metadata?.fileResourceIdentifier?.isEqual(file.metadata?.fileResourceIdentifier) == true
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
                    next.append(item.missing(at: url))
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
        settle()
        issue = nil
    }

    func toggle(_ id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
        anchor = id
        extent = []
        issue = nil
    }

    /// Select like Finder. A plain click picks one file, Command toggles and Shift
    /// takes everything from the last clicked file.
    func select(_ id: UUID, toggling: Bool = false, extending: Bool = false) {
        let visible = visible.map(\.id)
        guard visible.count > 1, let end = visible.firstIndex(of: id) else { return }
        if toggling { return toggle(id) }
        guard extending, let start = anchor.flatMap(visible.firstIndex(of:)) ?? visible.firstIndex(where: selected.contains)
        else { return selectOnly(id) }
        anchor = visible[start]
        let range = Set(visible[min(start, end)...max(start, end)])
        selected = selected.subtracting(extent).union(range)
        extent = range
        issue = nil
    }

    /// The next file up or down, for the arrow keys.
    func neighbor(of id: UUID, offset: Int) -> UUID? {
        let visible = visible.map(\.id)
        guard let index = visible.firstIndex(of: id), visible.indices.contains(index + offset) else { return nil }
        return visible[index + offset]
    }

    func selectOnly(_ id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        selected = [id]
        anchor = id
        extent = []
        issue = nil
    }

    func selectAll() {
        selected = Set(visible.map(\.id))
        extent = []
        issue = nil
    }

    func deselectAll() {
        selected.removeAll()
        extent = []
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
        settle()
        issue = nil
    }

    /// A closed row stands for the file and its earlier versions. Once they are showing,
    /// each goes on its own. So does a missing copy, since its original may still be there.
    func removesVersions(_ id: UUID) -> Bool {
        guard let row = rows.first(where: { $0.current.id == id }) else { return false }
        return !row.earlier.isEmpty && !row.current.unavailable && !revealed.contains(row.id)
    }

    /// Forget what the line shows.
    func removeLine(_ id: UUID) {
        guard removesVersions(id), let row = rows.first(where: { $0.current.id == id }) else { return remove(id) }
        for item in row.earlier { discard(item.id) }
        items.removeAll { $0.group == row.id && $0.id != id }
        remove(id)
    }

    func remove() {
        for preview in previews.values { preview.cancel() }
        previews.removeAll()
        files.removeAll()
        items.removeAll()
        revealed.removeAll()
        latest = nil
        deselectAll()
    }

    /// A row keeps its place among its versions unless the caller says otherwise.
    private func display(_ file: FileAccess, id: UUID, group: UUID? = nil, isCopy: Bool = false) -> ShelfItem {
        previews.removeValue(forKey: id)?.cancel()
        files[id] = file
        let type = file.metadata?.contentType ?? .data
        let bytes = Int64(file.metadata?.fileSize ?? 0)
        let known = items.first { $0.id == id }
        var initial = ShelfItem(id: id, url: file.url, name: file.url.lastPathComponent, bytes: bytes, details: "",
                                preview: NSWorkspace.shared.icon(for: type), unavailable: file.metadata == nil,
                                group: known?.group ?? group ?? id, isCopy: known?.isCopy ?? isCopy)
        initial.details = initial.size
        guard type.conforms(to: .image), bytes <= 100_000_000 else { return initial }

        previews[id] = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let preview = await PreviewDecoder.shared.load(file.url)
            guard !Task.isCancelled, let self, self.files[id] === file else { return }
            self.previews[id] = nil
            guard let preview, let index = self.items.firstIndex(where: { $0.id == id }) else { return }
            // The row may have joined other versions while this was loading.
            var updated = self.items[index]
            updated.details = updated.size + "  ·  " + preview.dimensions
            if let thumbnail = preview.thumbnail {
                updated.preview = NSImage(cgImage: thumbnail, size: .zero)
                updated.isPhoto = true
            }
            self.items[index] = updated
        }
        return initial
    }
}

private extension ShelfItem {
    func missing(at url: URL) -> ShelfItem {
        var item = self
        item.url = url
        item.name = url.lastPathComponent
        item.unavailable = true
        return item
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
