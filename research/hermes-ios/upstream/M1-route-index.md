# M1 路由/方法/事件索引（由固定提交源码生成）

生成时间：2026-12-25；hermes-agent `50deabc`；hermes-official-plugins `4ee5f2e`。

## 1. Dashboard/Webapp REST + WS 路由（hermes_cli）

### `hermes-agent/hermes_cli/web_routers/actions.py`

| 方法 | 路径 | 行 |
|---|---|---|
| POST | `/api/gateway/restart` | 177 |
| GET | `/api/gateway/migrate/plan` | 186 |
| POST | `/api/gateway/migrate` | 194 |
| POST | `/api/gateway/drain` | 210 |
| POST | `/api/hermes/update` | 311 |
| POST | `/api/hermes/update/cancel` | 403 |
| GET | `/api/hermes/update/check` | 595 |
| POST | `/api/hermes/update/channel` | 611 |

### `hermes-agent/hermes_cli/web_routers/analytics.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/config/raw` | 33 |
| PUT | `/api/config/raw` | 56 |
| GET | `/api/analytics/usage` | 116 |
| GET | `/api/analytics/models` | 333 |

### `hermes-agent/hermes_cli/web_routers/audio.py`

| 方法 | 路径 | 行 |
|---|---|---|
| POST | `/api/audio/transcribe` | 90 |
| GET | `/api/audio/voice-config` | 153 |
| GET | `/api/audio/voice-live/status` | 184 |
| POST | `/api/audio/voice-live/session` | 195 |
| POST | `/api/audio/voice-live/release` | 231 |
| GET | `/api/audio/voice-live/gemini/models` | 244 |
| GET | `/api/audio/elevenlabs/voices` | 278 |
| POST | `/api/audio/speak` | 353 |
| POST | `/api/audio/tts-lease` | 410 |
| POST | `/api/audio/stt-lease` | 547 |
| WEBSOCKET | `/api/audio/transcribe-stream` | 582 |
| WEBSOCKET | `/api/audio/speak-stream` | 678 |

### `hermes-agent/hermes_cli/web_routers/backend_migration.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/gateway/migrate/backends/plan` | 588 |
| POST | `/api/gateway/migrate/backends/apply` | 608 |
| POST | `/api/gateway/migrate/backends/restore` | 658 |
| GET | `/api/gateway/migrate/backends/status` | 686 |

### `hermes-agent/hermes_cli/web_routers/chat_workspaces.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/chat/workspaces` | 76 |

### `hermes-agent/hermes_cli/web_routers/chat_ws.py`

| 方法 | 路径 | 行 |
|---|---|---|
| WEBSOCKET | `/api/console` | 242 |
| WEBSOCKET | `/api/pty` | 493 |
| WEBSOCKET | `/api/ws` | 669 |
| WEBSOCKET | `/api/pub` | 762 |
| WEBSOCKET | `/api/events` | 774 |

### `hermes-agent/hermes_cli/web_routers/cloud.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/cloud/machines` | 37 |
| POST | `/api/cloud/machines/refresh` | 44 |
| GET | `/api/cloud/agents` | 51 |
| POST | `/api/cloud/agents/{agent_id}/start` | 56 |
| POST | `/api/cloud/agents/{agent_id}/connect` | 64 |
| POST | `/api/cloud/agents/{agent_id}/token` | 71 |

### `hermes-agent/hermes_cli/web_routers/config_env.py`

| 方法 | 路径 | 行 |
|---|---|---|
| PUT | `/api/config` | 192 |
| GET | `/api/env` | 339 |
| PUT | `/api/env` | 408 |
| GET | `/api/providers/custom-endpoints` | 958 |
| POST | `/api/providers/custom-endpoints` | 971 |
| POST | `/api/providers/custom-endpoints/{endpoint_id}/activate` | 1006 |
| DELETE | `/api/providers/custom-endpoints/{endpoint_id}` | 1061 |
| POST | `/api/providers/custom-endpoints/validate` | 1095 |
| POST | `/api/providers/validate` | 1240 |
| DELETE | `/api/env` | 1309 |
| POST | `/api/env/reveal` | 1327 |

### `hermes-agent/hermes_cli/web_routers/cron.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/cron/jobs` | 806 |
| GET | `/api/cron/jobs/{job_id}` | 811 |
| GET | `/api/cron/jobs/{job_id}/runs` | 816 |
| POST | `/api/cron/jobs` | 821 |
| GET | `/api/cron/jobs/paused/{draft_id}` | 838 |
| POST | `/api/cron/jobs/paused/{draft_id}` | 844 |
| GET | `/api/cron/delivery-targets` | 859 |
| PUT | `/api/cron/jobs/{job_id}` | 885 |
| POST | `/api/cron/jobs/{job_id}/pause` | 890 |
| POST | `/api/cron/jobs/{job_id}/resume` | 895 |
| POST | `/api/cron/jobs/{job_id}/trigger` | 900 |
| POST | `/api/cron/jobs/{job_id}/cancel` | 907 |
| DELETE | `/api/cron/jobs/{job_id}` | 912 |
| POST | `/api/cron/fire` | 917 |
| GET | `/api/cron/blueprints` | 1035 |
| POST | `/api/cron/blueprints/instantiate` | 1054 |

