import Foundation
import NaturalLanguage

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
                transcript += clipTranscript.map {
                    .init(start: $0.start + offset, end: $0.end + offset, text: $0.text, hasTimecode: $0.hasTimecode)
                }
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
        var sentences: [Int: Response.Output.Sentence] = [:]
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
                sentences[sentence.sentenceId] = sentence
            }
        }
        guard sawOutput else { throw DouyinCloudSpeechError.invalidResponse(.qwenAudioFlash) }
        let ordered = sentences.values.sorted { $0.beginTime < $1.beginTime }
            .flatMap { paragraphs(for: $0, duration: duration) }
        let fullText = accumulatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fullText.isEmpty, normalized(ordered.map(\.text).joined()) != normalized(fullText) else { return ordered }
        return reconcile(ordered, with: fullText, duration: duration)
    }

    private static func paragraphs(for sentence: Response.Output.Sentence, duration: Double) -> [TimedSentence] {
        let start = sentence.beginTime / 1000
        let end = min(duration, (sentence.endTime ?? sentence.beginTime) / 1000)
        if let words = sentence.words, !words.isEmpty,
           let textRuns = timedWords(words, in: sentence.text, end: end) {
            let english = !sentence.text.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) }
            return DouyinVideoNote.paragraphs(from: textRuns, english: english).map {
                .init(start: $0.seconds, end: $0.endSeconds, text: $0.text)
            }
        }
        return splitText(sentence.text, start: start, end: end, firstTimed: true)
    }

    private static func timedWords(
        _ words: [Response.Output.Sentence.Word], in text: String, end: Double
    ) -> [DouyinTranscriptSegment]? {
        let indexed = IndexedText(text)
        let keys = words.map { normalized($0.text) }
        guard keys.joined() == indexed.key, keys.allSatisfy({ !$0.isEmpty }),
              keys.reduce(0, { $0 + $1.count }) == indexed.positions.count else { return nil }
        var cursor = 0
        var result: [DouyinTranscriptSegment] = []
        for (word, key) in zip(words, keys) {
            let next = cursor + key.count
            let start = word.beginTime / 1000
            guard start >= (result.last?.seconds ?? 0), start <= end, word.endTime >= word.beginTime else { return nil }
            let lastCharacter = indexed.positions[next - 1]
            let afterWord = text.index(after: lastCharacter)
            let trailing = text[afterWord..<indexed.boundary(next)]
            let punctuation = trailing.allSatisfy(\.isWhitespace) ? word.punctuation ?? "" : ""
            let run = String(text[indexed.boundary(cursor)..<afterWord]) + punctuation + trailing
            result.append(.init(seconds: start, endSeconds: min(end, word.endTime / 1000), text: run))
            cursor = next
        }
        return result
    }

    private static func reconcile(_ timed: [TimedSentence], with text: String, duration: Double) -> [TimedSentence] {
        let indexed = IndexedText(text)
        var cursor = 0
        var end = 0.0
        var result: [TimedSentence] = []
        for item in timed {
            let key = normalized(item.text)
            guard !key.isEmpty, let range = indexed.match(key, from: cursor) else { continue }
            if cursor < range.lowerBound {
                let gap = indexed.text[indexed.boundary(cursor)..<indexed.boundary(range.lowerBound)]
                result += splitText(String(gap), start: min(end, item.start), end: item.start)
            }
            result.append(item)
            cursor = range.upperBound
            end = item.end
        }
        if cursor < indexed.key.count || result.isEmpty {
            let suffix = indexed.text[indexed.boundary(cursor)...]
            result += splitText(String(suffix), start: end, end: duration)
        }
        return result
    }

    private static func splitText(_ text: String, start: Double, end: Double, firstTimed: Bool = false) -> [TimedSentence] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        let tokens = tokenizer.tokens(for: text.startIndex..<text.endIndex)
        let ranges = tokens.isEmpty ? [text.startIndex..<text.endIndex] : tokens
        return ranges.enumerated().map { index, range in
            .init(start: start, end: end, text: String(text[range]), hasTimecode: firstTimed && index == 0)
        }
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
            struct Word: Decodable {
                let beginTime: Double
                let endTime: Double
                let text: String
                let punctuation: String?
            }

            let sentenceId: Int
            let beginTime: Double
            let endTime: Double?
            let sentenceEnd: Bool
            let text: String
            let words: [Word]?
        }
        let sentence: Sentence?
        let text: String?
    }
    let code: String?
    let output: Output?
}

private struct IndexedText {
    let text: String
    let key: String
    let positions: [String.Index]

    init(_ text: String) {
        self.text = text
        positions = text.indices.filter { !text[$0].isWhitespace && !text[$0].isPunctuation }
        key = String(positions.map { text[$0] })
    }

    func boundary(_ offset: Int) -> String.Index {
        if offset == 0 { return text.startIndex }
        return offset < positions.count ? positions[offset] : text.endIndex
    }

    func match(_ value: String, from offset: Int) -> Range<Int>? {
        let start = key.index(key.startIndex, offsetBy: offset)
        guard let match = key.range(of: value, options: .caseInsensitive, range: start..<key.endIndex) else { return nil }
        let lower = offset + key.distance(from: start, to: match.lowerBound)
        return lower..<(lower + key.distance(from: match.lowerBound, to: match.upperBound))
    }
}
