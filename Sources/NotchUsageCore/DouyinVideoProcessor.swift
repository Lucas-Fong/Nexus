import AVFoundation
import Foundation
import Speech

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
        case .osVersion: "转录需要 macOS 26 或更新版本。"
        case .unsupportedSpeech: "本机暂时无法使用所选的语音模型。"
        case .unreadableVideo: "无法读取完整的音频或视频。请选择可播放的媒体文件。"
        case .missingAudio: "这个文件没有可用的音轨。"
        case .emptyTranscript: "已读完整段音轨，未识别到可转录的语音。"
        case .transcriptionFailed: "语音转录中断。请确认系统可以下载所选语言的语音模型后重试。"
        case .noFrames: "无法从这段视频提取画面。"
        }
    }
}

public enum DouyinVideoProcessor {
    public static func process(
        mediaURL: URL,
        sourceURL: URL?,
        title: String,
        requiresVideo: Bool = true,
        speech: DouyinSpeechRoute = .onDevice(english: false),
        coverJPEG: Data? = nil,
        onStage: @Sendable (String) async -> Void = { _ in }
    ) async throws -> DouyinVideoNote {
        guard #available(macOS 26, *) else { throw DouyinVideoProcessingError.osVersion }
        let asset = AVURLAsset(url: mediaURL)
        guard let duration = try? await asset.load(.duration).seconds, duration.isFinite, duration > 0,
              let videoTracks = try? await asset.loadTracks(withMediaType: .video),
              !requiresVideo || !videoTracks.isEmpty else {
            throw DouyinVideoProcessingError.unreadableVideo
        }
        guard let audioTracks = try? await asset.loadTracks(withMediaType: .audio), !audioTracks.isEmpty else {
            throw DouyinVideoProcessingError.missingAudio
        }
        if speech.mode.isCloud && duration > DouyinCloudSpeechClient.durationLimit {
            throw DouyinCloudSpeechError.unsupportedAudio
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

        let transcript: [DouyinTranscriptSegment]
        switch speech {
        case .onDevice(let english):
            let segments = try await transcribe(audioURL, english: english, onStage: onStage)
            transcript = DouyinVideoNote.paragraphs(from: segments, english: english)
        case .qwenAudioFlash, .qwen, .paraformer:
            await onStage("正在准备云端转录音轨")
            let wave = try await DouyinCloudAudio.wave(from: audioURL)
            await onStage("正在上传音轨并等待\(speech.mode.title)返回转录")
            let recognized = try await DouyinCloudSpeechClient().transcribe(wave, duration: duration, using: speech, onStage: onStage)
            if speech.mode == .qwenAudioFlash && recognized.contains(where: { !$0.hasTimecode }) {
                do {
                    transcript = try await completeTimeline(recognized, audioURL: audioURL, onStage: onStage)
                } catch {
                    try Task.checkCancellation()
                    transcript = recognized
                }
            } else {
                transcript = recognized
            }
        }
        guard !transcript.isEmpty else { throw DouyinVideoProcessingError.emptyTranscript }
        let frames: [DouyinVideoFrame]
        if videoTracks.isEmpty {
            frames = []
        } else {
            await onStage("正在选取代表性画面")
            frames = try await DouyinKeyFrames.extract(from: asset, duration: duration)
            guard !frames.isEmpty else { throw DouyinVideoProcessingError.noFrames }
        }
        return .init(
            title: title, sourceURL: sourceURL, duration: duration,
            transcript: transcript, frames: frames, speechMode: speech.mode, coverJPEG: coverJPEG
        )
    }

    @available(macOS 26, *)
    static func completeTimeline(
        _ transcript: [DouyinTranscriptSegment],
        audioURL: URL,
        onStage: @Sendable (String) async -> Void
    ) async throws -> [DouyinTranscriptSegment] {
        let audio = AVURLAsset(url: audioURL)
        let duration = try await audio.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { return transcript }
        let english = !transcript.contains { row in
            row.text.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) }
        }
        // Short overlapping excerpts avoid gaps in the macOS dictation results on long audio.
        let secondsPerClip = 44.0
        let count = Int(ceil(duration / secondsPerClip))
        var reference: [DouyinTranscriptSegment] = []
        for index in 0..<count {
            try Task.checkCancellation()
            await onStage("正在本机对齐时间戳（\(index + 1)/\(count)）")
            let first = Double(index) * secondsPerClip
            let last = min(duration, first + secondsPerClip)
            let clipStart = max(0, first - 2)
            let clipEnd = min(duration, last + 2)
            do {
                let runs = try await recognizeExcerpt(audio, from: clipStart, to: clipEnd, english: english)
                for run in runs where run.hasTimecode && run.endSeconds > run.seconds {
                    let start = clipStart + run.seconds
                    let end = min(clipEnd, clipStart + run.endSeconds)
                    let midpoint = (start + end) / 2
                    guard midpoint >= first, midpoint < last else { continue }
                    reference.append(.init(seconds: start, endSeconds: end, text: run.text))
                }
            } catch {
                try Task.checkCancellation()
                if index == 0 { throw error }
            }
        }
        return DouyinTranscriptAlignment.fillMissingTimes(in: transcript, using: reference)
    }

    @available(macOS 26, *)
    private static func recognizeExcerpt(
        _ audio: AVURLAsset, from start: Double, to end: Double, english: Bool
    ) async throws -> [DouyinTranscriptSegment] {
        let clipURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("m4a")
        defer { try? FileManager.default.removeItem(at: clipURL) }
        guard let export = AVAssetExportSession(asset: audio, presetName: AVAssetExportPresetAppleM4A) else {
            throw DouyinVideoProcessingError.missingAudio
        }
        export.timeRange = .init(
            start: CMTime(seconds: start, preferredTimescale: 48_000),
            end: CMTime(seconds: end, preferredTimescale: 48_000)
        )
        try await export.export(to: clipURL, as: .m4a)
        return try await transcribe(clipURL, english: english, onStage: { _ in })
    }

    @available(macOS 26, *)
    private static func transcribe(
        _ audioURL: URL,
        english: Bool,
        onStage: @Sendable (String) async -> Void
    ) async throws -> [DouyinTranscriptSegment] {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: english ? "en_US" : "zh_CN")) else {
            throw DouyinVideoProcessingError.unsupportedSpeech
        }
        let transcriber = DictationTranscriber(locale: locale, preset: .timeIndexedLongDictation)
        do {
            if let installation = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                await onStage(english ? "正在下载 macOS 英文转录模型" : "正在下载 macOS 普通话转录模型")
                try await installation.downloadAndInstall()
            }

            await onStage("正在转录整段音频")
            let file = try AVAudioFile(forReading: audioURL)
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            return try await withThrowingTaskGroup(of: [DouyinTranscriptSegment].self) { group in
                group.addTask {
                    var transcript: [DouyinTranscriptSegment] = []
                    for try await result in transcriber.results where result.isFinal {
                        for run in result.text.runs {
                            let text = String(result.text[run.range].characters)
                            let range = run.audioTimeRange
                            let previousEnd = transcript.last?.endSeconds ?? result.range.start.seconds
                            let start = range?.start.seconds ?? max(previousEnd, result.range.start.seconds)
                            transcript.append(.init(
                                seconds: start, endSeconds: range?.end.seconds ?? start,
                                text: text, hasTimecode: range != nil
                            ))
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

}
