import Darwin
import Foundation

struct MoveResult: Sendable {
    let moved: [URL: URL]
    let issue: String?
}

/// Capture the selected files before the picker opens. The caller holds their
/// access scopes until it has applied the returned URL changes to the shelf.
struct FileMover: Sendable {
    private enum Problem: String, LocalizedError {
        case empty = "Select files to move."
        case changed = "A file changed or is unavailable. Select it again."
        case folder = "Choose a writable local folder."
        case same = "A file is already there. Choose another folder."
        case volume = "Choose a folder on the same volume."
        case duplicate = "Two files have the same name. Move them separately."
        case occupied = "A name is taken. Choose another folder."
        case denied = "Check file and folder permissions."

        var errorDescription: String? { rawValue }
    }

    private struct Identity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t

        init(_ url: URL) throws {
            var file = url
            file.removeAllCachedResourceValues()
            var info = stat()
            guard FileMover.local(file),
                  lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  let values = try? file.resourceValues(forKeys: [
                    .isReadableKey, .isAliasFileKey, .volumeIsLocalKey, .ubiquitousItemDownloadingStatusKey
                  ]), values.isReadable == true, values.isAliasFile != true, values.volumeIsLocal == true,
                  values.ubiquitousItemDownloadingStatus != .notDownloaded else { throw Problem.changed }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    private let sources: [(file: URL, identity: Identity)]

    init(sources: [URL]) throws {
        guard !sources.isEmpty else { throw Problem.empty }
        self.sources = try sources.map { ($0, try Identity($0)) }
    }

    private static func local(_ url: URL) -> Bool {
        url.isFileURL && [nil, "", "localhost"].contains(url.host) && !url.path.utf8.contains(0)
    }

    func move(to folder: URL) -> MoveResult {
        var moved: [URL: URL] = [:]
        do {
            guard Self.local(folder) else { throw Problem.folder }
            let directory = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard directory >= 0 else { throw Problem.folder }
            defer { close(directory) }
            var destination = stat()
            guard fstat(directory, &destination) == 0, access(folder.path, W_OK | X_OK) == 0,
                  let volume = try? folder.resourceValues(forKeys: [
                    .volumeIsLocalKey, .volumeSupportsCaseSensitiveNamesKey
                  ]), volume.volumeIsLocal == true else { throw Problem.folder }

            // Refuse predictable failures for the whole batch before moving anything.
            var names = Set<String>()
            for (file, identity) in sources {
                guard try Identity(file) == identity else { throw Problem.changed }
                guard identity.device == destination.st_dev else { throw Problem.volume }
                var parent = stat()
                guard stat(file.deletingLastPathComponent().path, &parent) == 0 else { throw Problem.changed }
                if parent.st_dev == destination.st_dev && parent.st_ino == destination.st_ino { throw Problem.same }
                let name = file.lastPathComponent
                let key = volume.volumeSupportsCaseSensitiveNames == true
                    ? name : name.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
                guard names.insert(key).inserted else { throw Problem.duplicate }
                var existing = stat()
                guard fstatat(directory, name, &existing, AT_SYMLINK_NOFOLLOW) != 0 else { throw Problem.occupied }
                guard errno == ENOENT else { throw Problem.folder }
            }

            for (file, identity) in sources {
                guard try Identity(file) == identity else { throw Problem.changed }
                // RENAME_EXCL also protects a destination created after preflight.
                // Never fall back to copy-and-delete across volumes.
                let name = file.lastPathComponent
                guard renameatx_np(AT_FDCWD, file.path, directory, name, UInt32(RENAME_EXCL)) == 0 else {
                    switch errno {
                    case EEXIST: throw Problem.occupied
                    case EXDEV: throw Problem.volume
                    case ENOENT: throw Problem.changed
                    default: throw Problem.denied
                    }
                }
                moved[file] = folder.appendingPathComponent(name, isDirectory: false)
            }
            return MoveResult(moved: moved, issue: nil)
        } catch {
            let progress = moved.isEmpty ? "" : "Moved \(moved.count) of \(sources.count). The remaining files are selected. "
            return MoveResult(moved: moved, issue: progress + error.localizedDescription)
        }
    }
}
