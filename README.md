# 天枢 Nexus · 个人智能体统一移动端（v0.2 生产化）

> 只服务一个人。统一接入 Hermes、DSH、天枢 Zero、C152、MiTV、云服务器、Mac、工程档案与太医 AIOps。不重复部署智能体、不建第二套记忆、不破坏既有服务。

## 当前状态（2026-12-24，v0.2.0）

| 项 | 状态 |
|---|---|
| 安全 HTTPS 入口 | **<https://120.53.91.20:8082/nexus/>**（Let's Encrypt 公网 IP 短期证书，外网证书校验通过；HTTP 308 跳转 HTTPS；明文拒绝登录） |
| 独立仓库 | `/opt/data/nexus`（tag `v0.2.0`；v0.1.1 为冻结回滚基线） |
| 登录 | 口令在 `/opt/data/.nexus_pass`（600，v0.2 已轮换）；Secure/HttpOnly/SameSite=Strict Cookie + CSRF 头 + 5 次失败锁 5 分钟 + 会话撤销 + 审计 |
| 已真实接入 | Hermes（真流式/停止/图片/任务/会话）、DSH（会话/任务/通知/用量/定时/停止/真实阶段）、天枢 Zero（Tailscale + 云桥心跳，0.4.8 在线）、C152（桥接服务）、MiTV 云桥（当前离线）、云服务器、Mac |
| 已接入数据源 | 太医 AIOps（只读 SQLite：事故/修复/工作流/Token 台账/心跳）、工程档案（PROJECT_INDEX + PROJECT.md + Git）、证书状态、语音基础设施健康 |
| 明确未完成 | 实时语音会话（仅健康检查与协议设计）、DSH 原生逐 token 流（`/m/api` 无增量，见报告）、PWA Web Push、文件附件、会话重命名/归档、Capacitor 原生壳、Codex（无 CLI）、iPhone 真机验收（需本人） |
| 生产影响 | 新增 Nexus 服务；nginx 新增 8082 协议分流（TLS→Nexus，明文→原 ximai-dashboard 18082）、80 跳转、stream 模块（nginx 1.24.0 补丁升级）；443 C152 固定证书与 MiTV 云桥**未改动** |

## 目录

| 路径 | 内容 |
|---|---|
| `prototype/` | FastAPI 适配层 + 原生中文 PWA（零前端依赖） |
| `prototype/run.sh` | 独立启动脚本（3095，状态目录 `prototype/.state/`） |
| `docs/` | 审计、逆向研究、评分、架构、适配器、测试、路线图、部署回滚、真机清单、台账、v0.2 报告、语音协议 |
| `scripts/` | nginx/HTTPS/证书维护配置、验收脚本、无头浏览器 UI 验收 |
| `results/` | 验收原始结果（JSON/日志） |
| `docs/evidence/` | 移动端 390×844 截图与 UI 结果 |
| `research/` | 候选仓库浅克隆（不入库） |

## 快速开始

```bash
cd /opt/data/nexus/prototype && ./run.sh      # 启动 3095
curl -s http://127.0.0.1:3095/healthz
cat /opt/data/.nexus_pass                     # 登录口令（600）
```

手机访问 **<https://120.53.91.20:8082/nexus/>**，Safari 分享 → 添加到主屏幕（HTTPS 下离线壳/Service Worker 可用）。

验收：`/opt/hermes/.venv/bin/python scripts/acceptance_check.py`；UI：`NEXUS_UI_BASE=http://127.0.0.1:3095/ scripts/ui_check.py`（需先起无头 Chrome，见脚本）。规则：`/opt/hermes/.venv/bin/python -m unittest prototype/tests/test_contract.py -v`。

## 文档索引
1. [资产审计报告](docs/01-资产审计报告.md)
2. [候选逆向研究报告](docs/02-逆向研究报告.md)
3. [技术选型评分表](docs/03-技术选型评分表.md)
4. [源码复用与许可证清单](docs/04-源码复用与许可证清单.md)
5. [架构设计](docs/05-架构设计.md)
6. [接口与适配器规范](docs/06-接口与适配器规范.md)
7. [安全与性能测试报告](docs/07-安全与性能测试报告.md)
8. [后续路线图](docs/08-后续路线图.md)
9. [部署、维护与回滚](docs/09-部署维护与回滚.md)
10. [iPhone 真机验收清单](docs/10-iPhone真机验收清单.md)
11. [工程台账](docs/11-工程台账.md)
12. [v0.2 发布与验收报告](docs/12-v0.2发布与验收报告.md)
13. [语音协议与解耦设计](docs/13-语音协议与解耦设计.md)
