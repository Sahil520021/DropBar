@preconcurrency import AVFoundation
import Foundation

enum MediaProcessor {
    enum Operation: Sendable {
        case compressVideo, convertMP4, extractAudio

        var preset: String {
            switch self {
            case .compressVideo: return AVAssetExportPresetMediumQuality
            case .convertMP4: return AVAssetExportPresetHighestQuality
            case .extractAudio: return AVAssetExportPresetAppleM4A
            }
        }
    }

    private enum Problem: String, LocalizedError {
        case unreadable = "Choose a readable local audio or video file."
        case unsupported = "This media format can’t be exported. Try another file."
        case noAudio = "This file has no audio track."
        case noVideo = "This file has no video track."
        case occupied = "The destination already exists. Choose another name."
        case export = "Couldn’t export this file. Check available disk space or try another file."
        case notSmaller = "Compression didn’t reduce the size. Keep the original."

        var errorDescription: String? { rawValue }
    }

    private static func asset(_ url: URL) -> AVURLAsset {
        // A reference movie must never read from the network or another file.
        AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
    }

    static func estimatedSize(_ input: URL) async throws -> Int64 {
        let source = asset(input)
        guard let session = AVAssetExportSession(asset: source, presetName: Operation.compressVideo.preset),
              session.supportedFileTypes.contains(.mp4) else { throw Problem.unsupported }
        session.outputFileType = .mp4
        session.timeRange = CMTimeRange(start: .zero, duration: try await source.load(.duration))
        return try await session.estimatedOutputFileLengthInBytes
    }

    static func process(_ input: URL, operation: Operation, to output: URL,
                        progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        let files = FileManager.default
        guard input.isFileURL, output.isFileURL, [nil, "", "localhost"].contains(input.host),
              [nil, "", "localhost"].contains(output.host),
              let source = try? input.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              source.isRegularFile == true, source.isSymbolicLink != true,
              let inputSize = source.fileSize, inputSize > 0 else { throw Problem.unreadable }
        guard !files.fileExists(atPath: output.path) else { throw Problem.occupied }

        let audio = operation == .extractAudio
        let type: AVFileType = audio ? .m4a : .mp4
        let track: AVMediaType = audio ? .audio : .video
        let original = asset(input)
        guard let tracks = try? await original.loadTracks(withMediaType: track) else {
            try Task.checkCancellation()
            throw Problem.unreadable
        }
        guard !tracks.isEmpty else { throw audio ? Problem.noAudio : Problem.noVideo }
        guard let session = AVAssetExportSession(asset: original, presetName: operation.preset),
              session.supportedFileTypes.contains(type) else { throw Problem.unsupported }

        // AVFoundation may leave sidecars when cancelled. Keep the entire
        // export in a private directory and move out only the validated file.
        let work = output.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let temporary = work.appendingPathComponent(audio ? "audio.m4a" : "video.mp4")
        try Task.checkCancellation()
        do {
            try files.createDirectory(at: work, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: work) }
            try await export(session, to: temporary, type: type, progress: progress)
            try Task.checkCancellation()
            let result = asset(temporary)
            let duration = try await result.load(.duration)
            let outputTracks = try await result.loadTracks(withMediaType: track)
            guard !outputTracks.isEmpty, duration.seconds.isFinite, duration.seconds > 0,
                  let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0
            else { throw Problem.export }
            guard operation != .compressVideo || size < inputSize else { throw Problem.notSmaller }
            try Task.checkCancellation()
            try files.moveItem(at: temporary, to: output)
            progress(1)
        } catch {
            try Task.checkCancellation()
            throw (error as? Problem) ?? Problem.export
        }
    }

    private static func export(_ session: AVAssetExportSession, to url: URL, type: AVFileType,
                               progress: @escaping @Sendable (Double) -> Void) async throws {
        if #available(macOS 15, *) {
            let states = session.states(updateInterval: 0.15)
            let monitor = Task {
                for await state in states {
                    if Task.isCancelled { break }
                    if case .exporting(let value) = state, value.fractionCompleted < 1 {
                        progress(value.fractionCompleted)
                    }
                }
            }
            do {
                try await session.export(to: url, as: type)
            } catch {
                monitor.cancel()
                throw error
            }
            monitor.cancel()
            await monitor.value
        } else {
            session.outputURL = url
            session.outputFileType = type
            let monitor = Task {
                while !Task.isCancelled {
                    let fraction = Double(session.progress)
                    if fraction < 1 { progress(fraction) }
                    try await Task.sleep(for: .milliseconds(150))
                }
            }
            await withTaskCancellationHandler {
                if !Task.isCancelled { await session.export() }
            } onCancel: {
                session.cancelExport()
            }
            monitor.cancel()
            _ = await monitor.result
            try Task.checkCancellation()
            guard session.status == .completed else { throw Problem.export }
        }
    }
}
