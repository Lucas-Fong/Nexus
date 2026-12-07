import SwiftUI
import NotchUsageCore

struct CodexReplyView: View {
    let reply: String
    let fontSize: WorkspaceFontSize

    private enum Block {
        case text(String)
        case code(String)
        case table([[String]])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let line):
                    formattedLine(line)
                case .code(let code):
                    ScrollView(.horizontal, showsIndicators: true) {
                        Text(code)
                            .font(.system(size: fontSize.points(11), design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(6)
                    }
                    .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                case .table(let rows):
                    table(rows)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func table(_ rows: [[String]]) -> some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(rows[row].indices, id: \.self) { column in
                            inline(rows[row][column])
                                .fontWeight(row == 0 ? .semibold : .regular)
                                .textSelection(.enabled)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 5)
                                .frame(minWidth: 32, maxWidth: 180, alignment: .leading)
                        }
                    }
                    .background(.primary.opacity(row == 0 ? 0.12 : row.isMultiple(of: 2) ? 0.06 : 0.03))
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .clipShape(RoundedRectangle(cornerRadius: 5))
        }
    }

    private func inline(_ line: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var formatted = (try? AttributedString(markdown: line, options: options)) ?? AttributedString(line)
        for run in formatted.runs {
            if let link = run.link, !["http", "https"].contains(link.scheme?.lowercased() ?? "") {
                formatted[run.range].link = nil
            }
        }
        return Text(formatted)
    }

    @ViewBuilder
    private func formattedLine(_ line: String) -> some View {
        if let heading = line.range(of: #"^#{1,6}[ \t]+"#, options: .regularExpression) {
            inline(String(line[heading.upperBound...]))
                .font(.system(size: fontSize.points(13), weight: .semibold))
                .textSelection(.enabled)
        } else if let marker = line.range(of: #"^\s*(?:[-*+]|\d+[.)]|>)[ \t]+"#, options: .regularExpression) {
            let prefix = line[marker].trimmingCharacters(in: .whitespaces)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(["-", "*", "+"].contains(prefix) ? "•" : prefix == ">" ? "▎" : prefix)
                    .foregroundStyle(.secondary)
                inline(String(line[marker.upperBound...]))
                    .textSelection(.enabled)
            }
        } else if line.isEmpty {
            Spacer(minLength: 2).frame(height: 2)
        } else {
            inline(line).textSelection(.enabled)
        }
    }

    private var blocks: [Block] {
        var blocks: [Block] = []
        var fence: String?
        var code: [String] = []
        var tableRows: [[String]] = []
        var tableDividerIndex: Int?
        let lines = reply.components(separatedBy: .newlines)
        func appendCode() {
            guard !code.isEmpty else { return }
            blocks.append(.code(code.joined(separator: "\n")))
            code.removeAll()
        }

        func appendTable() {
            guard !tableRows.isEmpty else { return }
            blocks.append(.table(tableRows))
            tableRows.removeAll()
        }

        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let activeFence = fence {
                if trimmed.hasPrefix(activeFence), trimmed.allSatisfy({ $0 == activeFence.first }) {
                    appendCode()
                    fence = nil
                } else {
                    code.append(line)
                }
                continue
            }
            if index == tableDividerIndex { continue }
            let cells = tableCells(trimmed)
            if !tableRows.isEmpty, cells.count > 1 {
                tableRows.append(cells)
                continue
            }
            appendTable()
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix(while: { $0 == trimmed.first }))
                continue
            }
            if cells.count > 1, index + 1 < lines.count,
               isTableDivider(lines[index + 1], columns: cells.count) {
                tableRows = [cells]
                tableDividerIndex = index + 1
            } else {
                blocks.append(.text(line))
            }
        }
        appendCode()
        appendTable()
        return blocks
    }

    private func tableCells(_ line: String) -> [String] {
        guard line.contains("|") else { return [] }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        var content = trimmed[...]
        if content.first == "|" { content = content.dropFirst() }
        if content.last == "|", !content.hasSuffix(#"\|"#) { content = content.dropLast() }
        let escaped = content.replacingOccurrences(of: #"\|"#, with: "\u{001F}")
        return escaped.components(separatedBy: "|").map {
            $0.replacingOccurrences(of: "\u{001F}", with: "|").trimmingCharacters(in: .whitespaces)
        }
    }

    private func isTableDivider(_ line: String, columns: Int) -> Bool {
        let cells = tableCells(line)
        return cells.count == columns && cells.allSatisfy {
            $0.range(of: #"^:?-{3,}:?$"#, options: .regularExpression) != nil
        }
    }
}
