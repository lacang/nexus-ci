# Third-Party Notices / 第三方组件与许可证声明

- 适用范围：本仓库（Nexus，含 `ios/Modules/NexusHermesKit/`、`ios/NexusCore/`、`ios/App/`、`research/hermes-ios/` 及工具脚本）。
- 快照时间：2026-12-25（Asia/Shanghai）。
- 上游来源与固定 commit 证据：`research/hermes-ios/upstream/COMMITS.md`（以及同目录 `M1-官方源码许可证与协议审计.md`、`licenses/` 原文快照）。
- 声明原则：只陈述实际参考和使用情况；**不声称已复制任何上游源码**。若后续确实引入上游代码/衍生文件，必须在文件头保留原版权与许可声明，并同步更新本文件。

## 1. 上游组件与许可证

| 上游组件 | 固定版本/commit | 许可证 | 本仓库实际使用方式 |
|---|---|---|---|
| `NousResearch/hermes-agent` | main `50deabc2083cf16e103438ed4bfc3db58cfff0fc`（2026-12-24）；Release `v1.1.0` = `064c0c9df2d1df27a813b5978bcd11fd757dcb2d`（2026-12-23） | **MIT**（Copyright (c) 2025 Nous Research）+ 分叉/第三方凭据附加声明（见 §2） | 仅作为协议、端点、行为与许可证审计的公开参考；`research/hermes-ios/` 保存审计笔记、协议记录与许可证快照。未将 Hermes Python 源码复制进本仓库，也未打包进 App。 |
| `NousResearch/hermes-official-plugins`（含 `hermes-mobile-app-connector` 2.0.4） | main `4ee5f2e99f354acd93753763439c268fa40af808`（2026-12-24）；插件目录 pin `104633dfa7e0f3a8e9fe20462ddc7dd3f16c0060` | **MIT**（Copyright (c) 2026 Nous Research；connector `pyproject.toml` 声明 MIT） | 仅参考移动 connector 的公开 REST 契约/推送与设备队列行为，供 NexusHermesKit 独立 Swift 实现与服务文档使用；未复制/打包其 Python 源码或资源。 |
| `NousResearch/hermes-labs-plugins` | `39fa2bdb4bbd77d7ed6d2feac9532fbe5ee95761` | MIT | 调研参考，未复制代码。 |
| `NousResearch/hermes-example-plugins` | `fb6726740efccccd56ddb117c25f1d1f3d4edd65` | MIT | 调研参考，未复制代码。 |
| `NousResearch/hermes-agent-self-evolution` | `aa79534d6dbd5da538096be53edbf29ce5bdfd25` | MIT | 调研参考，未复制代码。 |
| `NousResearch/Hermes-Bot-Mode` | `80fee22582b871b9765a65e2992b8b5a8211c9f8` | MIT | 调研参考，未复制代码。 |
| `NousResearch/hermes-e2e-evidence` | `65d9ce29294458f59265288ad5e4faf84a9c46d6` | **无 LICENSE 文件** | 未复用、未复制任何内容（仅记录其“无许可证”结论）。 |
| 官方 Hermes iOS/Android App（App Store id `6807440627`） | 版本 1.0（2026-12-16） | **闭源/专有**；无公开源码；受 App Store/Apple 标准 EULA 约束 | **未使用其源码、二进制、图标、截图、界面资产或品牌素材**；仅在 `research/hermes-ios/` 中引用公开文档/元数据做互操作与体验研究，不随 App 分发。 |

### 明确未混入的 Apache-2.0 部分

审计发现 `hermes-agent/plugins/security-guidance/`（Apache-2.0 + NOTICE）与 `hermes-official-plugins/hermes-security/`（Apache-2.0）为 Apache 许可，但本仓库**未复制、未修改、未链接**这两部分代码或 NOTICE 内容；因此本仓库不包含 Apache-2.0 衍生代码。若未来复用，需单独保留 Apache LICENSE、NOTICE 与修改说明，不能与本文件的 MIT 声明混为一谈。

### 其他依赖

- `NexusHermesKit`、`NexusCore` 为 Foundation-only Swift 实现，当前 `Package.swift` 无第三方 Swift 包依赖、无 vendored 二进制。
- 根目录 `prototype/` 的 Python 服务依赖 FastAPI/uvicorn/httpx 等运行环境包，由部署环境安装，不在本仓库内 vendored；其许可随各自发行包适用。本仓库自有 Python 工具（`tools/`、`scripts/`、`research/**/tracking/`）仅使用 Python 标准库。

## 2. `hermes-agent` MIT 许可证全文与附加声明

