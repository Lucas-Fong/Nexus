import Foundation

enum DouyinQwenAudioFlash {
    private static let model = "qwen-audio-3.0-asr-flash"
    // Keep each Base64 JSON request comfortably below both the time limit and common gateway sizes.
    private static let targetClipSeconds = 210

    static func transcribe(
        _ wave: Data, apiKey: String, region: DouyinQwenRegion,
        onStage: @Sendable (String) async -> Void,
        send: DouyinCloudSpeechClient.Transport
    ) async throws -> [TimedSentence] {
        let ranges = try DouyinCloudAudio.sampleRanges(in: wave, targetClipSeconds: targetClipSeconds)
        var transcript: [TimedSentence] = []
        for (index, range) in ranges.enumerated() {
            try Task.checkCancellation()
            await onStage("千问 Audio 3.0 Flash 正在转录第 \(index + 1)/\(ranges.count) 段")
            let clip = ranges.count == 1 ? wave : DouyinCloudAudio.wave(wave, samples: range)
            let body = try JSONSerialization.data(withJSONObject: [
                "model": model,
                "input": ["messages": [["role": "user", "content": [[
                    "type": "input_audio", "input_audio": ["data": "data:audio/wav;base64,\(clip.base64EncodedString())"]
                ]]]]],
                "parameters": ["format": "wav", "sample_rate": String(DouyinCloudAudio.sampleRate)]
            ])
            let endpoint = region.endpoint.appendingPathComponent("services/aigc/multimodal-generation/generation")
            var request = URLRequest(url: endpoint, timeoutInterval: 300)
            request.httpMethod = "POST"
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("enable", forHTTPHeaderField: "X-DashScope-SSE")
            request.httpBody = body
            let duration = Double(range.count) / Double(DouyinCloudAudio.sampleRate)
            let offset = Double(range.lowerBound) / Double(DouyinCloudAudio.sampleRate)
            do {
                let (data, response) = try await send(request)
                let clipTranscript = try parse(data, isEventStream: response.mimeType?.lowercased() == "text/event-stream", duration: duration)
                transcript += clipTranscript.map { .init(start: $0.start + offset, end: $0.end + offset, text: $0.text) }
            } catch where index > 0 {
                try Task.checkCancellation()
                let reason = (error as? DouyinCloudSpeechError)?.localizedDescription ?? "连接千问服务失败。"
                throw DouyinCloudSpeechError.qwenClipFailed(index: index + 1, count: ranges.count, reason: reason)
            }
        }
        return transcript
    }

    private static func parse(_ data: Data, isEventStream: Bool, duration: Double) throws -> [TimedSentence] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let payloads = isEventStream ? eventPayloads(data) : [data]
        var sentences: [Int: TimedSentence] = [:]
        var accumulatedText = ""
        var sawOutput = false
        for payload in payloads {
            guard let response = try? decoder.decode(Response.self, from: payload) else {
                throw DouyinCloudSpeechError.invalidResponse(.qwenAudioFlash)
            }
            if let code = response.code, !code.isEmpty {
                if code == "AllocationQuota.FreeTierOnly" { throw DouyinCloudSpeechError.qwenFreeQuotaOnly }
                throw DouyinCloudSpeechError.invalidResponse(.qwenAudioFlash)
            }
            guard let output = response.output else { continue }
            sawOutput = true
            if let text = output.text, !text.isEmpty { accumulatedText = text }
            if let sentence = output.sentence, sentence.sentenceEnd, let end = sentence.endTime,
               sentence.beginTime >= 0, end >= sentence.beginTime, sentence.beginTime / 1000 < duration {
                sentences[sentence.sentenceId] = .init(
                    start: sentence.beginTime / 1000,
                    end: min(duration, end / 1000),
                    text: sentence.text
                )
            }
        }
        guard sawOutput else { throw DouyinCloudSpeechError.invalidResponse(.qwenAudioFlash) }
        let ordered = sentences.values.sorted { $0.start < $1.start }
        let fullText = accumulatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let timedText = ordered.map(\.text).joined()
        guard !fullText.isEmpty, normalized(timedText) != normalized(fullText) else { return ordered }

        // A JSON response can provide complete text with timing only for its last sentence.
        // Preserve timing for the matching part and give the rest the known audio bounds.
        if let first = ordered.first, first.start > 0, fullText.hasSuffix(timedText) {
            let prefix = String(fullText.dropLast(timedText.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return [.init(start: 0, end: first.start, text: prefix)] + ordered
        }
        if let last = ordered.last, last.end < duration, fullText.hasPrefix(timedText) {
            let suffix = String(fullText.dropFirst(timedText.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return ordered + [.init(start: last.end, end: duration, text: suffix)]
        }
        return [.init(start: 0, end: duration, text: fullText)]
    }

    private static func eventPayloads(_ data: Data) -> [Data] {
        var result: [Data] = []
        var lines: [String] = []

        func finishEvent() {
            let payload = lines.joined(separator: "\n")
            if !payload.isEmpty && payload != "[DONE]" {
                result.append(Data(payload.utf8))
            }
            lines.removeAll(keepingCapacity: true)
        }

        for line in String(decoding: data, as: UTF8.self).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if line.isEmpty {
                finishEvent()
            } else if line.hasPrefix("data:") {
                let value = line.dropFirst(5)
                lines.append(String(value.first == " " ? value.dropFirst() : value))
            }
        }
        finishEvent()
        return result
    }

    private static func normalized(_ text: String) -> String {
        text.filter { !$0.isWhitespace && !$0.isPunctuation }
    }
}

private struct Response: Decodable {
    struct Output: Decodable {
        struct Sentence: Decodable {
            let sentenceId: Int
            let beginTime: Double
            let endTime: Double?
            let sentenceEnd: Bool
            let text: String
        }
        let sentence: Sentence?
        let text: String?
    }
    let code: String?
    let output: Output?
}
