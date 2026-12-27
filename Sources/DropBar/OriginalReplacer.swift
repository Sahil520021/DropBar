import Darwin
import Foundation

extension ContextTool {
    /// Image edits map one input to one output, so the result can stand in for its source.
    var canReplace: Bool { [.compress, .convert, .resize].contains(self) }

    /// Re-encoding a file that already has the chosen format or size only costs quality.
    /// As a copy that is harmless. As a replacement it is not, so leave those files alone.
    func replaceable(_ urls: [URL], options: ToolOptions,
                     edge: (URL) -> Int? = ImageProcessor.longestEdge) -> [URL] {
        switch self {
        case .convert: urls.filter { !OriginalReplacer.sameFormat($0.pathExtension, options.format) }
        // Keep unreadable files in the job so it can report them.
        case .resize: urls.filter { (edge($0) ?? .max) > options.maxPixel }
        default: urls
        }
    }
}

/// Puts one finished output where its original was and moves the original to the Trash.
/// Output and original must share a volume. Nothing is ever deleted permanently.
struct OriginalReplacer: Sendable {
    enum Problem: LocalizedError, Equatable {
        case blocked(String), trash(String), interrupted(String)

        var errorDescription: String? {
            switch self {
            case .blocked(let name): "Couldn’t replace \(name). Save a copy to another folder."
            case .trash(let name): "Couldn’t move \(name) to the Trash. Choose New copy instead."
            case .interrupted(let name): "\(name) is in the Trash. Move it back and try again."
            }
        }
    }

    var trash: @Sendable (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }

    /// Returns the published location. The name changes only when the format does.
    func replace(_ original: URL, stamp: ProcessingJob.Stamp, with output: URL) throws -> URL {
        let name = original.lastPathComponent
        try check(original, stamp)
        // Trash the visible file so Finder records its real location. A second link
        // in the private folder can restore the name without reading the Trash.
        let backup = output.deletingLastPathComponent().appendingPathComponent("original-" + UUID().uuidString)
        guard link(original.path, backup.path) == 0 else { throw Problem.blocked(name) }
        defer { unlink(backup.path) }

        let target: URL
        if Self.sameFormat(original.pathExtension, output.pathExtension) {
            do { try trash(original) } catch { throw recover(original, from: backup, or: Problem.trash(name)) }
            guard Self.publish(output, at: original) == 0 else {
                throw recover(original, from: backup, or: Problem.blocked(name))
            }
            target = original
        } else {
            let finished = try ProcessingJob.Stamp(output)
            target = try publishBeside(original, output)
            do {
                try check(original, stamp)
                try trash(original)
            } catch {
                // Take the new file back out so a failure leaves the folder as it was.
                // Leave the path alone if something else has replaced that file.
                if (try? ProcessingJob.Stamp(target)) == finished { _ = Self.publish(target, at: output) }
                throw recover(original, from: backup, or: error as? ProcessingJob.Problem ?? Problem.trash(name))
            }
        }
        // An access list can forbid deletion, so it must not reach the private folder’s output.
        copyfile(backup.path, target.path, nil, copyfile_flags_t(COPYFILE_ACL))
        return target
    }

    private func publishBeside(_ original: URL, _ output: URL) throws -> URL {
        let folder = original.deletingLastPathComponent()
        let base = original.deletingPathExtension().lastPathComponent
        for index in 1...1000 {
            let name = base + (index == 1 ? "" : " \(index)") + "." + output.pathExtension
            let target = folder.appendingPathComponent(name, isDirectory: false)
            let code = Self.publish(output, at: target)
            if code == 0 { return target }
            if code != EEXIST { break }
        }
        throw Problem.blocked(original.lastPathComponent)
    }

    /// Put the original back if it left its place, then report why the replacement stopped.
    private func recover(_ original: URL, from backup: URL, or problem: Error) -> Error {
        var info = stat()
        var saved = stat()
        guard lstat(backup.path, &saved) == 0 else { return problem }
        if lstat(original.path, &info) == 0 {
            return info.st_ino == saved.st_ino || problem is ProcessingJob.Problem
                ? problem : Problem.interrupted(original.lastPathComponent)
        }
        return Self.publish(backup, at: original) == 0 ? problem : Problem.interrupted(original.lastPathComponent)
    }

    private func check(_ url: URL, _ stamp: ProcessingJob.Stamp) throws {
        guard try ProcessingJob.Stamp(url) == stamp else { throw ProcessingJob.Problem.changed }
    }

    /// Never overwrites. Returns 0 or the reason as an errno value.
    private static func publish(_ source: URL, at target: URL) -> Int32 {
        renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
    }

    static func sameFormat(_ a: String, _ b: String) -> Bool {
        func normal(_ value: String) -> String {
            let lower = value.lowercased()
            return lower == "jpeg" ? "jpg" : lower
        }
        return normal(a) == normal(b)
    }

    /// Refuse locked or delete-protected files before any work, so one cannot stop a batch halfway.
    static func checkRemovable(_ original: URL) throws {
        let deletePermitted: Int32 = 1 << 12 // _DELETE_OK in sys/unistd.h
        guard access(original.path, deletePermitted) == 0 else { throw Problem.blocked(original.lastPathComponent) }
    }

    /// Keep who can read the file, its creation date and its Finder tags. Encoders start from scratch.
    static func carryAttributes(from original: URL, to output: URL) throws {
        var info = stat()
        guard lstat(original.path, &info) == 0 else { throw Problem.blocked(original.lastPathComponent) }
        var file = output
        var values = URLResourceValues()
        values.creationDate = try original.resourceValues(forKeys: [.creationDateKey]).creationDate
        try? file.setResourceValues(values)
        let tags = "com.apple.metadata:_kMDItemUserTags"
        let length = getxattr(original.path, tags, nil, 0, 0, 0)
        if length > 0 {
            var bytes = [UInt8](repeating: 0, count: length)
            if getxattr(original.path, tags, &bytes, length, 0, 0) == length {
                setxattr(output.path, tags, bytes, length, 0, 0)
            }
        }
        // Last, because a read-only file refuses the tags.
        guard chmod(output.path, info.st_mode & 0o777) == 0 else { throw Problem.blocked(original.lastPathComponent) }
    }
}
