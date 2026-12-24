# 天枢 Nexus iOS 0.4.1 (6)

- 登录后直接进入 Dot 对话。左上角或左缘右滑打开侧栏。点顶部名称可在 Dot、普通模型与智能体之间切换。点右上角纸笔新建会话。Dot 输入框左边的加号可从相册选图，或从文件 App 选择附件。Dot 的简报和记忆移到更多菜单。
- 顶部 DSH 和侧栏 DSH 手机版均使用原版 DSH Mobile Access。原生 DSH Server 和 DSH Mac 工具页仍在引擎列表里。原始网页由 Mac 提供，需在线。网页配对和 Nexus 登录彼此独立。
- 如需配对，在 Mac 打开 DSH → Mobile Access 并开启配对窗口，在天枢的 DSH 页面点 Open pairing，或点右上角更多菜单里的重新配对。只在原网页中输入配对信息。退出 Nexus 登录会清理内嵌网页数据，关闭 DSH 窗口会保留页面实例。
- 测试时请检查配对、历史、实时事件、停止、文件上传与下载，切回 Dot 再打开 DSH 并核对原会话和草稿。分别验证 Mac 不在线、配对过期和前后台切换。模拟器预览只使用示例对话，不能证明生产账号已配对。
- 版本号与 build 见 project.yml。使用原有 bundle ID 与 SideStore 流程。分支构建产物独立于线上分发源。可在安装 Xcode 16.4、iOS 18 模拟器、XcodeGen 的 Mac 上从 ios 目录运行 bash preview-chat.sh 生成界面截图。

---

## 历史说明 · 天枢 Nexus iOS 原生客户端（v0.4.0）

SwiftUI 原生客户端，最低 iOS 16.0。版本 `0.4.0`（build `5`），Bundle ID `com.tianshu.nexus`，应用注册名保持 ASCII `Tianshu Nexus`，URL Scheme `nexus://`。

## 信息架构

- 5 个主 Tab：**Dot / 对话 / 任务 / 工程 / 设备**
- 全局右上角 **运维消息** 铃铛（未读徽标）→ 运维/消息中心；齿轮 → 设置
- 所有页面使用原生 `TabView` / `NavigationStack` / `List` / `Form` / `Toolbar` / `ContentUnavailableView`（iOS 17 起，低版本自动降级）

### Dot
Hermes 状态与当前 Dot 会话、真实 briefing / attention 项（可点进设备/工程/任务/消息/异常）、Hermes USER.md / MEMORY.md 只读记忆与搜索（仅登录后展示，不写日志）、Dot 对话（复用 `/api/agents/hermes/sessions/{sid}/message` SSE，可新建 `/api/dot/sessions`）。

### 对话
引擎选择分两组：
- **模型 API**：DeepSeek / 混元 / 豆包 / OpenAI / Grok / 自定义；会话列表（搜索/新建/重命名/删除）、会话内切换模型、流式 SSE、Markdown/代码块、图片（contract `images`）与文本文件转文本/引用、停止；供应商设置（Base URL、API Key 安全输入且永不回显已存 Key、模型列表、测试连接、同步模型、新增/删除自定义）。
- **智能体**：Hermes（会话搜索/新建/归档/重命名/排序、附件上传/预览/删除、会话覆盖层）、DSH Server（会话与可选工作目录新建、catalog + session-config 模型选择、流式/工具/停止、工作区/文件浏览、定时任务、用量、交付物、附件）、DSH Mac（状态/能力不可用原因、工作空间/文件浏览、任务创建与实时事件、取消、会话/定时/模型）、Codex（独立入口状态/会话/新建/流式/中断/记录，「在 ChatGPT 打开」按是否安装选择 `chatgpt://` 或 `https://chatgpt.com/codex`，明确标注模型 API / Agent / 官方应用）。

### 任务
`/api/tasks/v2` 运行中/定时/历史，搜索与智能体筛选；详情展示目标、负责智能体、执行设备、阶段、动作、已完成、成果、阻塞、耗时、消耗、后续计划、交付物、实时事件；SSE 触发刷新，可停止可用任务；无数据字段显示「未获取到」，不伪造百分比。

### 工程
`/api/projects/v2` 列表与详情以 目标/能力/资产/阶段/成果/问题/下一步 七个维度为主，Git/文档/会话作为二级追溯；证据路径可复制；搜索与状态筛选。

