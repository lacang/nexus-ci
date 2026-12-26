import Foundation

enum NexusMarkdownStructure {
    struct ListItem: Equatable {
        let indent: Int
        let marker: String
        var text: String
        let checked: Bool?
    }
    // Consume indentation without treating tabs as a single visual column.
    static func indentation(_ line: String) -> Int {
        line.prefix(while: { $0 == " " || $0 == "\t" }).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }
    static func listItem(_ line: String) -> ListItem? {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        guard let split = trimmed.firstIndex(where: { $0 == " " || $0 == "\t" }) else { return nil }
        let marker = String(trimmed[..<split])
        let bullet = ["-", "+", "*"].contains(marker)
        let ordered = marker.count <= 10 && (marker.last == "." || marker.last == ")") && marker.dropLast().allSatisfy(\.isNumber) && marker.count > 1
        guard bullet || ordered else { return nil }
        var content = String(trimmed[split...].drop(while: { $0 == " " || $0 == "\t" }))
        var checked: Bool?
        if bullet, content.hasPrefix("[ ] ") { checked = false; content = String(content.dropFirst(4)) }
        else if bullet, content.lowercased().hasPrefix("[x] ") { checked = true; content = String(content.dropFirst(4)) }
        return ListItem(indent: indentation(line), marker: ordered ? marker : "•", text: content, checked: checked)
    }

    // Treat escaped bars and code-span bars as literal content rather than a
    // phantom column. Preserve markdown syntax for attributed text.
    static func cells(_ line: String) -> [String]? {
        let chars = Array(line)
        var values: [String] = [], current = "", i = 0
        var codeTicks = 0, pipes = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\\", i + 1 < chars.count {
                current.append(c); current.append(chars[i + 1]); i += 2; continue
            }
            if c == "\u{0060}" {
                var end = i
                while end < chars.count && chars[end] == "\u{0060}" { end += 1 }
                let count = end - i
                if codeTicks == 0 { codeTicks = count }
                else if codeTicks == count { codeTicks = 0 }
                current += String(chars[i..<end]); i = end; continue
            }
            if c == "|", codeTicks == 0 {
                pipes += 1
                values.append(current.trimmingCharacters(in: .whitespaces)); current = ""
            } else { current.append(c) }
            i += 1
        }
        guard pipes > 0 else { return nil }
        values.append(current.trimmingCharacters(in: .whitespaces))
        if values.first == "" { values.removeFirst() }
        if values.last == "" { values.removeLast() }
        return values.count > 1 ? values : nil
    }
    enum ColumnAlignment: Equatable { case leading, center, trailing }
    static func alignments(_ delimiters: [String]) -> [ColumnAlignment]? {
        var alignments: [ColumnAlignment] = []
        for token in delimiters {
            guard token.range(of: #"^:?-{3,}:?$"#, options: .regularExpression) != nil else { return nil }
            if token.hasPrefix(":"), token.hasSuffix(":") { alignments.append(.center) }
            else if token.hasSuffix(":") { alignments.append(.trailing) }
            else { alignments.append(.leading) }
        }
        return alignments.isEmpty ? nil : alignments
    }
}