以下为 `NousResearch/hermes-agent` 固定快照 `LICENSE:1-32` 的原文（保留声明，未改写）：

```text
MIT License

Copyright (c) 2025 Nous Research

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

---

Third-Party Credentials and Fork Notice

Open-source forks and redistributions of Hermes Agent need their own Google
Cloud OAuth client and must not reuse Nous Research's Google Cloud OAuth Client
ID. A fork's or redistribution's own OAuth client will not get Connect with
Gemini access unless it is approved by Google. The MIT License above applies to
the software source code and does not grant permission to reuse Nous Research's
registered client credentials.
```

> **对本仓库的约束**：Nexus 不使用、不复用 Nous Research 的 Google Cloud OAuth Client ID 或其他注册客户端凭据；本仓库的 OAuth 流程按 Hermes 公开协议独立实现（PKCE/RFC 8252），使用自建/用户自己的客户端注册。MIT 仅覆盖其源码，不授予复用其注册凭据的权利。

## 3. `hermes-official-plugins`（含 mobile connector）MIT 许可证全文

以下为 `NousResearch/hermes-official-plugins` 固定快照 `LICENSE:1-21` 的原文：

```text
MIT License

Copyright (c) 2026 Nous Research

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## 4. 本仓库 NexusHermesKit 的实现性质

- **独立 Swift 实现**：`ios/Modules/NexusHermesKit/` 依 Foundation-only 设计，按 Hermes 公开协议契约（WebSocket JSON-RPC `/api/ws`、REST 端点、事件/审批/追问 schema、鉴权流程）独立实现；不包含从 `hermes-agent`（Python）或 `hermes-official-plugins` 复制的源文件、测试或生成代码。
- 上游仅提供**协议事实/接口契约/文档**（方法名、字段名、端点路径、行为说明）；这些公开接口事实用于互操作，不构成本仓库对上游源码的再分发。研究目录中的引用是带出处的审计摘录，不随 App 编译/分发。
- 经静态检查，`ios/` 下无上游版权头、无上游源码文件直接拷贝；若后续需要引入任何衍生代码，必须：
  1. 在文件头保留原版权与许可声明；
  2. 在 `THIRD_PARTY_NOTICES.md` 增加对应条目与许可证全文/NOTICE；
  3. 不混入 Apache-2.0 部分而不保留 NOTICE；
  4. 不使用 Nous 的注册 OAuth 客户端凭据。
- `research/hermes-ios/protocol-recordings/` 为隔离测试实例/协议夹具的合成记录，仅供兼容测试；非官方 App 抓包、非真实用户数据、无真实凭据。

## 5. 固定 commit 记录

完整记录见 `research/hermes-ios/upstream/COMMITS.md`；关键值（2026-12-25 快照）：

| 资产 | 固定 SHA / 版本 |
|---|---|
| `hermes-agent` main | `50deabc2083cf16e103438ed4bfc3db58cfff0fc` |
| `hermes-agent` `v1.1.0` | `064c0c9df2d1df27a813b5978bcd11fd757dcb2d` |
| `hermes-official-plugins` main | `4ee5f2e99f354acd93753763439c268fa40af808` |
| `hermes-mobile-app-connector` | 2.0.4（目录 `hermes-mobile-app-connector`） |
| mobile connector 目录 pin | `104633dfa7e0f3a8e9fe20462ddc7dd3f16c0060` |
| `hermes-labs-plugins` | `39fa2bdb4bbd77d7ed6d2feac9532fbe5ee95761` |
| `hermes-example-plugins` | `fb6726740efccccd56ddb117c25f1d1f3d4edd65` |
| `hermes-agent-self-evolution` | `aa79534d6dbd5da538096be53edbf29ce5bdfd25` |
| `Hermes-Bot-Mode` | `80fee22582b871b9765a65e2992b8b5a8211c9f8` |
| `hermes-e2e-evidence` | `65d9ce29294458f59265288ad5e4faf84a9c46d6`（无许可证，未使用） |

## 6. 商标与关系声明

- Hermes、Hermes Agent、Hermes Mobile、Hermes Desktop、Hermes Cloud、Nous、Nous Research、Nous Portal 等名称/标识归其各自权利人所有，本仓库仅用于说明互操作目标，不表示 Nous Research 对 Nexus 的认可、赞助或隶属关系。
- 本仓库不包含官方 Hermes Mobile App 的任何资产（图标、截图、文案、二进制）；`research/hermes-ios/` 中引用的公开元数据仅作研究记录，不随产品分发。
- 本文件不改变本仓库自有代码的授权；自有代码的许可由项目所有者另行决定。
