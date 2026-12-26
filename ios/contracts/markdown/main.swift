import Foundation
func expect(_ value: @autoclosure () -> Bool, _ name: String) {
    if !value() { fatalError("Markdown contract: \(name)") }
}
expect(NexusMarkdownStructure.listItem("  - child")?.indent == 2, "indented bullet")
expect(NexusMarkdownStructure.listItem("\t1. item")?.indent == 4, "tab indentation")
expect(NexusMarkdownStructure.listItem("2) item")?.marker == "2)", "ordered marker")
expect(NexusMarkdownStructure.listItem("- [x] done")?.checked == true, "checked")
expect(NexusMarkdownStructure.listItem("- [ ] pending")?.text == "pending", "unchecked")
expect(NexusMarkdownStructure.listItem("not list") == nil, "ordinary text")
expect(NexusMarkdownStructure.cells("| a | b |") == ["a", "b"], "outer separators")
expect(NexusMarkdownStructure.cells("| a\\|b | c |") == ["a\\|b", "c"], "escaped bar")
expect(NexusMarkdownStructure.cells("| \u{0060}a|b\u{0060} | c |") == ["\u{0060}a|b\u{0060}", "c"], "code span")
expect(NexusMarkdownStructure.alignments([":---", ":---:", "---:"]) == [.leading, .center, .trailing], "column alignment")
expect(NexusMarkdownStructure.alignments(["--"]) == nil, "invalid delimiters")
print("11 Markdown contracts passed")
