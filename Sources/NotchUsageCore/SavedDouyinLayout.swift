import Foundation

/// Describes a saved video without replacing its existing text or page properties.
struct SavedDouyinLayout {
    struct Block {
        let id: String
        let value: NotionPageBlock?
        let fileURL: URL?
        let hasChildren: Bool

        var caption: String? {
            guard !hasChildren, case let .notionHostedImage(_, caption) = value,
                  let fileURL, NotionHostedVideoFile.isValid(fileURL) else { return nil }
            return caption
        }

        var paragraph: String? {
            switch value {
            case let .paragraph(text): text
            case let .richText(.paragraph, runs): runs.map(\.text).joined()
            default: nil
            }
        }
    }

    struct Move {
        let frame: Block
        let anchor: String
        let seconds: Int
        let caption: String
    }

    private let existingBody: [Block]
    private let legacyBlocks: [Block]
    let footer: Block?
    let moves: [Move]

    init(blocks: [Block], sourceURL: URL) throws {
        guard blocks.count >= 4, Set(blocks.map(\.id)).count == blocks.count,
              blocks[0].value == .link(text: "观看抖音原视频", externalURL: sourceURL),
              let metadata = blocks[1].paragraph, metadata.hasPrefix("视频时长 "),
              DouyinSpeechMode.allCases.contains(where: { metadata.hasSuffix(" · \($0.noteLabel)") }),
              blocks[2].value == .heading(level: 2, text: "完整转录") else {
            throw NotionPageWriterError.verificationFailed
        }
        let footers = blocks.indices.filter { blocks[$0].value == .heading(level: 2, text: "关键画面") }
        guard footers.count <= 1 else { throw NotionPageWriterError.verificationFailed }
        guard let footerIndex = footers.first else {
            guard blocks.dropFirst(3).contains(where: { $0.caption != nil }) else {
                throw NotionPageWriterError.verificationFailed
            }
            existingBody = blocks
            legacyBlocks = []
            footer = nil
            moves = []
            return
        }
        guard footerIndex > 2, !blocks[footerIndex].hasChildren else {
            throw NotionPageWriterError.verificationFailed
        }

        let before = Array(blocks[..<footerIndex])
        let tail = Array(blocks[(footerIndex + 1)...])
        let anchors = Self.transcriptAnchors(in: before)
        guard !anchors.isEmpty, !tail.isEmpty || before.contains(where: { $0.caption != nil }) else {
            throw NotionPageWriterError.verificationFailed
        }
        var seen = Set<String>()
        let scheduled = try tail.map { frame -> Move in
            let label = "视频画面 · "
            guard let caption = frame.caption, caption.hasPrefix(label),
                  let seconds = Self.seconds(String(caption.dropFirst(label.count))),
                  seen.insert(caption).inserted else { throw NotionPageWriterError.verificationFailed }
            let anchor = anchors.last { $0.seconds <= seconds }?.id ?? before[2].id
            return .init(frame: frame, anchor: anchor, seconds: seconds, caption: caption)
        }

        existingBody = before
        legacyBlocks = Array(blocks[footerIndex...])
        footer = blocks[footerIndex]
        moves = scheduled
        for move in scheduled {
            let existing = before.filter { $0.caption == move.caption }
            guard existing.isEmpty || (existing.count == 1 && containsInlineCopy(of: move, in: blocks)) else {
                throw NotionPageWriterError.verificationFailed
            }
        }
    }

    func containsInlineCopy(of move: Move, in blocks: [Block]) -> Bool {
        copies(of: move, in: blocks).count == 1
    }

    func insertionAnchor(for move: Move, in blocks: [Block]) -> String? {
        guard let index = blocks.firstIndex(where: { $0.id == move.anchor }) else { return nil }
        var anchor = move.anchor
        for block in blocks.dropFirst(index + 1) {
            guard let caption = block.caption, caption.hasPrefix("视频画面 · "),
                  let time = Self.seconds(String(caption.dropFirst("视频画面 · ".count))),
                  time <= move.seconds else { break }
            anchor = block.id
        }
        return anchor
    }

    func matchesAfterInsertion(_ blocks: [Block]) -> Bool {
        guard footer != nil,
              Self.sameBlocks(Array(blocks.suffix(legacyBlocks.count)), legacyBlocks) else { return false }
        return matchingBody(Array(blocks.dropLast(legacyBlocks.count)))
    }

    func matchesAfterRemoval(_ blocks: [Block]) -> Bool {
        matchingBody(blocks)
    }

    private func matchingBody(_ blocks: [Block]) -> Bool {
        var newCopies = Set<String>()
        let existingIDs = Set(existingBody.map(\.id))
        for move in moves {
            let matches = copies(of: move, in: blocks)
            guard matches.count == 1, let match = matches.first else { return false }
            if !existingIDs.contains(match.id) { newCopies.insert(match.id) }
        }
        return Self.sameBlocks(blocks.filter { !newCopies.contains($0.id) }, existingBody)
    }

    private func copies(of move: Move, in blocks: [Block]) -> [Block] {
        guard let index = blocks.firstIndex(where: { $0.id == move.anchor }) else { return [] }
        return blocks.dropFirst(index + 1).prefix { $0.caption != nil }.filter { $0.caption == move.caption }
    }

    private static func sameBlocks(_ left: [Block], _ right: [Block]) -> Bool {
        left.count == right.count && zip(left, right).allSatisfy { a, b in
            a.id == b.id && a.value == b.value && a.hasChildren == b.hasChildren
        }
    }

    private static func transcriptAnchors(in blocks: [Block]) -> [(seconds: Int, id: String)] {
        var anchors: [(seconds: Int, id: String)] = []
        for block in blocks.dropFirst(3) {
            guard let paragraph = block.paragraph else { continue }
            if paragraph.hasPrefix("["), let end = paragraph.firstIndex(of: "]"),
               let time = seconds(String(paragraph[paragraph.index(after: paragraph.startIndex)..<end])) {
                anchors.append((time, block.id))
            } else if let previous = anchors.popLast() {
                // An unusually long paragraph may have a continuation block without a time label.
                anchors.append((previous.seconds, block.id))
            }
        }
        return anchors
    }

    private static func seconds(_ label: String) -> Int? {
        let parts = label.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.count <= 4 && $0.allSatisfy(\.isASCII) }),
              let second = Int(parts.last ?? ""), second >= 0, second < 60,
              let minute = Int(parts[parts.count - 2]), minute >= 0, minute < 60 else { return nil }
        if parts.count == 2 { return minute * 60 + second }
        guard let hour = Int(parts[0]), hour >= 0 else { return nil }
        return hour * 3600 + minute * 60 + second
    }
}
