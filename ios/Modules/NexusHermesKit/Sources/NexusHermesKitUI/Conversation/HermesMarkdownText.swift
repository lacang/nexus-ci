#if canImport(SwiftUI)
import SwiftUI
import Foundation

/// 轻量 Markdown：段落/粗体/行内代码/链接、围栏代码块、管道表格。
/// 不依赖第三方库；与 `NexusCore.MarkdownText` 的视觉 token 对齐。
public struct HermesMarkdownText: View {
    public let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: HermesSpace.sm) {
            ForEach(Array(Self.parseCached(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let string):
                    prose(string)
                case .code(let language, let code):
                    HermesCodeBlock(language: language, code: code)
                case .table(let header, let rows):
                    HermesTableView(header: header, rows: rows)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func prose(_ string: String) -> some View {
        if let attributed = try? AttributedString(markdown: string) {
            Text(attributed)
                .font(HermesFont.body)
                .foregroundStyle(HermesPalette.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(string)
                .font(HermesFont.body)
                .foregroundStyle(HermesPalette.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Parser

    private enum Block {
        case prose(String)
        case code(String, String)
        case table([String], [[String]])
    }

    private static let cacheLock = NSLock()
    private static var parseCache: [String: [Block]] = [:]

    /// Block-level cache keyed by the full text; streaming updates reuse unchanged
    /// blocks and avoid re-parsing the whole message on every token.
    private static func parseCached(_ input: String) -> [Block] {
        cacheLock.lock()
        if let cached = parseCache[input] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()
        let blocks = parse(input)
        cacheLock.lock()
        if parseCache.count >= 64 { parseCache.removeAll(keepingCapacity: true) }
        parseCache[input] = blocks
        cacheLock.unlock()
        return blocks
    }

    private static func parse(_ input: String) -> [Block] {
        let lines = input.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [Block] = []
        var index = 0
        var prose: [String] = []

        func flushProse() {
            let joined = prose.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { blocks.append(.prose(joined)) }
            prose.removeAll()
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushProse()
                let language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                index += 1
                var codeLines: [String] = []
                while index < lines.count {
                    let candidate = lines[index]
                    if candidate.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        index += 1
                        break
                    }
                    codeLines.append(candidate)
                    index += 1
                }
                blocks.append(.code(language, codeLines.joined(separator: "\n")))
                continue
            }

            if trimmed.contains("|"), index + 1 < lines.count {
                let header = cells(trimmed)
                let separator = cells(lines[index + 1].trimmingCharacters(in: .whitespaces))
                if isSeparator(separator) {
                    flushProse()
                    index += 2
                    var rows: [[String]] = []
                    while index < lines.count {
                        let rowLine = lines[index].trimmingCharacters(in: .whitespaces)
                        if rowLine.isEmpty || !rowLine.contains("|") { break }
                        rows.append(cells(rowLine))
                        index += 1
                    }
                    blocks.append(.table(header, rows))
                    continue
                }
            }

            if trimmed.isEmpty {
                flushProse()
                index += 1
                continue
            }

            prose.append(line)
            index += 1
        }
        flushProse()
        return blocks
    }

    private static func cells(_ line: String) -> [String] {
        var value = line.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("|") { value.removeFirst() }
        if value.hasSuffix("|") { value.removeLast() }
        return value.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isSeparator(_ cells: [String]) -> Bool {
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let stripped = cell.replacingOccurrences(of: ":", with: "")
                .trimmingCharacters(in: .whitespaces)
            return !stripped.isEmpty && stripped.allSatisfy { $0 == "-" }
        }
    }
}

private struct HermesCodeBlock: View {
    let language: String
    let code: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? L10n.string("common.code") : language)
                    .font(HermesFont.caption2)
                    .foregroundStyle(HermesPalette.textSecondary)
                Spacer()
                HermesCopyButton(code)
            }
            .padding(.horizontal, HermesSpace.md)
            .padding(.vertical, HermesSpace.xs)
            .background(HermesPalette.groupedFill.opacity(0.6))
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(HermesFont.monoSmall)
                    .foregroundStyle(HermesPalette.textPrimary)
                    .textSelection(.enabled)
                    .padding(HermesSpace.md)
            }
        }
        .background(HermesPalette.codeBackground)
        .clipShape(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
            .stroke(HermesPalette.separator.opacity(0.6), lineWidth: 1))
    }
}

private struct HermesTableView: View {
    let header: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                tableRow(header, isHeader: true)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    Divider().overlay(HermesPalette.separator.opacity(0.5))
                    tableRow(row, isHeader: false)
                }
            }
            .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
                .fill(HermesPalette.surface))
            .overlay(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
                .stroke(HermesPalette.separator.opacity(0.6), lineWidth: 1))
        }
    }

    private func tableRow(_ cells: [String], isHeader: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                Text(cell.isEmpty ? " " : cell)
                    .font(isHeader ? HermesFont.caption.weight(.semibold) : HermesFont.caption)
                    .foregroundStyle(isHeader ? HermesPalette.textSecondary : HermesPalette.textPrimary)
                    .multilineTextAlignment(.leading)
                    .frame(minWidth: 96, maxWidth: 180, alignment: .leading)
                    .padding(.horizontal, HermesSpace.sm)
                    .padding(.vertical, HermesSpace.xs)
            }
        }
        .background(isHeader ? HermesPalette.groupedFill.opacity(0.5) : Color.clear)
    }
}
#endif