### `hermes-agent/hermes_cli/web_routers/dashboard_ui.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/dashboard/themes` | 54 |
| PUT | `/api/dashboard/theme` | 74 |
| GET | `/api/dashboard/font` | 93 |
| PUT | `/api/dashboard/font` | 103 |
| GET | `/api/dashboard/plugins` | 112 |
| GET | `/api/dashboard/plugins/rescan` | 126 |
| GET | `/api/dashboard/plugins/hub` | 133 |
| GET | `/api/dashboard/plugins/catalog` | 162 |
| POST | `/api/dashboard/agent-plugins/install` | 203 |
| POST | `/api/dashboard/agent-plugins/update-all` | 238 |
| GET | `/api/dashboard/plugins/auto-update` | 255 |
| PUT | `/api/dashboard/plugins/auto-update` | 262 |
| POST | `/api/dashboard/agent-plugins/{name:path}/enable` | 273 |
| POST | `/api/dashboard/agent-plugins/{name:path}/disable` | 280 |
| POST | `/api/dashboard/agent-plugins/{name:path}/update` | 288 |
| DELETE | `/api/dashboard/agent-plugins/{name:path}` | 305 |
| POST | `/api/dashboard/agent-plugins/activate` | 312 |
| PUT | `/api/dashboard/plugin-providers` | 343 |
| POST | `/api/dashboard/plugins/{name:path}/visibility` | 372 |
| GET | `/dashboard-plugins/@{profile}/{plugin_name}/{file_path:path}` | 411 |
| GET | `/dashboard-plugins/{plugin_name}/{file_path:path}` | 418 |

### `hermes-agent/hermes_cli/web_routers/delegation.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/delegation/routing` | 86 |
| PUT | `/api/delegation/backend` | 113 |
| PUT | `/api/delegation/backends/model_map` | 220 |
| PUT | `/api/delegation/backends/profile_routes` | 242 |

### `hermes-agent/hermes_cli/web_routers/desktop_plugins.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/desktop-plugins/root` | 117 |
| POST | `/api/desktop-plugins/reconcile` | 122 |
| POST | `/api/desktop-plugins/adopt` | 135 |
| GET | `/api/desktop-plugins/list` | 149 |
| GET | `/api/desktop-plugins/read` | 154 |

### `hermes-agent/hermes_cli/web_routers/display.py`

| 方法 | 路径 | 行 |
|---|---|---|
| WEBSOCKET | `/api/display/ws` | 76 |

### `hermes-agent/hermes_cli/web_routers/files.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/media` | 584 |
| GET | `/api/media/proxy` | 674 |
| POST | `/api/chat/image-upload` | 808 |
| POST | `/api/chat/media-upload` | 866 |
| GET | `/api/files` | 916 |
| GET | `/api/files/read` | 974 |
| POST | `/api/files/ticket` | 1067 |
| GET | `/api/files/download` | 1114 |
| GET | `/api/files/stream` | 1134 |
| POST | `/api/files/upload` | 1182 |
| POST | `/api/files/upload-stream` | 1241 |
| POST | `/api/files/mkdir` | 1262 |
| DELETE | `/api/files` | 1273 |
| GET | `/api/fs/list` | 1321 |
| GET | `/api/fs/read-text` | 1344 |
| POST | `/api/fs/write-text` | 1428 |
| POST | `/api/fs/rename` | 1526 |
| GET | `/api/fs/read-data-url` | 1652 |
| GET | `/api/fs/stat` | 1790 |
| GET | `/api/fs/download` | 1939 |
| GET | `/api/fs/git-root` | 1966 |
| GET | `/api/fs/default-cwd` | 1983 |

### `hermes-agent/hermes_cli/web_routers/gateway_connections.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/gateway-connections` | 44 |
| POST | `/api/gateway-connections` | 62 |
| DELETE | `/api/gateway-connections/{connection_id}` | 74 |
| POST | `/api/gateway-connections/launch-mode` | 90 |
| POST | `/api/gateway-connections/last-used` | 95 |
| POST | `/api/gateway-connections/{connection_id}/primary` | 100 |
| POST | `/api/gateway-connections/{connection_id}/test` | 105 |

### `hermes-agent/hermes_cli/web_routers/gateway_connections_reach.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/gateway-connections/{connection_id}/oauth` | 72 |
| POST | `/api/gateway-connections/{connection_id}/oauth/start` | 77 |
| POST | `/api/gateway-connections/{connection_id}/oauth/complete` | 90 |
| DELETE | `/api/gateway-connections/{connection_id}/oauth` | 98 |
| GET | `/api/gateway-connections/{connection_id}/ssh` | 137 |
| POST | `/api/gateway-connections/{connection_id}/ssh` | 142 |
| DELETE | `/api/gateway-connections/{connection_id}/ssh` | 147 |

### `hermes-agent/hermes_cli/web_routers/git.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/git/status` | 65 |
| GET | `/api/git/gh-auth` | 98 |
| GET | `/api/git/github-pr` | 143 |
| GET | `/api/git/worktrees` | 165 |
| GET | `/api/git/branches` | 170 |
| GET | `/api/git/base-branches` | 175 |
| GET | `/api/git/review/list` | 180 |
| GET | `/api/git/review/diff` | 205 |
| GET | `/api/git/file-diff` | 215 |
| GET | `/api/git/review/commit-context` | 222 |
| GET | `/api/git/review/rev-parse` | 230 |
| GET | `/api/git/review/ship-info` | 235 |
| POST | `/api/git/review/pr-list` | 240 |
| POST | `/api/git/review/stage` | 245 |
| POST | `/api/git/review/unstage` | 250 |
| POST | `/api/git/review/revert` | 255 |
| POST | `/api/git/review/commit` | 260 |
| POST | `/api/git/review/push` | 265 |
| POST | `/api/git/review/create-pr` | 270 |
| POST | `/api/git/worktree/add` | 275 |
| POST | `/api/git/worktree/remove` | 286 |
| POST | `/api/git/branch/switch` | 293 |

