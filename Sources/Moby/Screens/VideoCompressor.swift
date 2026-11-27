import AVFoundation
import Foundation
import MobyCore

/// Reads videos' properties and compresses them to H.264 and AAC in MP4. See
/// SPECIFICATIONS.md section 6, "Video compression".
enum VideoCompressor {

    /// A video's duration, and its size as displayed, or nil if unreadable.
    static func info(_ url: URL) async -> VideoCompression.Info? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform),
              let duration = try? await asset.load(.duration).seconds, duration > 0 else { return nil }
        let shown = size.applying(transform)
        return VideoCompression.Info(duration: duration, width: Int(abs(shown.width)), height: Int(abs(shown.height)))
    }

    /// Compresses a video following a plan, reporting progress from 0 to 1.
    /// Returns the new file, which the caller must delete.
    static func compress(_ url: URL, plan: VideoCompression.Plan, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let failed = MediaRules.Rejected(message: "This video couldn't be compressed on this device.")
        let folder = FileManager.default.temporaryDirectory
        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           Double(free) < Double(plan.estimatedSize) * 1.1 {
            throw MediaRules.Rejected(message: "There isn't enough free storage to compress this video.")
        }
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else { throw failed }
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
        let transform = try await videoTrack.load(.preferredTransform)
        let sideways = abs(transform.b) == 1 && abs(transform.c) == 1

        let out = folder.appendingPathComponent("\(UUID().uuidString).mp4")
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: out, fileType: .mp4)

        // Decode to pixels, then encode at the planned size and bitrate. The
        // encoded size is stored unrotated, with the rotation as a transform.
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        let (encodedWidth, encodedHeight) = sideways ? (plan.height, plan.width) : (plan.width, plan.height)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: encodedWidth,
            AVVideoHeightKey: encodedHeight,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: plan.videoBitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
            // H.264 in browsers is SDR.
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        videoInput.transform = transform
        videoInput.expectsMediaDataInRealTime = false
        guard reader.canAdd(videoOutput), writer.canAdd(videoInput) else { throw failed }
        reader.add(videoOutput)
        writer.add(videoInput)

        var audioPair: (AVAssetReaderTrackOutput, AVAssetWriterInput)?
        if let audioTrack {
            let audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 2,
                AVSampleRateKey: 44_100,
                AVEncoderBitRateKey: 160_000,
            ])
            if reader.canAdd(audioOutput), writer.canAdd(audioInput) {
                reader.add(audioOutput)
                writer.add(audioInput)
                audioPair = (audioOutput, audioInput)
            }
        }

        guard reader.startReading(), writer.startWriting() else { throw failed }
        writer.startSession(atSourceTime: .zero)

        let queue = DispatchQueue(label: "org.mobyapp.compress")
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await pump(videoOutput, into: videoInput, on: queue) { time in
                    if duration > 0 { progress(min(1, time.seconds / duration)) }
                }
            }
            if let (output, input) = audioPair {
                group.addTask { await pump(output, into: input, on: queue) { _ in } }
            }
        }

        if Task.isCancelled || reader.status == .failed {
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: out)
            if Task.isCancelled { throw CancellationError() }
            throw failed
        }
        await writer.finishWriting()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: out)
            throw failed
        }
        return out
    }

    /// Copies samples from a reader output to a writer input until done.
    private static func pump(_ output: AVAssetReaderTrackOutput, into input: AVAssetWriterInput, on queue: DispatchQueue,
                             onSample: @escaping (CMTime) -> Void) async {
        let track = Track(output: output, input: input)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            track.input.requestMediaDataWhenReady(on: queue) {
                while track.input.isReadyForMoreMediaData {
                    guard let sample = track.output.copyNextSampleBuffer() else {
                        track.input.markAsFinished()
                        continuation.resume()
                        return
                    }
                    onSample(CMSampleBufferGetPresentationTimeStamp(sample))
                    track.input.append(sample)
                }
            }
        }
    }

    /// A reader output and writer input, for passing to AVFoundation's
    /// callback. Neither is Sendable, but after `pump` hands them over they
    /// are only used in that callback, which runs on one serial queue.
    private struct Track: @unchecked Sendable {
        let output: AVAssetReaderTrackOutput
        let input: AVAssetWriterInput
    }
}
