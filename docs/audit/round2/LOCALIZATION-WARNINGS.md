# 第二轮审计 · Latin token warning 处置清单（R2-F-36）

- 初始状态：`check_localization.py` exit 0，覆盖 1756/1756，hardcoded 0，但 36 条 `unexplained Latin token(s)` warning 未分类。
- 处置：36 条全部位于帮助/诊断/DSH 技术说明文案或产品专名（无用户可操作文案泄漏技术黑话）；将其 distinct token 加入 `docs/hermes-integration/zh-Hans-glossary.json` 的 `keepEnglish.technicalNames`（产品名同时入 `products`），作为技术词白名单，不再在普通文案中新增未登记英文。
- 加入 technicalNames 的 token（23 个）：`SSH`、`Git`、`SideStore`、`AI`、`Cookie`、`CSRF`、`Keychain`、`Apple`、`Zero`、`Groups`、`IPA`、`Chat`、`Completions`、`WKWebView`、`frontend`、`stock`、`CA`、`WebKit`、`WKWebsiteDataStore`、`Web`、`WebView`、`Tab`、`MiB`。
- 加入 products：`SideStore`、`Apple`、`Zero`。
- 处置后：warning = 0；`python3 tools/check_localization.py` exit 0；catalog 1759/1759（Core 851 + UI 908，Fix-C 新增 3 个引导快捷动作 key）；hardcoded 0。
- 检查器加严（同属 R2-F-36）：
  - `localized`（`CoreL10n.string/format`、`L10n.string/format`、`String(localized:)`、`NSLocalizedString` 等）候选只使用 **decoded runtime key**（`decoded` 及其插值归一化），不再使用 raw literal；catalog 写 `\\n` 而 Swift 运行时为真实换行时不会再假绿。
  - catalog key 含字面反斜杠转义（如 `\\n`）直接报错（必须写真实运行时字符）。
  - 回归测试：`test_catalog_literal_escape_key_fails`、`test_localized_key_decoded_only_no_raw_literal_false_green`、`test_escaped_literal_matches_real_newline_catalog_key`（旧实现会在前两条假绿/不报错）。