### `hermes-agent/hermes_cli/web_routers/linear.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/linear/issue` | 33 |

### `hermes-agent/hermes_cli/web_routers/local_models.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/local-models/status` | 580 |
| GET | `/api/local-models/hardware` | 637 |
| GET | `/api/local-models/catalog` | 720 |
| POST | `/api/local-models/runtime/install` | 809 |
| POST | `/api/local-models/download` | 874 |
| POST | `/api/local-models/download/pause` | 892 |
| POST | `/api/local-models/download/resume` | 905 |
| DELETE | `/api/local-models/models/{model_id}` | 914 |
| POST | `/api/local-models/quickstart` | 972 |
| POST | `/api/local-models/server` | 1049 |
| POST | `/api/local-models/eject` | 1075 |
| POST | `/api/local-models/activate` | 1093 |
| GET | `/api/local-models/jobs` | 1131 |
| GET | `/api/local-models/jobs/{job_id}` | 1141 |
| GET | `/api/local-models/search` | 1151 |
| GET | `/api/local-models/search/files` | 1160 |
| POST | `/api/local-models/download-browsed` | 1169 |
| POST | `/api/local-models/sideload` | 1219 |

### `hermes-agent/hermes_cli/web_routers/mcp.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/mcp/servers` | 80 |
| POST | `/api/mcp/servers` | 98 |
| PUT | `/api/mcp/servers` | 151 |
| DELETE | `/api/mcp/servers/{name}` | 175 |
| POST | `/api/mcp/servers/{name}/test` | 197 |
| POST | `/api/mcp/servers/{name:path}/auth` | 231 |
| GET | `/api/mcp/oauth/flows/{flow_id}` | 312 |
| DELETE | `/api/mcp/oauth/flows/{flow_id}` | 324 |
| GET | `/api/mcp/oauth/callback/{server_name:path}` | 338 |
| PUT | `/api/mcp/servers/{name}/enabled` | 404 |
| PUT | `/api/mcp/servers/{name}/tools` | 424 |
| GET | `/api/mcp/catalog` | 444 |
| POST | `/api/mcp/catalog/install` | 450 |

### `hermes-agent/hermes_cli/web_routers/memory_providers.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/memory/providers/{name}/config` | 514 |
| POST | `/api/memory/providers/{name}/setup` | 535 |
| PUT | `/api/memory/providers/{name}/config` | 560 |

### `hermes-agent/hermes_cli/web_routers/messaging.py`

| 方法 | 路径 | 行 |
|---|---|---|
| POST | `/api/messaging/whatsapp/onboarding/start` | 706 |
| GET | `/api/messaging/whatsapp/onboarding/{pairing_id}` | 757 |
| POST | `/api/messaging/whatsapp/onboarding/{pairing_id}/apply` | 766 |
| DELETE | `/api/messaging/whatsapp/onboarding/{pairing_id}` | 823 |
| POST | `/api/messaging/telegram/onboarding/start` | 888 |
| GET | `/api/messaging/telegram/onboarding/{pairing_id}` | 911 |
| POST | `/api/messaging/telegram/onboarding/{pairing_id}/apply` | 950 |
| DELETE | `/api/messaging/telegram/onboarding/{pairing_id}` | 993 |
| GET | `/api/messaging/platforms` | 1003 |
| GET | `/api/messaging/platforms/signature` | 1027 |
| POST | `/api/messaging/catalog/{name}/install` | 1040 |
| PUT | `/api/messaging/platforms/{platform_id}` | 1095 |
| POST | `/api/messaging/platforms/{platform_id}/test` | 1360 |

### `hermes-agent/hermes_cli/web_routers/messaging_relay.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/messaging/relay` | 44 |
| POST | `/api/messaging/relay/{platform}/link` | 50 |
| GET | `/api/messaging/relay/link/{code}` | 56 |
| DELETE | `/api/messaging/relay/{platform}/accounts/{platform_user_id}` | 61 |

### `hermes-agent/hermes_cli/web_routers/models.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/model/info` | 124 |
| GET | `/api/model/options` | 175 |
| GET | `/api/model/recommended-default` | 214 |
| GET | `/api/model/auxiliary` | 257 |
| GET | `/api/model/moa` | 311 |
| PUT | `/api/model/moa` | 342 |
| POST | `/api/model/set` | 416 |

### `hermes-agent/hermes_cli/web_routers/oauth.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/providers/oauth` | 689 |
| DELETE | `/api/providers/oauth/{provider_id}` | 761 |
| POST | `/api/providers/oauth/{provider_id}/start` | 835 |
| POST | `/api/providers/oauth/{provider_id}/submit` | 897 |
| GET | `/api/providers/oauth/{provider_id}/poll/{session_id}` | 943 |
| GET | `/api/providers/oauth/nous/handoff` | 987 |
| DELETE | `/api/providers/oauth/sessions/{session_id}` | 1006 |
| GET | `/api/providers/oauth/{provider_id}/accounts` | 1035 |
| DELETE | `/api/providers/oauth/{provider_id}/accounts/{entry_id}` | 1048 |

