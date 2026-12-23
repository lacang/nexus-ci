# 天枢 Nexus · 个人智能体统一控制中心

> 只服务一个人。统一接入 Hermes、DSH、天枢 Zero、C152、MiTV、云服务器、Mac、工程档案与太医 AIOps；PWA 与原生 iOS 客户端并存。

## 当前状态（v0.3.0，2026-12-24）

| 项 | 状态 |
|---|---|
| 生产 HTTPS（PWA，保留为长期备用） | **<https://120.53.91.20:8082/nexus/>**（Let's Encrypt 公网 IP 短期证书，80 跳转，明文拒绝登录） |
| 原生 iOS 客户端 | `ios/NexusCore`（SwiftUI，可在 macOS 编译/测试）+ `ios/App` + XcodeGen 工程；**IPA 尚未产出**（本机 Mac 无 Xcode/iOS SDK，磁盘仅 ~2.1 GiB） |
| 原生构建流水线 | GitHub Actions `ios-unsigned-ipa.yml`（macos-15，无签名 IPA + SHA-256）与 `ios/build-unsigned-ipa.sh`；需 Xcode 或 GitHub 仓库授权 |
| 实时任务协议 | `/api/events/stream`（SSE，SQLite 事件持久化，`seq`/Last-Event-ID 续接/回放/去重）+ `/api/events/history`；取消写 `task.cancelled`；无虚假进度 |
| SideStore 分发 | 发布源 `releases/source.json`、版本接口 `/api/version`、`scripts/publish_ipa.sh`（SHA-256/更新日志/历史回滚）；当前无 IPA 版本（不伪造） |
| 生产基线 | v0.2.0（HTTPS/CSRF/轮换/太医/Zero/工程中心）；v0.1.1 回滚基线保留；本次未改 443 C152/MiTV、未重启 Hermes/DSH |
| 明确未完成 | IPA 构建（阻塞：Xcode 缺失）、DSH 原生逐 token 流、实时语音会话、Web Push/小组件/Live Activities、Zero 任务并入事件总线、真机验收（需本人） |

## 目录

| 路径 | 内容 |
|---|---|
| `prototype/` | FastAPI 适配层 + 原生中文 PWA（v0.2 生产基线） |
| `ios/` | SwiftUI 原生客户端：`NexusCore` Swift Package、App 入口、XcodeGen 工程、构建脚本、资源 |
| `.github/workflows/` | iOS 无签名 IPA 构建流水线 |
| `releases/` | SideStore 发布源、版本信息（IPA 发布后填充） |
| `scripts/` | 验收脚本、UI 验收、证书维护、IPA 发布/回滚、nginx 配置 |
| `docs/` | 架构/协议/安全/部署/验收/台账等（见下） |
| `results/` · `docs/evidence/` | 验收原始结果与截图 |

## 常用命令

```bash
cd /opt/data/nexus/prototype && ./run.sh            # 启动服务（3095）
cat /opt/data/.nexus_pass                           # 登录口令（600）
/opt/hermes/.venv/bin/python scripts/acceptance_check.py
/opt/hermes/.venv/bin/python -m unittest prototype/tests/test_contract.py
# Swift 包（在 macOS 上）
cd ios/NexusCore && swift build && swift run NexusSelfTest
# IPA（需 Mac 安装 Xcode + xcodegen）
ios/build-unsigned-ipa.sh 0.3.0
scripts/publish_ipa.sh Nexus-0.3.0-unsigned.ipa 0.3.0 "更新说明"
```

## 文档索引

1. [资产审计](docs/01-资产审计报告.md) · 2. [逆向研究](docs/02-逆向研究报告.md) · 3. [选型评分](docs/03-技术选型评分表.md) · 4. [复用与许可证](docs/04-源码复用与许可证清单.md) · 5. [架构](docs/05-架构设计.md) · 6. [适配器规范](docs/06-接口与适配器规范.md) · 7. [测试报告](docs/07-安全与性能测试报告.md) · 8. [路线图](docs/08-后续路线图.md) · 9. [部署回滚](docs/09-部署维护与回滚.md) · 10. [iPhone 真机清单](docs/10-iPhone真机验收清单.md) · 11. [工程台账](docs/11-工程台账.md) · 12. [v0.2 发布报告](docs/12-v0.2发布与验收报告.md) · 13. [语音协议](docs/13-语音协议与解耦设计.md) · 14. [实时任务事件协议](docs/14-v0.3-实时任务事件协议.md) · 15. [iOS 客户端与 SideStore](docs/15-v0.3-iOS客户端与SideStore.md) · 16. [v0.3 安全审计与验收](docs/16-v0.3-安全审计与验收.md) · 17. [v0.3 发布说明与缺口](docs/17-v0.3-发布说明与真实缺口.md)
