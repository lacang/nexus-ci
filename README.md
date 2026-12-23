# 天枢 Nexus · 个人智能体统一控制中心

> 只服务一个人。统一接入 Hermes、DSH、天枢 Zero、C152、MiTV、云服务器、Mac、工程档案与太医 AIOps；PWA 与原生 iOS 客户端并存。

## 当前状态（v0.3.2，2026-12-24）

| 项 | 状态 |
|---|---|
| 生产 HTTPS（PWA，长期备用） | **<https://120.53.91.20:8082/nexus/>**（Let's Encrypt 公网 IP 短期证书，80 跳转，明文拒绝登录） |
| 原生 iOS 客户端 | v0.3.2：应用注册名 `CFBundleName`/`CFBundleDisplayName` 改为纯英文 **Tianshu Nexus**（修复 SideSign.DeveloperPortalError 10），界面与源名称保持中文；Bundle ID 稳定 `com.tianshu.nexus` |
| iOS 构建与 IPA | GitHub Actions run `51457243563`（tag `v0.3.2`）success；固定 **Xcode 16.4 / iPhoneOS 18.5 / XcodeGen 2.49.1**；IPA `Nexus-0.3.2-unsigned.ipa` 1,454,113 字节，SHA-256 `3bfb6966…49f9`；构建含非 ASCII 应用名阻断检查 |
| SideStore 私有源 | **<https://120.53.91.20:8082/nexus/releases/source.json>**（当前 0.3.2 (4) + 历史 0.3.1 (3)；中文源名/App 名保留；AltStore/SideStore Source 校验 0 error；Bundle ID/源地址不变，无需重配） |
| 实时任务协议 | `/api/events/stream`（SSE，SQLite `seq`/Last-Event-ID 续接/回放/去重）+ `/api/events/history`；Hermes/DSH/Zero 真实事件；取消写 `task.cancelled` |
| 智能体接入 | Hermes 真流式；DSH 官方 RPC `session/follow` 逐 token 增量（失败自动降级轮询并标注）；Zero taskd 真实任务/事件入统一事件总线；Codex 可行路径已实测（VPS SSH `codex app-server` JSON-RPC） |
| v0.3.1 新增 | 文件附件（Nexus 托管）、交付物 Markdown 预览、会话重命名/归档/排序；全双工语音编排层（打断/工具解耦/AEC 降级，未接真实 ASR/TTS）；自动化测试与生产隔离验证 |
| 生产基线 | v0.3.0、v0.2.0、v0.1.1 标签与回滚基线保留；未改 443 C152/MiTV；Hermes/DSH 进程未重启 |
| 真机状态 | **源码完成 + iOS 构建完成**；真机安装、真机验收需本人 iPhone（见 `docs/25`）；SideStore 0.6.4 已 DO NOT USE，请用 0.7.0-alpha+（见 `docs/24`） |

## 目录

| 路径 | 内容 |
|---|---|
| `prototype/` | FastAPI 适配层、统一事件总线、扩展路由（`features_api.py`、`voice_rt.py`、`adapters/`）+ 中文 PWA |
| `ios/` | SwiftUI 原生客户端：`NexusCore` Swift Package、App 入口、XcodeGen 工程、构建脚本、图标 |
| `.github/workflows/` | iOS 无签名 IPA 构建流水线（标签 `v*` 或手动触发，同版本去重） |
| `releases/` | SideStore `source.json`、`version.json` 与 IPA 静态分发目录（IPA 不入 Git） |
| `scripts/` | 验收/QA、Source 校验、IPA 发布/回滚、DSH RPC 联调、Codex 探测、证书维护、nginx 配置 |
| `docs/` | 架构/协议/安全/部署/验收/教程/交付报告 |
| `results/` · `docs/evidence/` | 验收、构建、扫描原始证据与截图 |

## 常用命令

```bash
cd /opt/data/nexus/prototype && ./run.sh            # 启动/确认服务（3095）
cat /opt/data/.nexus_pass                           # 登录口令（600，勿外传）
/opt/hermes/.venv/bin/python scripts/acceptance_check.py
/opt/hermes/.venv/bin/python scripts/qa_v031.py
/opt/hermes/.venv/bin/python scripts/check_source.py --online --verify-sha
/opt/hermes/.venv/bin/python -m unittest prototype/tests/test_contract.py
# Swift 包（在 macOS 上）
cd ios/NexusCore && swift build && swift run NexusSelfTest
# IPA 发布（CI 产物下载后；发布源/版本/历史由脚本原子更新）
scripts/publish_ipa.sh releases/Nexus-0.3.1-unsigned.ipa 0.3.1 "更新说明" --build 3
```

## 文档索引

1. [资产审计](docs/01-资产审计报告.md) · 2. [逆向研究](docs/02-逆向研究报告.md) · 3. [选型评分](docs/03-技术选型评分表.md) · 4. [复用与许可证](docs/04-源码复用与许可证清单.md) · 5. [架构](docs/05-架构设计.md) · 6. [适配器规范](docs/06-接口与适配器规范.md) · 7. [测试报告](docs/07-安全与性能测试报告.md) · 8. [路线图](docs/08-后续路线图.md) · 9. [部署回滚](docs/09-部署维护与回滚.md) · 10. [iPhone 真机清单](docs/10-iPhone真机验收清单.md) · 11. [工程台账](docs/11-工程台账.md) · 12. [v0.2 发布报告](docs/12-v0.2发布与验收报告.md) · 13. [语音协议](docs/13-语音协议与解耦设计.md) · 14. [实时任务事件协议](docs/14-v0.3-实时任务事件协议.md) · 15. [iOS 客户端与 SideStore](docs/15-v0.3-iOS客户端与SideStore.md) · 16. [v0.3 安全审计与验收](docs/16-v0.3-安全审计与验收.md) · 17. [v0.3 发布说明与缺口](docs/17-v0.3-发布说明与真实缺口.md) · 18. [DSH RPC 增量流](docs/18-dsh-rpc增量流.md) · 19. [全双工语音](docs/19-全双工语音实现.md) · 20. [Zero 事件总线](docs/20-zero事件总线.md) · 21. [Codex 可行性](docs/21-Codex接入可行性验证.md) · 22. [附件/交付物/会话管理](docs/22-附件交付物与会话管理.md) · 23. [自动化测试与隔离](docs/23-自动化测试与隔离验证.md) · 24. [中文安装与升级教程](docs/24-中文安装与升级教程.md) · 25. [iPhone 真机验收清单 v0.3.1](docs/25-iPhone真机验收清单-v031.md) · 26. [v0.3.1 交付报告](docs/26-v0.3.1交付报告.md) · 27. [v0.3.2 兼容修复](docs/27-v0.3.2-兼容修复.md)