### `hermes-agent/hermes_cli/web_routers/ops.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/pairing` | 87 |
| POST | `/api/pairing/approve` | 94 |
| POST | `/api/pairing/revoke` | 123 |
| POST | `/api/pairing/clear-pending` | 134 |
| GET | `/api/webhooks` | 162 |
| POST | `/api/webhooks/enable` | 180 |
| POST | `/api/webhooks` | 211 |
| DELETE | `/api/webhooks/{name}` | 276 |
| PUT | `/api/webhooks/{name}/enabled` | 292 |
| POST | `/api/gateway/start` | 314 |
| POST | `/api/gateway/stop` | 327 |
| GET | `/api/credentials/pool` | 369 |
| POST | `/api/credentials/pool` | 398 |
| DELETE | `/api/credentials/pool/{provider}/{index}` | 460 |
| GET | `/api/memory` | 520 |
| PUT | `/api/memory/provider` | 536 |
| POST | `/api/memory/reset` | 558 |
| POST | `/api/ops/doctor` | 586 |
| POST | `/api/ops/security-audit` | 592 |
| POST | `/api/ops/backup` | 616 |
| GET | `/api/ops/backup/download` | 652 |
| POST | `/api/ops/import` | 681 |
| POST | `/api/ops/import-upload` | 703 |
| GET | `/api/ops/hooks` | 748 |
| POST | `/api/ops/hooks` | 797 |
| DELETE | `/api/ops/hooks` | 849 |
| GET | `/api/ops/checkpoints` | 885 |
| POST | `/api/ops/checkpoints/prune` | 915 |

### `hermes-agent/hermes_cli/web_routers/profiles.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/profiles` | 1041 |
| POST | `/api/profiles` | 1046 |
| GET | `/api/profiles/active` | 1093 |
| POST | `/api/profiles/active` | 1114 |
| GET | `/api/profiles/{name}/setup-command` | 1125 |
| POST | `/api/profiles/{name}/open-terminal` | 1146 |
| PATCH | `/api/profiles/{name}` | 1168 |
| DELETE | `/api/profiles/{name}` | 1187 |
| GET | `/api/profiles/{name}/soul` | 1208 |
| PUT | `/api/profiles/{name}/soul` | 1223 |
| PUT | `/api/profiles/{name}/description` | 1245 |
| PUT | `/api/profiles/{name}/model` | 1259 |
| POST | `/api/profiles/{name}/describe-auto` | 1275 |
| POST | `/api/profiles/{name}/export` | 1349 |
| POST | `/api/profiles/{name}/export/download` | 1367 |
| POST | `/api/profiles/import` | 1386 |
| GET | `/api/profiles/{name}/desktop-overlay` | 1415 |

### `hermes-agent/hermes_cli/web_routers/report_export.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/fs/export-report/preflight` | 108 |
| POST | `/api/fs/export-report` | 135 |

### `hermes-agent/hermes_cli/web_routers/sessions.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/sessions` | 359 |
| GET | `/api/sessions/search` | 471 |
| POST | `/api/sessions/bulk-delete` | 674 |
| POST | `/api/sessions/import` | 713 |
| GET | `/api/sessions/empty/count` | 732 |
| DELETE | `/api/sessions/empty` | 740 |
| GET | `/api/sessions/stats` | 766 |
| GET | `/api/sessions/{session_id}` | 790 |
| GET | `/api/sessions/{session_id}/mutation-snapshot` | 839 |
| GET | `/api/sessions/{session_id}/latest-descendant` | 860 |
| GET | `/api/sessions/{session_id}/messages` | 1069 |
| GET | `/api/sessions/{session_id}/timeline` | 1160 |
| GET | `/api/sessions/{session_id}/messages/around` | 1185 |
| GET | `/api/sessions/{session_id}/messages/{message_id}` | 1212 |
| DELETE | `/api/sessions/{session_id}` | 1249 |
| POST | `/api/sessions/owner-backfill` | 1294 |
| PATCH | `/api/sessions/{session_id}` | 1330 |
| GET | `/api/sessions/{session_id}/export` | 1349 |
| POST | `/api/sessions/prune` | 1384 |

### `hermes-agent/hermes_cli/web_routers/shared_metrics.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/shared-metrics/consent` | 34 |
| PUT | `/api/shared-metrics/consent` | 39 |

### `hermes-agent/hermes_cli/web_routers/skills.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/skills` | 389 |
| PUT | `/api/skills/lock` | 556 |
| PUT | `/api/skills/toggle` | 578 |
| GET | `/api/skills/content` | 610 |
| POST | `/api/skills` | 629 |
| PUT | `/api/skills/content` | 644 |

### `hermes-agent/hermes_cli/web_routers/status.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/ssh/ownership` | 151 |
| GET | `/api/health` | 161 |
| GET | `/api/host/identity` | 175 |
| GET | `/api/health/idle` | 204 |
| POST | `/api/health/retirement` | 214 |
| GET | `/api/status` | 587 |
| GET | `/api/system/stats` | 760 |
| GET | `/api/curator` | 820 |
| PUT | `/api/curator/paused` | 840 |
| POST | `/api/curator/run` | 859 |
| GET | `/api/learning/graph` | 868 |
| GET | `/api/learning/node` | 895 |
| DELETE | `/api/learning/node` | 902 |
| PUT | `/api/learning/node` | 913 |
| GET | `/api/portal` | 924 |
| POST | `/api/ops/prompt-size` | 974 |
| POST | `/api/ops/dump` | 979 |
| POST | `/api/ops/config-migrate` | 984 |
| POST | `/api/ops/debug-share` | 989 |