### 设备
按设备独立面板：云服务器（真实指标/容器/镜像/日志/服务/定时/智能体/API 健康/存储/备份，容器白名单动作需二次确认+口令解锁+审计）、Mac（系统/项目/DSH/Codex/进程/服务/文件浏览与上传下载/白名单动作）、Zero / MiTV / C152 / P4X（能力清单与不可用原因）。

### 运维 / 消息
太医 incidents + attention 六问卡片（发生了什么 / 影响 / 是否解决 / 太医操作 / 是否需用户 / 如何处理），可定位到设备/工程/任务；异常解决需备注与二次确认（必要时口令解锁）；消息可读、可确认、可跳转；安静时简洁空态。

## 源码结构

`NexusCore/Sources/NexusCore/`：
- `DesignSystem.swift`：动态语义色、字体、间距、圆角、状态胶囊、空态/加载/错误条、Markdown、消息气泡
- `Models.swift`：v0.4 全部接口模型、SSE 解析、纯逻辑辅助（六问、筛选、深链、目标解析）
- `APIClient.swift`：Cookie + CSRF、SSE 会话、附件上传、Keychain、外部跳转/剪贴板
- `AppModel.swift` / `AppModel+Chat.swift` / `AppModel+Dot.swift` / `AppModel+Providers.swift` / `AppModel+Operations.swift`：认证、全局状态、SSE 事件流、各模块请求
- `RootView.swift`：启动/登录/锁定、5 Tab、全局工具栏与全局弹层
- `DotView.swift` / `ChatView.swift` / `DSHViews.swift` / `CodexView.swift` / `ProvidersView.swift`
- `TasksView.swift` / `ProjectsView.swift` / `DevicesView.swift` / `OpsView.swift` / `SettingsView.swift` / `SharedViews.swift`

`NexusCore/Tests/NexusSelfTest/main.swift`：命令行自测（模型解码、SSE、六问、深链、筛选、设计系统、版本等）。

## 构建与自测

- `App/NexusApp.swift`：iOS App 入口（`RootView`）。
- `project.yml`：XcodeGen 工程描述（iOS 16.0+，bundle `com.tianshu.nexus`，URL scheme `nexus://`，`LSApplicationQueriesSchemes` 含 `chatgpt`）。
- `build-unsigned-ipa.sh`：Mac 有 Xcode 时一键构建无签名 IPA。
- `../.github/workflows/ios-unsigned-ipa.yml`：GitHub Actions macOS runner 流水线，产出 `Nexus-<ver>-unsigned.ipa` + SHA-256。

本机 Mac（无 Xcode/iOS SDK，Swift 6.1.2）验证命令：

```bash
swift build
swift run NexusSelfTest
```

最近结果见 `results/swift_macos_build_v04.log`：`swift build` 成功（首次全量 450.80s，修复后增量 200.11s），`swift run NexusSelfTest` 138/138 通过。本机无 Xcode/iOS SDK，**不能构建 IPA**；需安装 Xcode 或使用 GitHub Actions 工作流。

## 安装（SideStore）

1. iPhone 需 iOS 15.0+（SideStore 官方要求；本 App 最低 iOS 16.0）、设置锁屏密码。
2. 电脑安装 [iLoader](https://github.com/nab138/iloader)（当前 v2.4.5，MIT）并用 USB 连接 iPhone；登录本人 Apple ID（仅本地使用，不存云端）。
3. 安装 SideStore（**0.6.4 已被官方标记 DO NOT USE（登录 503）**；使用 0.7.0-alpha 或更新版本）与 LocalDevVPN（App Store 或 AltStore PAL；要求 iOS 15.0+；每次安装/更新/刷新前需开启）。详见 `docs/24-中文安装与升级教程.md`。
4. 在 iPhone 信任开发者证书，打开 LocalDevVPN 连接，登录 SideStore。
5. SideStore → Sources → 添加 `https://120.53.91.20:8082/nexus/releases/source.json` → 安装「天枢 Nexus」。
6. 免费 Apple 账号限制：同时最多 3 个自签 App、每 7 天需刷新；打开 SideStore 刷新即可续期（本 App 设置页会提示）。
7. IPA 完整性：发布源与 `version.json` 提供 SHA-256；下载后可 `shasum -a 256` 校验。
8. 回滚：`scripts/publish_ipa.sh --rollback` 或从 `source.json` 历史版本下载旧 IPA 用 SideStore 导入安装。
