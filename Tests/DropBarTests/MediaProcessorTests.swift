import AVFoundation
import XCTest
@testable import DropBar

final class MediaProcessorTests: XCTestCase {
    private let files = FileManager.default
    private var root: URL!

    override func setUpWithError() throws {
        root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try files.removeItem(at: root)
    }

    private func audioFixture() throws -> URL {
        let url = root.appendingPathComponent("tone.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        buffer.frameLength = buffer.frameCapacity
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        for i in 0..<Int(buffer.frameLength) {
            channel[i] = 0.3 * sin(Float(i) * 440 * 2 * .pi / 44_100)
        }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return url
    }

    private func silentMovie() async throws -> URL {
        let url = root.appendingPathComponent("silent.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.jpeg, AVVideoWidthKey: 320, AVVideoHeightKey: 240
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
        let frame = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(frame, [])
        memset(CVPixelBufferGetBaseAddress(frame), 255, CVPixelBufferGetDataSize(frame))
        CVPixelBufferUnlockBaseAddress(frame, [])
        let deadline = ContinuousClock.now + .seconds(10)
        for tick in 0..<24 {
            while !input.isReadyForMoreMediaData && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(5))
            }
            guard input.isReadyForMoreMediaData,
                  adaptor.append(frame, withPresentationTime: CMTime(value: Int64(tick), timescale: 24))
            else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
        return url
    }

    func testM4AIsDecodableAndCannotOverwriteAnExistingFile() async throws {
        let source = try audioFixture()
        let original = try Data(contentsOf: source)
        let output = root.appendingPathComponent("tone.m4a")
        let finished = expectation(description: "Finished after validating output")
        try await MediaProcessor.process(source, operation: .extractAudio, to: output) { progress in
            XCTAssertTrue((0...1).contains(progress))
            if progress == 1 { finished.fulfill() }
        }
        await fulfillment(of: [finished], timeout: 1)
        let decoded = try AVAudioFile(forReading: output)
        XCTAssertEqual(Double(decoded.length) / decoded.processingFormat.sampleRate, 1, accuracy: 0.1)
        let saved = try Data(contentsOf: output)
        do {
            try await MediaProcessor.process(source, operation: .extractAudio, to: output) { _ in }
            XCTFail("An existing destination must not be overwritten")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: output), saved)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testSilentVideoConversionCompressionAndMissingAudio() async throws {
        let source = try await silentMovie()
        let estimate = try await MediaProcessor.estimatedSize(source)
        XCTAssertGreaterThan(estimate, 0)
        let original = try Data(contentsOf: source)
        let compressed = root.appendingPathComponent("smaller.mp4")
        let converted = root.appendingPathComponent("converted.mp4")
        try await MediaProcessor.process(source, operation: .compressVideo, to: compressed) { _ in }
        XCTAssertLessThan(try Data(contentsOf: compressed).count, original.count)
        try await MediaProcessor.process(source, operation: .convertMP4, to: converted) { _ in }
        for url in [compressed, converted] {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let size = try await XCTUnwrap(tracks.first).load(.naturalSize)
            XCTAssertLessThanOrEqual(size.width, 320)
            XCTAssertLessThanOrEqual(size.height, 240)
            let duration = try await asset.load(.duration)
            XCTAssertEqual(duration.seconds, 1, accuracy: 0.10)
        }
        let audio = root.appendingPathComponent("silent.m4a")
        do {
            try await MediaProcessor.process(source, operation: .extractAudio, to: audio) { _ in }
            XCTFail("Silent video must not produce audio")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("no audio"))
        }
        XCTAssertFalse(files.fileExists(atPath: audio.path))
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testCorruptInputAndCancellationLeaveNoOutput() async throws {
        let input = root.appendingPathComponent("broken.mp4")
        let output = root.appendingPathComponent("output.mp4")
        try Data("not video".utf8).write(to: input)
        do {
            try await MediaProcessor.process(input, operation: .convertMP4, to: output) { _ in }
            XCTFail("Invalid media must not be exported")
        } catch {}
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await MediaProcessor.process(input, operation: .compressVideo, to: output) { _ in }
        }
        do {
            try await cancelled.value
            XCTFail("Cancellation was ignored")
        } catch is CancellationError {}
        XCTAssertEqual(try files.contentsOfDirectory(atPath: root.path), ["broken.mp4"])
    }
}