### `hermes-agent/hermes_cli/web_routers/tools.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/tools/toolsets` | 237 |
| PUT | `/api/tools/toolsets/{name}` | 287 |
| GET | `/api/tools/toolsets/{name}/config` | 352 |
| GET | `/api/tools/toolsets/{name}/models` | 463 |
| PUT | `/api/tools/toolsets/{name}/model` | 510 |
| PUT | `/api/tools/toolsets/{name}/provider` | 543 |
| PUT | `/api/tools/toolsets/{name}/env` | 644 |
| POST | `/api/tools/toolsets/{name}/post-setup` | 690 |
| GET | `/api/tools/terminal/backends` | 714 |
| PUT | `/api/tools/terminal/backend` | 741 |
| GET | `/api/tools/browser/real-profile` | 766 |
| GET | `/api/tools/computer-use/status` | 782 |
| POST | `/api/tools/computer-use/permissions/grant` | 791 |

### `hermes-agent/hermes_cli/web_routers/transfer.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/ops/backup/chunk` | 87 |
| POST | `/api/ops/transfer/chunk` | 130 |
| POST | `/api/ops/transfer/restore` | 161 |
| POST | `/api/ops/transfer/pack` | 212 |
| POST | `/api/ops/transfer/pack/discard` | 233 |
| GET | `/api/ops/transfer/profiles` | 252 |
| POST | `/api/ops/transfer/profiles` | 296 |
| GET | `/api/ops/transfer/profiles/status` | 343 |
| POST | `/api/ops/transfer/profiles/undo` | 350 |

### `hermes-agent/hermes_cli/web_routers/ui_preferences.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/ui-preferences` | 32 |
| PATCH | `/api/ui-preferences` | 40 |

### `hermes-agent/hermes_cli/web_routers/uploads.py`

| 方法 | 路径 | 行 |
|---|---|---|
| POST | `/api/chat/file-upload` | 22 |

### `hermes-agent/hermes_cli/web_routers/webapp.py`

| 方法 | 路径 | 行 |
|---|---|---|
| WEBSOCKET | `/api/host-terminal` | 44 |
| POST | `/api/webapp/window-ticket` | 135 |
| POST | `/api/webapp/experiments/evaluate` | 259 |
| POST | `/api/webapp/socket-ticket` | 359 |
| POST | `/webapp/window-session` | 409 |
| GET | `/webapp/launch` | 494 |
| GET | `/webapp/window` | 562 |

### `hermes-agent/hermes_cli/web_routers/webapp_access.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/api/webapp-access/status` | 172 |
| POST | `/api/webapp-access/start` | 198 |
| POST | `/api/webapp-access/stop` | 238 |
| POST | `/api/webapp-access/restart` | 252 |

### `hermes-agent/hermes_cli/dashboard_auth/routes.py`

| 方法 | 路径 | 行 |
|---|---|---|
| GET | `/login` | 282 |
| GET | `/api/auth/providers` | 292 |
| GET | `/auth/login` | 312 |
| GET | `/auth/native/authorize` | 392 |
| GET | `/auth/callback` | 468 |
| POST | `/auth/password-login` | 580 |
| POST | `/auth/logout` | 631 |
| GET | `/api/auth/me` | 667 |
| POST | `/api/auth/ws-ticket` | 699 |
| POST | `/auth/native/token` | 721 |
| POST | `/auth/native/logout` | 743 |
| POST | `/auth/native/refresh` | 761 |

## 2. 移动连接器 Dashboard 路由（hermes-mobile-app-connector）

### `hermes-official-plugins/hermes-mobile-app-connector/dashboard/device_api.py`

| 方法 | 路径（挂载前缀 /api/plugins/hermes-mobile-app-connector） | 行 |
|---|---|---|
| GET | `/setup` | 113 |
| PUT | `/devices/{device_id}` | 118 |
| POST | `/devices/{device_id}/pending` | 125 |
| POST | `/devices/{device_id}/results/{request_id}` | 135 |
| GET | `/requests/{request_id}` | 145 |

### `hermes-official-plugins/hermes-mobile-app-connector/dashboard/pair_api.py`

| 方法 | 路径（挂载前缀 /api/plugins/hermes-mobile-app-connector） | 行 |
|---|---|---|
| GET | `/pair` | 193 |
| POST | `/pair` | 198 |
| DELETE | `/pair` | 223 |

### `hermes-official-plugins/hermes-mobile-app-connector/dashboard/push_api.py`

| 方法 | 路径（挂载前缀 /api/plugins/hermes-mobile-app-connector） | 行 |
|---|---|---|
| GET | `/sessions/silent` | 156 |

## 3. Gateway WebSocket / JSON-RPC 方法（OpenRPC 快照）

- OpenRPC `info.version`: 1；methods: 275；x-canonical-methods: 63

### 3.1 canonical `hermes-gateway-v1` 方法

