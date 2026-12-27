import AppKit
import SwiftUI
import XCTest
@testable import DropBar

final class FileRowTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func write(_ name: String, bytes: Int, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    private func result(_ urls: [URL], replaced: [URL] = []) throws -> ProcessingResult {
        ProcessingResult(urls: urls, sizes: SizeChange(input: 1, output: 1),
                         stamps: try urls.map(ProcessingJob.Stamp.init), replaced: replaced)
    }

    @MainActor
    func testACopySharesTheRowAndEachVersionStaysUsable() async throws {
        let folder = try folder()
        let source = try write("Lake.jpg", bytes: 4_800, in: folder)
        let other = try write("Notes.txt", bytes: 10, in: folder)
        let copy = try write("Lake-compressed.jpg", bytes: 1_200, in: folder)
        let store = ShelfStore()
        XCTAssertTrue(store.accept([source, other]))
        XCTAssertTrue(store.acceptOutput(try result([copy]), versionsOf: [source]))

        XCTAssertEqual(store.rows.map(\.current.name), ["Lake-compressed.jpg", "Notes.txt"])
        let row = store.rows[0]
        XCTAssertEqual(row.original?.url, source)
        XCTAssertEqual(row.earlierLabel, "Original")
        XCTAssertEqual(row.change?.difference, "75% smaller")
        XCTAssertEqual(row.change?.shortDifference, "−75%")
        // Dragging the row and running a tool use the new version.
        XCTAssertEqual(store.checkedURLs(), [copy])
        XCTAssertEqual(store.dragFiles(from: row.current.id)?.map(\.url), [copy])
        store.selectAll()
        XCTAssertEqual(store.checkedURLs(), [copy, other], "A hidden original is never selected")

        store.toggleEarlier(row.id)
        XCTAssertEqual(store.visible.map(\.url), [copy, source, other])
        let original = try XCTUnwrap(row.original)
        XCTAssertEqual(store.dragFiles(from: original.id)?.map(\.url), [copy, source, other].filter { $0 == source })
        XCTAssertEqual(store.checkedURLs(), [source])
        // Closing the row hands the selection to the version that is still showing.
        store.toggleEarlier(row.id)
        XCTAssertEqual(store.checkedURLs(), [copy])
    }

    @MainActor
    func testNewVersionsStackAndCompareWithTheOriginal() async throws {
        let folder = try folder()
        let source = try write("A.png", bytes: 1_000, in: folder)
        let first = try write("A-compressed.jpg", bytes: 400, in: folder)
        let second = try write("A-compressed-converted.png", bytes: 1_500, in: folder)
        let store = ShelfStore()
        XCTAssertTrue(store.accept([source]))
        XCTAssertTrue(store.acceptOutput(try result([first]), versionsOf: [source]))
        store.toggleEarlier(store.rows[0].id)
        XCTAssertTrue(store.acceptOutput(try result([second]), versionsOf: [first]))
        XCTAssertEqual(store.rows.count, 1)
        XCTAssertTrue(store.revealed.isEmpty, "A new version closes the row again")
        XCTAssertEqual(store.items.map(\.url), [second, first, source])
        XCTAssertEqual(store.rows[0].earlierLabel, "2 earlier")
        XCTAssertEqual(store.rows[0].change?.difference, "50% larger")
        // Without the original there is nothing honest to compare with.
        store.remove(try XCTUnwrap(store.rows[0].original).id)
        XCTAssertNil(store.rows[0].change)
        XCTAssertEqual(store.rows[0].earlierLabel, "Earlier copy")
        store.remove(store.items[1].id)
        XCTAssertTrue(store.rows[0].earlier.isEmpty)
        XCTAssertEqual(store.checkedURLs(), [second])
    }

    @MainActor
    func testRemovingAClosedRowForgetsAllVersionsAndAnOpenOneGoesSingly() async throws {
        let folder = try folder()
        let source = try write("A.jpg", bytes: 100, in: folder)
        let copy = try write("A-resized.png", bytes: 60, in: folder)
        let store = ShelfStore()
        func fill() throws {
            store.remove()
            XCTAssertTrue(store.accept([source]))
            XCTAssertTrue(store.acceptOutput(try result([copy]), versionsOf: [source]))
        }
        try fill()
        store.removeLine(store.rows[0].current.id)
        XCTAssertTrue(store.items.isEmpty)
        try fill()
        store.toggleEarlier(store.rows[0].id)
        store.removeLine(store.rows[0].current.id)
        XCTAssertEqual(store.checkedURLs(), [source])
        XCTAssertTrue(store.revealed.isEmpty)
        try fill()
        store.toggleEarlier(store.rows[0].id)
        store.removeLine(store.items[1].id)
        XCTAssertEqual(store.checkedURLs(), [copy])
        XCTAssertNil(store.rows[0].change)
        XCTAssertTrue([source, copy].allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    @MainActor
    func testBatchVersionsJoinTheirOwnRowsAndOtherOutputsStandAlone() async throws {
        let folder = try folder()
        let sources = try ["a.png", "b.png", "c.png"].map { try write($0, bytes: 500, in: folder) }
        let copies = try ["a.heic", "c.heic"].map { try write($0, bytes: 200, in: folder) }
        let zip = try write("a.zip", bytes: 900, in: folder)
        let store = ShelfStore()
        XCTAssertTrue(store.accept(sources))
        XCTAssertTrue(store.acceptOutput(try result(copies), versionsOf: [sources[0], sources[2]]))
        XCTAssertEqual(store.rows.map(\.current.name), ["a.heic", "b.png", "c.heic"])
        XCTAssertEqual(store.checkedURLs(), copies)
        XCTAssertTrue(store.acceptOutput(try result([zip])))
        XCTAssertEqual(store.rows.map(\.current.name), ["a.heic", "b.png", "c.heic", "a.zip"])
        XCTAssertNil(store.rows[3].change)

        for tool in [ContextTool.compress, .convert, .resize, .compressPDF, .compressVideo, .mp4, .m4a] {
            XCTAssertTrue(tool.makesVersion, tool.rawValue)
        }
        for tool in [ContextTool.zip, .mergePDF, .imagesToPDF, .pdfToImages, .audio] {
            XCTAssertFalse(tool.makesVersion, tool.rawValue)
        }
    }

    @MainActor
    func testTwoVersionsOfOneFileCanGoThroughATogether() async throws {
        let folder = try folder()
        let source = try write("a.jpg", bytes: 500, in: folder)
        let copy = try write("a-compressed.jpg", bytes: 200, in: folder)
        let outputs = try ["x.png", "y.png"].map { try write($0, bytes: 300, in: folder) }
        let store = ShelfStore()
        XCTAssertTrue(store.accept([source]))
        XCTAssertTrue(store.acceptOutput(try result([copy]), versionsOf: [source]))
        store.toggleEarlier(store.rows[0].id)
        store.selectAll()
        XCTAssertTrue(store.acceptOutput(try result(outputs), versionsOf: [copy, source]))
        XCTAssertEqual(store.rows.count, 1)
        XCTAssertEqual(store.items.count, 4)
        XCTAssertEqual(Set(try XCTUnwrap(store.checkedURLs())), Set(outputs), "Both results stay selected and visible")
        XCTAssertTrue(store.selected.isSubset(of: Set(store.visible.map(\.id))))
    }

    @MainActor
    func testDroppingAHiddenOriginalAgainShowsIt() async throws {
        let folder = try folder()
        let source = try write("a.jpg", bytes: 500, in: folder)
        let copy = try write("a-compressed.jpg", bytes: 200, in: folder)
        let store = ShelfStore()
        XCTAssertTrue(store.accept([source]))
        XCTAssertTrue(store.acceptOutput(try result([copy]), versionsOf: [source]))
        XCTAssertTrue(store.accept([source], selectingOnlyIncoming: true))
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.visible.count, 2)
        XCTAssertEqual(store.checkedURLs(), [source])
    }

    @MainActor
    func testAnOutputThatTakesAMissingFilesNameReplacesItsRow() async throws {
        let folder = try folder()
        let source = try write("a.png", bytes: 500, in: folder)
        let name = try write("a-converted.jpg", bytes: 50, in: folder)
        let store = ShelfStore()
        XCTAssertTrue(store.accept([source, name]))
        try FileManager.default.removeItem(at: name)
        let copy = try write("a-converted.jpg", bytes: 200, in: folder)
        XCTAssertTrue(store.acceptOutput(try result([copy]), versionsOf: [source]))
        XCTAssertEqual(store.items.map(\.url), [copy, source])
        XCTAssertEqual(store.rows.count, 1)
    }

    @MainActor
    func testReplacingKeepsTheRowSimple() async throws {
        let folder = try folder()
        let source = try write("a.png", bytes: 500, in: folder)
        let store = ShelfStore()
        XCTAssertTrue(store.accept([source]))
        let finished = try write("a.jpg", bytes: 200, in: folder)
        XCTAssertTrue(store.applyReplacements(try result([finished], replaced: [source])))
        XCTAssertEqual(store.rows.count, 1)
        XCTAssertTrue(store.rows[0].earlier.isEmpty)
        XCTAssertNil(store.rows[0].change)

        // Replacing a copy leaves the real original where it is.
        let copy = try write("a-resized.png", bytes: 300, in: folder)
        XCTAssertTrue(store.acceptOutput(try result([copy]), versionsOf: [finished]))
        let smaller = try write("a-resized.jpg", bytes: 100, in: folder)
        XCTAssertTrue(store.applyReplacements(try result([smaller], replaced: [copy])))
        XCTAssertEqual(store.rows.map(\.current.url), [smaller])
        XCTAssertEqual(store.rows[0].original?.url, finished)

        // Replacing the original ends the comparison. Its copy came from a file that is gone.
        store.toggleEarlier(store.rows[0].id)
        store.selectOnly(store.items[1].id)
        let changed = try write("a.heic", bytes: 90, in: folder)
        XCTAssertTrue(store.applyReplacements(try result([changed], replaced: [finished])))
        XCTAssertEqual(store.rows.map(\.current.url), [smaller, changed])
        XCTAssertTrue(store.rows.allSatisfy { $0.earlier.isEmpty })
        XCTAssertEqual(store.checkedURLs(), [changed])
    }

    @MainActor
    func testSelectionFollowsFinder() async throws {
        let folder = try folder()
        let store = ShelfStore()
        XCTAssertTrue(store.accept(try (1...5).map { try write("\($0).txt", bytes: $0, in: folder) }))
        let ids = store.items.map(\.id)
        func picked() -> [Int] { ids.indices.filter { store.selected.contains(ids[$0]) } }
        XCTAssertEqual(picked(), [0, 1, 2, 3, 4])
        store.select(ids[1])
        XCTAssertEqual(picked(), [1])
        store.select(ids[3], extending: true)
        XCTAssertEqual(picked(), [1, 2, 3])
        store.select(ids[0], extending: true)
        XCTAssertEqual(picked(), [0, 1], "Shift moves the end, not the start")
        store.select(ids[4], toggling: true)
        XCTAssertEqual(picked(), [0, 1, 4])
        store.select(ids[3], extending: true)
        XCTAssertEqual(picked(), [0, 1, 3, 4], "Shift adds to earlier picks")
        store.select(ids[0], toggling: true)
        XCTAssertEqual(picked(), [1, 3, 4])
        store.select(ids[2])
        store.select(ids[4], extending: true)
        store.selectAll()
        store.select(ids[3], extending: true)
        XCTAssertEqual(picked().count, 5, "Shift after Select All must not drop files")
        XCTAssertEqual(store.neighbor(of: ids[1], offset: 1), ids[2])
        XCTAssertNil(store.neighbor(of: ids[0], offset: -1))
        // One file has nothing to choose between, so a click must not deselect it.
        for id in ids.dropFirst() { store.removeLine(id) }
        store.select(ids[0], toggling: true)
        XCTAssertEqual(picked(), [0])
    }

    func testDifferencesAreHonest() {
        func change(_ a: Int64, _ b: Int64) -> SizeChange { SizeChange(input: a, output: b) }
        XCTAssertEqual(change(4_800_000, 1_200_000).difference, "75% smaller")
        XCTAssertEqual(change(1_000, 1_120).difference, "12% larger")
        XCTAssertEqual(change(1_000, 1_000).difference, "Same size")
        XCTAssertNil(change(1_000, 1_000).shortDifference)
        XCTAssertEqual(change(100_000, 99_999).difference, "<1% smaller")
        XCTAssertEqual(change(100_000, 1).difference, ">99% smaller")
        XCTAssertEqual(change(0, 10).difference, "Same size")
    }

    func testTheMainButtonSaysWhatItDoes() {
        var options = ToolOptions()
        options.format = "png"
        XCTAssertEqual(ContextTool.convert.actionTitle(options, count: 1), "Create PNG copy")
        XCTAssertEqual(ContextTool.convert.actionTitle(options, count: 3), "Create 3 PNG copies")
        XCTAssertEqual(ContextTool.compress.actionTitle(options, count: 1), "Create JPEG copy")
        XCTAssertEqual(ContextTool.resize.actionTitle(options, count: 1), "Create resized PNG")
        XCTAssertEqual(ContextTool.mergePDF.actionTitle(options, count: 2), "Merge 2 PDFs")
        options.replacing = true
        XCTAssertEqual(ContextTool.convert.actionTitle(options, count: 1), "Replace with PNG")
        XCTAssertEqual(ContextTool.compress.actionTitle(options, count: 2), "Replace 2 with JPEG")
        XCTAssertEqual(ContextTool.resize.actionTitle(options, count: 1), "Replace original")
        XCTAssertEqual(ContextTool.resize.actionTitle(options, count: 1, copies: true), "Replace copy")
    }

    func testWarningsAppearOnlyWhenSomethingIsLost() throws {
        var options = ToolOptions()
        XCTAssertNotNil(ContextTool.convert.warning(options, transparent: true))
        XCTAssertNil(ContextTool.convert.warning(options, transparent: false))
        options.format = "png"
        XCTAssertNil(ContextTool.convert.warning(options, transparent: true))
        XCTAssertNotNil(ContextTool.compress.warning(options, transparent: true))
        XCTAssertNotNil(ContextTool.compressPDF.warning(options, transparent: false))

        let folder = try folder()
        for alpha in [true, false] {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: alpha ? 4 : 3,
                hasAlpha: alpha, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let url = folder.appendingPathComponent("\(alpha).png")
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
            XCTAssertEqual(ImageProcessor.hasTransparency(url), alpha)
        }
    }

    @MainActor
    func testAClickOnTheRowGapsSelectsAndTheMenuCanRemove() async throws {
        _ = NSApplication.shared
        let folder = try folder()
        let store = ShelfStore()
        XCTAssertTrue(store.accept(try ["a.txt", "b.txt"].map { try write($0, bytes: 5, in: folder) }))
        let state = ShelfState()
        state.expanded = true
        state.fileCount = 2
        state.listed = true
        var removed: [UUID] = []
        let actions = ShelfActions(expand: {}, choose: {}, hide: {}, copy: {}, share: {}, reveal: {}, move: {},
                                   locate: { _ in }, remove: { removed.append($0) }, clear: {})
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: state.size),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        let host = EdgeHostingView(rootView: ShelfView(store: store, state: state, actions: actions))
        host.sizingOptions = []
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        for x in [30, 66, 200, 330] {
            let point = host.convert(NSPoint(x: x, y: 101), to: host.superview)
            let row = try XCTUnwrap(host.hitTest(point) as? FileDragView, "x \(x)")
            XCTAssertEqual(row.id, store.items[1].id)
        }
        let row = try XCTUnwrap(host.hitTest(host.convert(NSPoint(x: 200, y: 62), to: host.superview)) as? FileDragView)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                     windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                                                     clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(row.menu(for: event))
        XCTAssertEqual(menu.items.map(\.title), ["Remove from Shelf"])
        menu.performActionForItem(at: 0)
        XCTAssertEqual(removed, [store.items[0].id])
    }

    @MainActor
    func testADifferentFileLeavesTheGroup() async throws {
        let folder = try folder()
        let source = try write("a.jpg", bytes: 500, in: folder)
        let copy = try write("a-compressed.jpg", bytes: 200, in: folder)
        let store = ShelfStore()
        XCTAssertTrue(store.accept([source]))
        XCTAssertTrue(store.acceptOutput(try result([copy]), versionsOf: [source]))
        // A new file saved at the original’s path is not what the copy came from.
        try FileManager.default.moveItem(at: source, to: folder.appendingPathComponent("old.jpg"))
        try Data(repeating: 1, count: 100).write(to: source)
        XCTAssertTrue(store.accept([source], selectingOnlyIncoming: true))
        XCTAssertEqual(store.rows.map(\.current.url), [copy, source])
        XCTAssertTrue(store.rows.allSatisfy { $0.change == nil })

        // Locating a missing copy at an unrelated file must not call that file a copy.
        let precious = try write("Precious.jpg", bytes: 900, in: folder)
        try FileManager.default.removeItem(at: copy)
        store.refresh()
        XCTAssertTrue(store.locate(store.items[0].id, at: precious))
        XCTAssertFalse(store.items[0].isCopy)
        // Finding the same file again after a move keeps its place.
        let resized = try write("Precious-resized.png", bytes: 90, in: folder)
        XCTAssertTrue(store.acceptOutput(try result([resized]), versionsOf: [precious]))
        let moved = folder.appendingPathComponent("moved.png")
        try FileManager.default.moveItem(at: resized, to: moved)
        store.refresh()
        XCTAssertTrue(store.locate(store.items[0].id, at: moved))
        XCTAssertEqual(store.rows[0].original?.url, precious)
    }

    @MainActor
    func testRemovingAMissingCopyKeepsItsOriginal() async throws {
        let folder = try folder()
        let source = try write("a.jpg", bytes: 500, in: folder)
        let copy = try write("a-compressed.jpg", bytes: 200, in: folder)
        let store = ShelfStore()
        XCTAssertTrue(store.accept([source]))
        XCTAssertTrue(store.acceptOutput(try result([copy]), versionsOf: [source]))
        XCTAssertTrue(store.removesVersions(store.items[0].id))
        try FileManager.default.removeItem(at: copy)
        store.refresh()
        XCTAssertFalse(store.removesVersions(store.items[0].id))
        store.removeLine(store.items[0].id)
        XCTAssertEqual(store.checkedURLs(), [source])
    }

    /// Render the header next to a cutout and look at the pixels.
    @MainActor
    func testTheHeaderKeepsClearOfTheCutoutAndShowsThePinOnlyWhilePinned() async throws {
        _ = NSApplication.shared
        let folder = try folder()
        let store = ShelfStore()
        XCTAssertTrue(store.accept([try write("a.txt", bytes: 5, in: folder)]))
        let state = ShelfState()
        state.expanded = true
        state.hasNotch = true
        state.fileCount = 1
        state.headingWidth = 452 / 2 - 185 / 2 - 48
        let actions = ShelfActions(expand: {}, choose: {}, hide: {}, copy: {}, share: {}, reveal: {}, move: {},
                                   locate: { _ in }, remove: { _ in }, clear: {})
        func ink(_ columns: ClosedRange<Int>) async throws -> Int {
            let host = NSHostingView(rootView: ShelfView(store: store, state: state, actions: actions))
            host.frame = NSRect(origin: .zero, size: state.size)
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let scale = bitmap.pixelsWide / Int(host.bounds.width)
            var count = 0
            for x in (columns.lowerBound * scale)..<(columns.upperBound * scale) {
                for y in 0..<(32 * scale) where (bitmap.colorAt(x: x, y: y)?.brightnessComponent ?? 0) > 0.2 { count += 1 }
            }
            return count
        }
        let cutout = 134...318
        let clear = try await ink(cutout)
        XCTAssertEqual(clear, 0)
        let unpinned = try await ink(340...400)
        XCTAssertEqual(unpinned, 0, "Only the gear belongs on the right")
        state.pinned = true
        let pinned = try await ink(340...400)
        XCTAssertGreaterThan(pinned, 0)
        let tools: [ContextTool] = [.compress, .resize, .convert, .imagesToPDF, .compressPDF, .mergePDF, .pdfToImages,
                                    .zip, .compressVideo, .mp4, .audio, .m4a]
        for tool in tools {
            state.stage = .configure(tool)
            let title = try await ink(20...133)
            XCTAssertGreaterThan(title, 0, tool.rawValue)
            let behind = try await ink(cutout)
            XCTAssertEqual(behind, 0, tool.rawValue)
        }
    }
}
