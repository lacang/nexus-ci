import SwiftUI

/// Search only the readable messages actually loaded in this native conversation.
/// Search text and snippets live in this sheet only. Nothing is submitted to a provider.
struct NexusMessageFinder: View {
    let messages: [ChatMessage]
    let permitted: Bool
    let locate: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if !permitted {
                    Text("会话已切换或锁定。").foregroundStyle(.secondary)
                } else {
                    let needle = query.trimmingCharacters(in:.whitespacesAndNewlines)
                    if needle.isEmpty {
                        Text("输入要查找的内容。只搜索本次会话已读取的文字。").foregroundStyle(.secondary)
                    } else {
                        let matches = messages.filter { $0.text.localizedCaseInsensitiveContains(needle) }
                        if matches.isEmpty {
                            Text("已读取的消息中没有匹配项。").foregroundStyle(.secondary)
                        }
                        ForEach(matches) { message in
                            Button {
                                guard permitted else { return }
                                locate(message.id)
                            } label: {
                                VStack(alignment:.leading, spacing:4) {
                                    Text(message.role == "user" ? "我" : "回复").font(.caption).foregroundStyle(.secondary)
                                    Text(verbatim:Self.excerpt(message.text, around:needle))
                                        .lineLimit(3).frame(maxWidth:.infinity, alignment:.leading)
                                }.frame(minHeight:44).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityHint("定位到这条消息")
                        }
                    }
                }
            }
            .nexusNavigationSurface()
            .searchable(text:$query, prompt:"查找当前会话正文")
            .navigationTitle("在会话中查找")
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭") { dismiss() } } }
            .onChange(of:permitted) { ok in if !ok { query = ""; dismiss() } }
        }
    }

    static func excerpt(_ text:String, around term:String) -> String {
        guard let hit = text.range(of:term, options:[.caseInsensitive,.diacriticInsensitive], locale:.current) else {
            return String(text.prefix(140))
        }
        let start = text.index(hit.lowerBound, offsetBy:-32, limitedBy:text.startIndex) ?? text.startIndex
        let end = text.index(start, offsetBy:140, limitedBy:text.endIndex) ?? text.endIndex
        return (start == text.startIndex ? "" : "…") + String(text[start..<end]) + (end == text.endIndex ? "" : "…")
    }
}