`a2a.forward`, `approval.respond`, `bot_relay.cancel`, `bot_relay.deliver`, `bot_relay.settle`, `clarify.lock`, `clarify.respond`, `client.hello`, `command.observe`, `config.get`, `config.set`, `cron.cancel`, `cron.recover`, `cron.status`, `cron.submit`, `groups.approve`, `groups.attachment.download`, `groups.attachment.upload`, `groups.create`, `groups.discard`, `groups.list_all`, `groups.peer.invite`, `groups.peer.register`, `groups.peer.revoke`, `groups.retry`, `image.attach_bytes`, `inbox.list`, `inbox.read`, `kanban.run`, `profiles.list`, `prompt.cancel`, `prompt.history.add`, `prompt.history.list`, `prompt.receipt`, `prompt.recheck_detached_hold`, `prompt.replace_queued`, `prompt.resolve_unknown`, `prompt.resume_queue`, `prompt.steer_queued`, `prompt.submit`, `rollback.session_diff`, `runtime.describe`, `session.account_usage`, `session.automation`, `session.create`, `session.detach`, `session.events.since`, `session.export`, `session.info`, `session.interrupt`, `session.list`, `session.mutate`, `session.prune`, `session.redirect`, `session.resume`, `session.stats`, `session.steer`, `session.transcript`, `session.worktrees`, `shell.exec`, `worker.adopt`, `worker.persist`, `worker.register`


### 3.2 全部 OpenRPC 方法名

`agents.list`, `approval.pending`, `approval.received`, `approval.respond`, `approval.save_rule`, `billing.auto_reload`, `billing.charge`, `billing.charge_status`, `billing.keep_going_on_credits`, `billing.state`, `billing.step_up`, `bot_delivery.list`, `bot_relay.deliver`, `bot_relay.outbox.drain`, `bot_relay.reply`, `bot_relay.roster.sync`, `browser.manage`, `clarify.lock`, `cli.exec`, `client.activity`, `client.capabilities`, `clipboard.paste`, `command.dispatch`, `command.resolve`, `commands.catalog`, `complete.path`, `complete.slash`, `config.get`, `config.set`, `config.show`, `connection.respond`, `connectors.accounts`, `connectors.accounts.remove`, `connectors.accounts.rename`, `connectors.catalog`, `connectors.connect`, `connectors.list`, `connectors.operation.status`, `connectors.operation.wake`, `connectors.policy.get`, `connectors.policy.set`, `connectors.tools`, `cron.manage`, `delegation.pause`, `delegation.status`, `diagnostics.share_nous`, `display.install`, `display.lease.acquire`, `display.lease.release`, `display.observe`, `display.start`, `display.status`, `display.stop`, `display.switchSandboxImage`, `display.thumbnail`, `file.attach`, `free_tier.ack_notice`, `free_tier.challenge_result`, `free_tier.claim_nudge`, `free_tier.provision`, `free_tier.status`, `gateway.capabilities`, `groups.approve`, `groups.attachment.download`, `groups.attachment.upload`, `groups.capabilities`, `groups.context`, `groups.continue`, `groups.create`, `groups.demote`, `groups.disband`, `groups.discard`, `groups.list`, `groups.list_all`, `groups.log`, `groups.members.update`, `groups.peer.invite`, `groups.peer.register`, `groups.peer.revoke`, `groups.promote`, `groups.rename`, `groups.replica_state`, `groups.replicate`, `groups.retry`, `groups.send`, `groups.state`, `groups.stop`, `handoff.fail`, `handoff.request`, `handoff.state`, `i18n.catalog`, `i18n.languages`, `image.attach`, `image.attach_bytes`, `image.detach`, `image.generate`, `image.render`, `input.detect_drop`, `insights.get`, `learning.delete`, `learning.detail`, `learning.edit`, `learning.frames`, `llm.oneshot`, `machine.facts`, `mcp.catalog`, `mcp.servers.add`, `mcp.servers.list`, `mcp.servers.oauth.callback`, `mcp.servers.oauth.cancel`, `mcp.servers.oauth.poll`, `mcp.servers.oauth.start`, `mcp.servers.remove`, `mcp.servers.set_api_key`, `mcp.servers.status`, `mcp.servers.test`, `media.attach`, `media.attach_bytes`, `message.react`, `model.disconnect`, `model.options`, `model.save_key`, `onboarding.set_run`, `onboarding.skip`, `onboarding.start`, `onboarding.state`, `paste.collapse`, `pdf.attach`, `pet.cancel`, `pet.cells`, `pet.disable`, `pet.export`, `pet.gallery`, `pet.generate`, `pet.generate.status`, `pet.hatch`, `pet.info`, `pet.info.meta`, `pet.remove`, `pet.rename`, `pet.scale`, `pet.select`, `pet.thumb`, `ping`, `plugins.catalog.lookup`, `plugins.list`, `plugins.manage`, `preview.restart`, `process.kill`, `process.list`, `process.stop`, `profiles.configure`, `profiles.create`, `profiles.describe`, `profiles.get_asset`, `profiles.list`, `profiles.set_asset`, `project.facts`, `projects.add_folder`, `projects.archive`, `projects.create`, `projects.delete`, `projects.discover_repos`, `projects.for_cwd`, `projects.get`, `projects.list`, `projects.project_sessions`, `projects.record_repos`, `projects.remove_folder`, `projects.set_active`, `projects.set_agents`, `projects.set_primary`, `projects.tree`, `projects.update`, `prompt.background`, `prompt.btw`, `prompt.submit`, `provider.auth.refresh`, `provider.auth.status`, `reload.env`, `reload.mcp`, `request.answer`, `rollback.diff`, `rollback.list`, `rollback.restore`, `session.activate`, `session.active_list`, `session.archive`, `session.branch`, `session.branch_stored`, `session.branch_whole`, `session.close`, `session.compress`, `session.context_breakdown`, `session.control`, `session.control.read`, `session.create`, `session.cwd.set`, `session.delete`, `session.events.since`, `session.events.stats`, `session.foreign.import`, `session.foreign.list`, `session.foreign.preview`, `session.history`, `session.interrupt`, `session.list`, `session.most_recent`, `session.redirect`, `session.resume`, `session.save`, `session.set_hidden`, `session.status`, `session.steer`, `session.title`, `session.undo`, `session.usage`, `session.workspace.move`, `setup.runtime_check`, `setup.status`, `shared_metrics.desktop_connections`, `shared_metrics.desktop_daily`, `shared_metrics.desktop_dislike`, `shared_metrics.desktop_feature_use`, `shared_metrics.desktop_friction`, `shared_metrics.desktop_long_frames`, `shared_metrics.desktop_onboarding`, `shared_metrics.set`, `shared_metrics.slash_command`, `shared_metrics.startup_latency`, `shared_metrics.status`, `shared_metrics.update_run`, `shell.exec`, `skills.manage`, `skills.reload`, `slash.exec`, `spawn_tree.list`, `spawn_tree.load`, `spawn_tree.save`, `subagent.interrupt`, `subagent.list`, `subagent.roster`, `subagent.steer`, `subagent.tail`, `subscription.change`, `subscription.preview`, `subscription.resume`, `subscription.state`, `subscription.upgrade`, `system.battery`, `terminal.resize`, `tools.configure`, `tools.list`, `tools.show`, `toolsets.list`, `usage.bars`, `vault.add`, `vault.list`, `vault.lock`, `vault.preview.fill`, `vault.remove`, `vault.source.set`, `vault.sources`, `vault.unlock`, `vault.update`, `verification.status`, `voice.record`, `voice.toggle`, `voice.tts`, `wake.feed`, `wake.pause`, `wake.resume`, `wake.start`, `wake.status`, `wake.stop`

