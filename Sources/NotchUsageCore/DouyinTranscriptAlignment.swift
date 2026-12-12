import Foundation

/// Uses matching speech from the same audio to recover approximate times for cloud text.
/// Every displayed time comes from a recognized audio range.
public enum DouyinTranscriptAlignment {
    private static let phraseLength = 5

    private struct AudioCharacter {
        let value: Character
        let start: Double
        let end: Double
    }

    private struct Match {
        let text: Int
        let audio: Int
    }

    public static func fillMissingTimes(
        in transcript: [DouyinTranscriptSegment], using reference: [DouyinTranscriptSegment]
    ) -> [DouyinTranscriptSegment] {
        let audio = reference.filter { $0.hasTimecode && $0.endSeconds > $0.seconds }
            .sorted { $0.seconds < $1.seconds }
            .flatMap { run in
                characters(run.text).map { AudioCharacter(value: $0, start: run.seconds, end: run.endSeconds) }
            }
        let rows = transcript.map { characters($0.text) }
        let text = rows.flatMap { $0 }
        let audioText = audio.map(\.value)
        let anchors = orderedMatches(in: text, audio: audio, audioText: audioText)
        guard !anchors.isEmpty else { return transcript }
        let matches = matchCharacters(text, to: audioText, anchors: anchors)

        var nextKnownStarts: [Double?] = []
        var nextKnownStart: Double?
        for row in transcript.reversed() {
            nextKnownStarts.append(nextKnownStart)
            if row.hasTimecode { nextKnownStart = row.seconds }
        }
        nextKnownStarts.reverse()

        var offset = 0
        var previous = 0.0
        return transcript.enumerated().map { index, row in
            let end = offset + rows[index].count
            defer { offset = end }
            if row.hasTimecode {
                previous = max(previous, row.seconds)
                return row
            }
            let candidates = matches[offset..<end].compactMap { $0 }.map { audio[$0] }
            let upperBound = nextKnownStarts[index] ?? .infinity
            guard candidates.count >= max(min(3, rows[index].count), rows[index].count / 5),
                  let first = candidates.first, let last = candidates.last,
                  first.start >= previous, first.start <= upperBound else {
                // Keep the unmatched text in reading order without displaying a guessed time.
                return .init(seconds: previous, endSeconds: previous, text: row.text, hasTimecode: false)
            }
            previous = first.start
            return .init(
                seconds: first.start, endSeconds: max(first.start, last.end),
                text: row.text, isLocallyAligned: true
            )
        }
    }

    private static func characters(_ text: String) -> [Character] {
        text.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
            .map { $0 }
    }

    private static func uniquePhrases(in text: [Character]) -> [String: Int] {
        guard text.count >= phraseLength else { return [:] }
        var result: [String: Int] = [:]
        for offset in 0...(text.count - phraseLength) {
            let phrase = String(text[offset..<(offset + phraseLength)])
            result[phrase] = result[phrase] == nil ? offset : -1
        }
        return result
    }

    private static func orderedMatches(
        in text: [Character], audio: [AudioCharacter], audioText: [Character]
    ) -> [Match] {
        let audioPhrases = uniquePhrases(in: audioText)
        let candidates = uniquePhrases(in: text).compactMap { phrase, offset -> Match? in
            guard offset >= 0, let start = audioPhrases[phrase], start >= 0,
                  audio[start + phraseLength - 1].start - audio[start].start <= 4 else { return nil }
            return .init(text: offset, audio: start)
        }.sorted { $0.text < $1.text }

        // The longest increasing chain avoids a match which jumps backwards to repeated speech.
        var tails: [Int] = []
        var predecessor = [Int?](repeating: nil, count: candidates.count)
        for (index, candidate) in candidates.enumerated() {
            var lower = 0
            var upper = tails.count
            while lower < upper {
                let middle = (lower + upper) / 2
                if candidates[tails[middle]].audio < candidate.audio { lower = middle + 1 }
                else { upper = middle }
            }
            if lower > 0 { predecessor[index] = tails[lower - 1] }
            if lower == tails.count { tails.append(index) }
            else { tails[lower] = index }
        }
        var chain: [Match] = []
        var cursor = tails.last
        while let index = cursor {
            chain.append(candidates[index])
            cursor = predecessor[index]
        }
        return chain.reversed()
    }

    private static func matchCharacters(_ text: [Character], to audio: [Character], anchors: [Match]) -> [Int?] {
        var result = [Int?](repeating: nil, count: text.count)
        var textCursor = 0
        var audioCursor = 0
        for anchor in anchors {
            let overlap = max(0, textCursor - anchor.text, audioCursor - anchor.audio)
            guard overlap < phraseLength else { continue }
            let textStart = anchor.text + overlap
            let audioStart = anchor.audio + overlap
            matchGap(text[textCursor..<textStart], to: audio[audioCursor..<audioStart], into: &result)
            for i in overlap..<phraseLength { result[anchor.text + i] = anchor.audio + i }
            textCursor = anchor.text + phraseLength
            audioCursor = anchor.audio + phraseLength
        }
        matchGap(text[textCursor...], to: audio[audioCursor...], into: &result)
        return result
    }

    private static func matchGap(_ text: ArraySlice<Character>, to audio: ArraySlice<Character>, into matches: inout [Int?]) {
        // Match short runs between anchors. Whole unrecognized stretches stay untimed.
        guard !text.isEmpty, !audio.isEmpty, text.count <= 100, audio.count <= 100 else { return }
        let difference = text.difference(from: audio)
        let insertions = Set(difference.insertions.map {
            if case let .insert(offset, _, _) = $0 { return offset }
            return -1
        })
        let removals = Set(difference.removals.map {
            if case let .remove(offset, _, _) = $0 { return offset }
            return -1
        })
        guard (text.count - insertions.count) * 2 >= max(text.count, audio.count) else { return }
        let textIndices = text.indices.filter { !insertions.contains($0 - text.startIndex) }
        let audioIndices = audio.indices.filter { !removals.contains($0 - audio.startIndex) }
        for (i, j) in zip(textIndices, audioIndices) { matches[i] = j }
    }
}
