import AVFoundation
import Foundation
import ImageIO
import Speech
import UniformTypeIdentifiers

public enum DouyinVideoProcessingError: LocalizedError {
    case osVersion
    case unsupportedSpeech
    case unreadableVideo
    case missingAudio
    case emptyTranscript
    case transcriptionFailed
    case noFrames

    public var errorDescription: String? {
        switch self {
        case .osVersion: "本机视频转录需要 macOS 26 或更新版本。"
        case .unsupportedSpeech: "本机暂时无法使用普通话语音模型。"
        case .unreadableVideo: "无法读取完整的视频。请选择可播放的 MP4 或 MOV 文件。"
        case .missingAudio: "这段视频没有可用的音轨。"
        case .emptyTranscript: "已读完整段音轨，未识别到可转录的普通话。"
        case .transcriptionFailed: "语音转录中断。请确认系统可以下载普通话语音模型后重试。"
        case .noFrames: "无法从这段视频提取画面。"
        }
    }
}

public enum DouyinVideoProcessor {
    public static func process(
        videoURL: URL,
        sourceURL: URL,
        title: String,
        onStage: @Sendable (String) async -> Void = { _ in }
    ) async throws -> DouyinVideoNote {
        guard #available(macOS 26, *) else { throw DouyinVideoProcessingError.osVersion }
        let asset = AVURLAsset(url: videoURL)
        guard let duration = try? await asset.load(.duration).seconds, duration.isFinite, duration > 0,
              let videoTracks = try? await asset.loadTracks(withMediaType: .video), !videoTracks.isEmpty else {
            throw DouyinVideoProcessingError.unreadableVideo
        }
        guard let audioTracks = try? await asset.loadTracks(withMediaType: .audio), !audioTracks.isEmpty else {
            throw DouyinVideoProcessingError.missingAudio
        }
        await onStage("正在提取完整音轨")
        let audioURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("m4a")
        defer { try? FileManager.default.removeItem(at: audioURL) }
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw DouyinVideoProcessingError.missingAudio
        }
        do {
            try await export.export(to: audioURL, as: .m4a)
        } catch {
            try Task.checkCancellation()
            throw DouyinVideoProcessingError.unreadableVideo
        }

        let segments = try await transcribe(audioURL, onStage: onStage)
        guard !segments.isEmpty else { throw DouyinVideoProcessingError.emptyTranscript }
        await onStage("正在选取代表性画面")
        let frames = try await extractFrames(from: asset, duration: duration)
        guard !frames.isEmpty else { throw DouyinVideoProcessingError.noFrames }
        return .init(
            title: title, sourceURL: sourceURL, duration: duration,
            transcript: DouyinVideoNote.paragraphs(from: segments), frames: frames
        )
    }

    @available(macOS 26, *)
    private static func transcribe(
        _ audioURL: URL,
        onStage: @Sendable (String) async -> Void
    ) async throws -> [DouyinTranscriptSegment] {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "zh_CN")) else {
            throw DouyinVideoProcessingError.unsupportedSpeech
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        do {
            if let installation = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                await onStage("正在下载 macOS 普通话转录模型")
                try await installation.downloadAndInstall()
            }

            await onStage("正在转录整段音频")
            let file = try AVAudioFile(forReading: audioURL)
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            return try await withThrowingTaskGroup(of: [DouyinTranscriptSegment].self) { group in
                group.addTask {
                    var transcript: [DouyinTranscriptSegment] = []
                    for try await result in transcriber.results where result.isFinal {
                        let text = String(result.text.characters)
                        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            transcript.append(.init(seconds: result.range.start.seconds, endSeconds: result.range.end.seconds, text: text))
                        }
                    }
                    return transcript
                }
                do {
                    if let lastSample = try await analyzer.analyzeSequence(from: file) {
                        try await analyzer.finalizeAndFinish(through: lastSample)
                    } else {
                        await analyzer.cancelAndFinishNow()
                    }
                    return try await group.next() ?? []
                } catch {
                    await analyzer.cancelAndFinishNow()
                    throw error
                }
            }
        } catch {
            try Task.checkCancellation()
            throw DouyinVideoProcessingError.transcriptionFailed
        }
    }

    private struct FrameSample {
        let seconds: Double
        let image: CGImage
        let pixels: [UInt8]
    }

    private static func extractFrames(from asset: AVAsset, duration: Double) async throws -> [DouyinVideoFrame] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
        let sampleCount = min(36, max(3, Int(min(duration * 2, 36))))
        var samples: [FrameSample] = []
        for index in 0..<sampleCount {
            try Task.checkCancellation()
            let timestamp = duration * (Double(index) + 0.5) / Double(sampleCount)
            let time = CMTime(seconds: timestamp, preferredTimescale: 600)
            guard let result = try? await generator.image(at: time),
                  let pixels = thumbnailPixels(result.image) else { continue }
            samples.append(.init(seconds: result.actualTime.seconds, image: result.image, pixels: pixels))
        }

        // Pick the first usable frame, then the most visually distinct remaining frames.
        guard let first = samples.first else { return [] }
        var selected = [first]
        var candidates = Array(samples.dropFirst())
        while selected.count < 8, !candidates.isEmpty {
            let distances = candidates.map { sample in
                selected.map { difference(sample.pixels, $0.pixels) }.min() ?? 0
            }
            guard let index = distances.indices.max(by: { distances[$0] < distances[$1] }),
                  distances[index] > 5 else { break }
            selected.append(candidates.remove(at: index))
        }
        return selected.sorted { $0.seconds < $1.seconds }.compactMap { sample in
            let data = NSMutableData()
            guard let image = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
                return nil
            }
            CGImageDestinationAddImage(image, sample.image, [kCGImageDestinationLossyCompressionQuality: 0.84] as CFDictionary)
            guard CGImageDestinationFinalize(image) else { return nil }
            return .init(seconds: sample.seconds, jpeg: data as Data)
        }
    }

    private static func thumbnailPixels(_ image: CGImage) -> [UInt8]? {
        let side = 24
        let bytesPerPixel = 4
        var pixels = [UInt8](repeating: 0, count: side * side * bytesPerPixel)
        let drewImage = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * bytesPerPixel, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drewImage ? pixels : nil
    }

    private static func difference(_ first: [UInt8], _ second: [UInt8]) -> Int {
        zip(first, second).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / first.count
    }
}
