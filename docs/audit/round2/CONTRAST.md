# 第二轮审计 · 对比度计算表（R2-F-14 / R2-F-15）

- 日期：2026-12-25
- 分支：`fix/round2-c-visual`（基于 `6814539`）
- 计算方式：WCAG 2.x relative luminance，sRGB 通道线性化后 `(L1+0.05)/(L2+0.05)`；tint 为 `stateColor` 以 0.14 不透明度在对应底色上 alpha 混合后的颜色（浅色/深色分别计算）。
- Token 唯一来源：`ios/Modules/NexusHermesKit/Sources/NexusDesignTokens/NexusDesignTokens.swift`（`NexusTokens`）。`DesignSystem.swift` 的 `Color.nexus*` 与 `HermesTheme.swift` 的 `HermesPalette.*` 仅作别名，不再重复定义色值。
- 本轮调整：`textSecondary`/`textTertiary` 浅色 `#6C6C70 → #5E5E62`、深色 `#98989F → #A0A0A7`，使正文在 `nexusGroupedFill` 与 0.14 状态 tint 上均 ≥4.5:1（旧值在 groupedFill 上 4.16:1、warning tint 上 3.88:1）。

## 1. 正文文本（目标 ≥ 4.5:1）

| Token | 底色 | 浅色 | 深色 | 判定 |
|---|---|---:|---:|---|
| textPrimary | background | 18.82 | 21.00 | 通过 |
| textPrimary | surface | 21.00 | 17.01 | 通过 |
| textPrimary | groupedFill | 16.73 | 13.94 | 通过 |
| textSecondary | background | 5.78 | 8.08 | 通过 |
| textSecondary | surface | 6.45 | 6.55 | 通过 |
| textSecondary | groupedFill | 5.14 | 5.36 | 通过 |
| textTertiary | background | 5.78 | 8.08 | 通过 |
| textTertiary | surface | 6.45 | 6.55 | 通过 |
| textTertiary | groupedFill | 5.14 | 5.36 | 通过 |
| textPrimary | 0.14 accent tint on background | 15.81 | 18.86 | 通过 |
| textPrimary | 0.14 info tint on background | 15.18 | 18.56 | 通过 |
| textPrimary | 0.14 warning tint on background | 15.57 | 16.65 | 通过 |
| textPrimary | 0.14 danger tint on background | 15.19 | 18.72 | 通过 |
| textPrimary | 0.14 success tint on background | 15.86 | 17.65 | 通过 |
| textSecondary | 0.14 accent tint on background | 4.86 | 7.26 | 通过 |
| textSecondary | 0.14 info tint on background | 4.66 | 7.14 | 通过 |
| textSecondary | 0.14 warning tint on background | 4.79 | 6.41 | 通过 |
| textSecondary | 0.14 danger tint on background | 4.67 | 7.20 | 通过 |
| textSecondary | 0.14 success tint on background | 4.88 | 6.79 | 通过 |
| textPrimary / Secondary | 0.14 状态 tint on surface（最低值） | 16.77 / 5.16 | 12.10 / 4.66 | 通过 |

结论：正文 copy 使用 `textPrimary`/`textSecondary`/`textTertiary`，在 background / surface / groupedFill / 5 种状态 tint 上全部 ≥4.5:1。

## 2. 非文本（图标 / 状态点 / 1pt 实色描边，目标 ≥ 3:1）

| Token | background（浅/深） | surface（浅/深） | groupedFill（浅/深） | 判定 |
|---|---:|---:|---:|---|
| accent | 3.60 / 5.76 | 4.02 / 4.66 | 3.20 / 3.82 | 通过 |
| success | 3.94 / 10.39 | 4.40 / 8.42 | 3.50 / 6.89 | 通过 |
| warning | 4.65 / 14.88 | 5.19 / 12.05 | 4.13 / 9.87 | 通过 |
| danger | 4.96 / 6.16 | 5.54 / 4.99 | 4.41 / 4.09 | 通过 |
| info | 6.68 / 6.10 | 7.46 / 4.94 | 5.94 / 4.05 | 通过 |
| separator（结构 hairline） | 1.36 / 1.79 | 1.52 / 1.45 | — | 仅分组装饰线，不单独承载交互语义 |

- 状态 tint 容器统一 0.14 底色 + 1pt **不透明语义色描边**（warning/info/danger/accent/success 实色），不再使用 0.06–0.10 底色或 0.30–0.35 描边；描边对比度取上表语义色 ≥3.2:1。
- 卡片/图例/列表结构描边统一 `Color.nexusSeparator` / `HermesPalette.separator`（不透明，不再 0.5/0.6/0.7），作为分组装饰；可交互控件本身另有 ≥3:1 的图标/文字/状态色或 ≥44pt 点击区。
- 取消材质：Codex 图例 `nexusSurface` 实色；DSH loading/error scrim `Color.nexusBackground` 全实色；HermesMarkdownText 代码表头/表格头 `groupedFill` 实色；Attachment 缩略图/胶囊 `groupedFill` 实色；消息 reasoning/工具行 `groupedFill` 实色。

## 3. 状态 tint 白名单与 grep 证据

白名单（`NexusTokens.stateTint*` / `HermesPalette.stateTint*` / `NexusStateTint.*`，唯一 0.14）：
`stateTintAccent` / `stateTintInfo` / `stateTintWarning` / `stateTintDanger` / `stateTintSuccess` / `stateTintText`。

- 非材质底/图例/卡片已无 `<0.14` 的 `.opacity()` 底色残留；`grep -rnE 'opacity\(0\.[0-9]+\)' ios --include='*.swift'` 仅剩 shadow（`black.opacity(0.12)`）与已存在 F-13 composer 材质层（`background.opacity(0.30)` / 0.5pt 顶线，由 Fix-A 负责），以及 DSH 隐私遮罩 `transition(.opacity)`（非颜色）。
- 真机浅/深色截图验收见 `SCREENSHOT-MATRIX.md`；`deviceVerified=false`，本表为静态计算 + token 证据。