## 4. Server→Client 请求（OpenRPC x-server-requests）

| 方法 | 说明 |
|---|---|
| `approval` | A dangerous command, or a sandbox's folder or site request, awaits the user's decision. |
| `clarify` | The clarify tool: ask the user 1-5 questions. |
| `device.authorize` | Ask (or, with Always allow, grant at once) before a tool call acts on the user's computer. |
| `device.cancel` | Kill a running device.exec (its whole process tree). |
| `device.exec` | Run one shell script on the user's computer under a grant device.authorize minted. |
| `device.release` | Drop a once-grant when its tool call ends. |
| `display.install.sudo` | Masked sudo password for the Bot Screen package install; app-level (empty session). |
| `plugin.request` | A plugin's Python half asks the desktop half of the same plugin (ctx.onRequest). |
| `preview.act` | Click / type / scroll / annotate inside the in-app browser preview. |
| `preview.read` | Read the in-app browser preview's text (JSON text answer). |
| `secret` | Masked value for a named env var (skills / setup flows). |
| `setup_beat` | The onboarding chat's card for one beat; blocks setup_beat until answered (300 s). |
| `sudo` | Masked sudo password for the terminal tool. |
| `terminal.read` | Read the visible in-app terminal buffer (JSON text answer). |
| `theme.apply` | Apply set_theme values in the window showing the session (JSON text answer). |
| `theme.pick` | Show an accent or layout picker card in the chat and wait for the pick. |
| `tour` | Drive a guided tour highlight in the desktop renderer. |
| `vault.code` | A one-time / 2FA code the user reads from their device. |
| `vault.save_login` | Save a login for a site the agent is about to fill; the answer is JSON {identifier, password}. |
| `vault.unlock_prompt` | Master password to unlock an external password manager for this session. |
| `window.read` | Enumerate the native window below the app (JSON text answer). |

## 5. 通知/事件（OpenRPC x-notifications，params.type）

