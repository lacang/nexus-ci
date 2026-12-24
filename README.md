# 天枢 Nexus · 个人智能体统一控制中心

> 只服务一个人。统一接入 Hermes、DSH、天枢 Zero、C152、MiTV、云服务器、Mac、工程档案与太医 AIOps；PWA 与原生 iOS 客户端并存。

## 当前状态（v0.4.0，2026-12-24）

> 交付报告：`docs/32-v0.4-交付报告.md`。四态：源码 / 构建 / 发布 / 真机验收严格区分。

| 项 | 状态 |
|---|---|
| 生产 HTTPS（PWA v0.4） | **<https://120.53.91.20:8082/nexus/>**（Let's Encrypt 公网 IP 证书，80 跳转，明文拒绝登录）；PWA 重构为 5 Tab（Dot/对话/任务/工程/设备）+ 运维消息/设置 |
| 原生 iOS 客户端 | **v0.4.0 (build 5)**：5 Tab + 独立 DesignSystem + Dot/多模型与智能体对话/DSH Server/DSH Mac/Codex/任务 v2/工程 v2/设备独立面板/运维六问；Bundle ID `com.tianshu.nexus`，注册名 ASCII `Tianshu Nexus` |
| iOS 构建与 IPA | GitHub Actions run `51473565347` success（49s）；tag `v0.4.0` 指向 `2386eba`；IPA `Nexus-0.4.0-unsigned.ipa` **2,801,040 字节**，SHA-256 `e0f7da647ec8cfcaf7b5734bc1867221568f9e62c5a4af4c2e30625e87e121db`；Xcode 16.4 / iPhoneOS 18.5 / XcodeGen 2.49.1 |
| SideStore 私有源 | **<https://120.53.91.20:8082/nexus/releases/source.json>**（当前 **0.4.0 (5)** + 0.3.2 (4) + 0.3.1 (3)；Bundle ID/源地址不变，无需重配；`check_source --online --verify-sha` errors=0 warnings=0） |
| 后端 v0.4 | 模型供应商与独立会话（DeepSeek/混元/豆包/OpenAI/Grok/自定义）、Dot（复用 Hermes）、DSH Server 完整能力、DSH Mac 桥 `/v2/*`、Codex 独立入口、任务 v2、工程 v2（14 工程）、设备独立面板、太医六问/attention、统一快照 `/api/core/snapshot` |
| 任务与事件 | `/api/events/stream` SSE + SQLite；`/api/tasks/v2` 聚合 Hermes/DSH/DSH Mac/Codex/Zero，真实阶段/动作/交付物/消耗，不伪造百分比 |
| 智能体接入 | Hermes 真流式；DSH Server `/m/api`（`session/follow` 增量 + 完整文件/模型/定时/用量）；DSH Mac 经桥（`dsh headless --json` 异步任务/事件/取消）；Codex 经 SSH app-server（SSE + transcript + 中断） |
| 验收 | 生产验收 `results/acceptance_v04.json` **58/58**；既有回归 `results/acceptance_v04_legacy.json` pass=true；离线测试 123 项 OK；PWA 27 张截图 + 真实后端 headless 冒烟 0 错误 |
| 生产基线 | Hermes PID 212 / DSH PID 363509 未重启；未改 443 C152/MiTV；v0.3.2/v0.3.0/v0.2.0/v0.1.1 标签与回滚基线保留 |
| 真机状态 | **源码 + CI 构建 + IPA 发布完成；真机安装/验收待本人 iPhone**（见 `docs/30`、`docs/25`）；SideStore 请用 0.7.0-alpha+（见 `docs/24`） |
| 真实缺口 | DeepSeek 官方 API 余额 402（混元/豆包可用）；OpenAI/Grok 无 key；真机待验；MiTV 离线/P4X 未接入；设备写操作未真实执行；语音仍为编排层（详见 `docs/32` §6） |

## 目录

| 路径 | 内容 |
|---|---|
| `prototype/` | FastAPI 适配层、统一事件总线、v0.4 模块（`providers_api.py`、`dot_api.py`、`dsh_server_api.py`、`dsh_mac_api.py`、`codex_api.py`、`device_ops_api.py`、`projects_tasks_api.py`）、`features_api.py`、`voice_rt.py`、`adapters/`、`data/projects_v2.json` + v0.4 PWA |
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
/opt/hermes/.venv/bin/python scripts/acceptance_v04.py        # v0.4 新接口/真实验收
/opt/hermes/.venv/bin/python scripts/acceptance_check.py    # 既有回归验收
/opt/hermes/.venv/bin/python scripts/qa_v031.py
/opt/hermes/.venv/bin/python scripts/check_source.py --online --verify-sha
/opt/hermes/.venv/bin/python -m unittest prototype/tests/test_contract.py
# Swift 包（在 macOS 上）
cd ios/NexusCore && swift build && swift run NexusSelfTest
# IPA 发布（CI 产物下载后；发布源/版本/历史由脚本原子更新）
scripts/publish_ipa.sh releases/Nexus-0.3.1-unsigned.ipa 0.3.1 "更新说明" --build 3
```

## 文档索引

1. [资产审计](docs/01-资产审计报告.md) · 2. [逆向研究](docs/02-逆向研究报告.md) · 3. [选型评分](docs/03-技术选型评分表.md) · 4. [复用与许可证](docs/04-源码复用与许可证清单.md) · 5. [架构](docs/05-架构设计.md) · 6. [适配器规范](docs/06-接口与适配器规范.md) · 7. [测试报告](docs/07-安全与性能测试报告.md) · 8. [路线图](docs/08-后续路线图.md) · 9. [部署回滚](docs/09-部署维护与回滚.md) · 10. [iPhone 真机清单](docs/10-iPhone真机验收清单.md) · 11. [工程台账](docs/11-工程台账.md) · 12. [v0.2 发布报告](docs/12-v0.2发布与验收报告.md) · 13. [语音协议](docs/13-语音协议与解耦设计.md) · 14. [实时任务事件协议](docs/14-v0.3-实时任务事件协议.md) · 15. [iOS 客户端与 SideStore](docs/15-v0.3-iOS客户端与SideStore.md) · 16. [v0.3 安全审计与验收](docs/16-v0.3-安全审计与验收.md) · 17. [v0.3 发布说明与缺口](docs/17-v0.3-发布说明与真实缺口.md) · 18. [DSH RPC 增量流](docs/18-dsh-rpc增量流.md) · 19. [全双工语音](docs/19-全双工语音实现.md) · 20. [Zero 事件总线](docs/20-zero事件总线.md) · 21. [Codex 可行性](docs/21-Codex接入可行性验证.md) · 22. [附件/交付物/会话管理](docs/22-附件交付物与会话管理.md) · 23. [自动化测试与隔离](docs/23-自动化测试与隔离验证.md) · 24. [中文安装与升级教程](docs/24-中文安装与升级教程.md) · 25. [iPhone 真机验收清单 v0.3.1](docs/25-iPhone真机验收清单-v031.md) · 26. [v0.3.1 交付报告](docs/26-v0.3.1交付报告.md) · 27. [v0.3.2 兼容修复](docs/27-v0.3.2-兼容修复.md) · 28. [v0.4 API 契约](docs/28-v0.4-API契约.md) · 29. [DSH Mac 桥扩展](docs/29-DSH-Mac桥扩展.md) · 30. [v0.4 iOS 重构](docs/30-v0.4-iOS重构说明.md) · 31. [产品 IA 调研](docs/31-产品信息架构调研-v0.4.md) · 32. [v0.4 交付报告](docs/32-v0.4-交付报告.md)