| 事件 type | 说明 |
|---|---|
| `agent.print` | A status line the agent printed during a local viewer's turn. |
| `agent.terminal.output` | Output chunk from an agent-owned background process. |
| `approval.cancelled` | Pending gateway approvals were dropped by interrupt/reap/teardown; the wait resolved as deny (not a user refusal). |
| `background.complete` | A /background side agent finished. |
| `billing.step_up.verification` | Device-flow URL + code for the billing scope step-up; the client opens the browser. |
| `bot_relay.outbox.pending` | A bot-relay outbox envelope is queued; drain it. |
| `browser.progress` | Browser (CDP) connect / install progress line. |
| `btw.complete` | A /btw side question was answered. |
| `connection.request` | A connection operation opened on this session; the desktop renders its card. |
| `connection.update` | One transition or the settlement of an open connection operation. |
| `cron.changed` | cron/jobs.json moved; refetch the cron list. |
| `display.install.done` | The install ended (0 ok, -1 cancelled, -2 no sudo: the command to run by hand was streamed). |
| `display.install.log` | One line of package-manager output. |
| `display.lease` | The takeover lease changed hands; every client repaints. |
| `display.status` | This profile's screen started or stopped (also for transitions made outside hermes serve). |
| `error` | A session-level failure outside a turn (agent init, model switch, compression, resume). |
| `free_tier.challenge` | The account service wants a browser challenge cleared before the free-tier token exchange (broadcast); the desktop loads ``url`` in a hidden window. |
| `gateway.ready` | First frame of a connection: the resolved skin, the change-event capability and the replay epoch. |
| `groups.changed` | A Group Chat log, task or live status moved; an open room re-reads its log delta and groups.state. |
| `message.complete` | The turn ended: final text, usage and outcome. |
| `message.delta` | One streamed chunk of the assistant reply (null text: segment boundary). |
| `message.interim` | Interim assistant commentary (text beside tool calls) sealed as its own segment. |
| `message.reaction` | The agent reacted to a message; paint it live. |
| `message.start` | A turn began streaming; carries either an automation card or public human prompt fields for peer viewers. |
| `moa.aggregating` | The MoA aggregator started. |
| `moa.phase` | MoA phase transition (currently only ``aggregator``). |
| `moa.progress` | MoA reference fan-out progress (n/total). |
| `moa.reference` | One MoA reference model's output. |
| `model_catalog.changed` | A profile's cached model catalog manifest was replaced; an open model picker re-reads model.options. |
| `notice` | Informational one-liner for the session (capabilities refreshed). |
| `notification.clear` | Withdraw the notice with this key. |
| `notification.show` | Show / replace a keyed out-of-band notice (toast or status bar). |
| `onboarding.ended` | A first-run onboarding run ended; sent to every connected window. |
| `pairing.changed` | Pairing state moved; refetch pairing. |
| `pane.reveal` | Focus / reveal a named desktop pane. |
| `pet.changed` | The active pet / its spritesheet changed (watcher). |
| `pet.generate.progress` | Pet base-draft generation progress. |
| `pet.hatch.progress` | Pet hatch (row drawing) progress. |
| `platforms.changed` | gateway_state.json moved; refetch platform status. |
| `plugin.card` | A plugin posted a card into the session (a note, no model turn). |
| `preview.close` | Close the preview pane or one tab. |
| `preview.open` | Open a URL / file in the desktop preview pane. |
| `preview.restart.complete` | The hidden preview-restart agent finished. |
| `preview.restart.progress` | Progress line from the preview-restart agent. |
| `projects.changed` | projects.db moved; names affected profile(s) (empty {} = legacy full refresh). |
| `prompt.suggestion` | Ghost text for an empty composer after a finished turn; accepting it fills the draft, never sends. |
| `provider.auth.changed` | An OAuth provider's auth health changed (stale, refreshing, or restored to healthy). |
| `reaction` | Affection reaction detected in the user's message (hearts etc.). |
| `reasoning.available` | A completed reasoning block (non-streaming providers). |
| `reasoning.delta` | One streamed chunk of the model's reasoning. |
| `request.cancel` | The backend withdrew an open server→client request; clear the matching card only. |
| `review.summary` | Background review of the last turn finished. |
| `session.control.update` | Persisted goal / loop / heartbeat state changed. |
| `session.info` | Live session settings snapshot (``server._session_info``); also the ``info`` of create/resume/activate. |
| `session.reclaimed` | The backend reclaimed a live session out from under its clients. |
| `session.resume_progress` | Deferred resume hydration progress. |
| `session.title` | Auto-titling renamed the session (``session_id`` is the stored key). |
| `session.usage` | Mid-turn usage tick; message.complete carries the authoritative final usage. |
| `sessions.changed` | state.db moved; names affected profile(s) and changed chat ids (empty {} = legacy full refresh). |
| `setup.ready` | The free-tier bootstrap finished (broadcast); the desktop's setup gate reads the record. |
| `skills.changed` | A skill root moved (installed/removed elsewhere); refetch commands.catalog from the gateway. |
| `skin.changed` | The active skin moved (name switch or live colour edit); repaint from this palette. |
| `status.update` | Transient status line (kind: status, lifecycle, compacting, goal, loop, heartbeat, process, …). |
| `subagent.complete` | A child finished (status + observability rollup). |
| `subagent.progress` | Batched tool-name progress from a child. |
| `subagent.spawn_requested` | delegate_task accepted a child goal (before the child starts). |
| `subagent.start` | A delegated child started running. |
| `subagent.thinking` | A child's reasoning chunk. |
| `subagent.tool` | A child called a tool. |
| `terminal.close` | An agent-owned background process closed. |
| `thinking.delta` | Legacy thinking-text chunk (thinking_callback). |
| `tip.show` | Point at a desktop element with a one-line tip bubble. |
| `todo.updated` | Full todo snapshot after a todo tool ran. |
| `tool.complete` | A tool call finished: parsed result, summary, optional diff / todo snapshot. |
| `tool.generating` | The model is emitting a tool call's arguments. |
| `tool.output_risk` | Tool output was classified as risky (prompt-injection / secret findings). |
| `tool.progress` | Live progress of a running tool call (MCP notifications/progress). |
| `tool.start` | A tool call began (stable id + full args). |
| `voice.interrupted` | Barge-in: the spoken interjection interrupted the turn; no payload. |
| `voice.partial` | Live STT text so far while the user is still speaking. |
| `voice.status` | Voice recorder state changed. |
| `voice.transcript` | A voice capture produced text (or a stop phrase / silence limit). |
| `wake.detected` | A wake phrase fired. |

## 6. 生产 REST 路由（API server，`/v1/*` + `/api/sessions/*`）

见 `upstream/hermes-agent/apps/docs/content/en/user-guide/features/api-server.md` §Endpoints / Runs API / Sessions API；默认端口脚本核对 `gateway/platforms/api_server.py`。
