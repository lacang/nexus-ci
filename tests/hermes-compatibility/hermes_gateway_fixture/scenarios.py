"""Deterministic scenario matrix for the Hermes gateway fixture.

A scenario is a plain dataclass describing how a turn streams, whether a tool call fails
or waits for approval/clarify, how large the replay ring is, and whether the server drops
connections mid-turn. Scenarios can be selected at startup (``--scenario``), loaded from a
JSON file (``--scenario-file``) or switched at runtime through ``POST /__fixture/scenario``.
"""

from __future__ import annotations

import json
from dataclasses import dataclass, field, fields
from pathlib import Path
from typing import Any

APPROVAL_MODES = ("none", "hold", "timeout", "cancel")
CLARIFY_MODES = ("none", "hold", "timeout", "cancel")


@dataclass
class ScenarioConfig:
    name: str = "normal"
    description: str = ""
    reply_text: str = "你好，我是 Nexus Hermes 协议夹具。"

    # Streaming shape
    chunk_size: int = 4
    chunk_delay_ms: int = 0
    start_delay_ms: int = 0

    # Tools / approvals / clarify
    tool_use: bool = False
    tool_fail: bool = False
    tool_name: str = "terminal"
    tool_command: str = "rm -rf build"
    approval_mode: str = "none"
    approval_timeout_ms: int = 300000
    approval_cancel_ms: int = 200
    clarify_mode: str = "none"
    clarify_timeout_ms: int = 300000
    clarify_cancel_ms: int = 200
    clarify_questions: list[dict[str, Any]] = field(
        default_factory=lambda: [
            {
                "qid": "q1",
                "question": "选择部署环境",
                "choices": ["staging", "production"],
                "multi_select": False,
            }
        ]
    )

    # Replay / reconnect
    replay_limit: int = 512
    disconnect_after_events: int = 0
    disconnect_code: int = 1011
    disconnect_reason: str = "fixture: simulated server restart"
    bump_epoch_on_disconnect: bool = True

    # Handshake / REST compatibility
    resumed_handshake: bool = True
    client_upgrade_required: bool = False

    # Side agents
    background_delay_ms: int = 50

    _INT_FIELDS = (
        "chunk_size",
        "chunk_delay_ms",
        "start_delay_ms",
        "approval_timeout_ms",
        "approval_cancel_ms",
        "clarify_timeout_ms",
        "clarify_cancel_ms",
        "replay_limit",
        "disconnect_after_events",
        "disconnect_code",
        "background_delay_ms",
    )
    _BOOL_FIELDS = (
        "tool_use",
        "tool_fail",
        "bump_epoch_on_disconnect",
        "resumed_handshake",
        "client_upgrade_required",
    )
    _STR_FIELDS = (
        "description",
        "reply_text",
        "tool_name",
        "tool_command",
        "approval_mode",
        "clarify_mode",
        "disconnect_reason",
    )

    def __post_init__(self) -> None:
        self.validate()

    def validate(self) -> None:
        for name in self._INT_FIELDS:
            value = getattr(self, name)
            if isinstance(value, bool) or not isinstance(value, int):
                raise ValueError("%s must be an integer" % name)
            if value < 0:
                raise ValueError("%s must be >= 0" % name)
        if self.chunk_size <= 0:
            raise ValueError("chunk_size must be >= 1")
        if self.replay_limit <= 0:
            raise ValueError("replay_limit must be >= 1")
        if self.approval_mode not in APPROVAL_MODES:
            raise ValueError("approval_mode must be one of %s" % (APPROVAL_MODES,))
        if self.clarify_mode not in CLARIFY_MODES:
            raise ValueError("clarify_mode must be one of %s" % (CLARIFY_MODES,))
        for name in self._BOOL_FIELDS:
            if not isinstance(getattr(self, name), bool):
                raise ValueError("%s must be a boolean" % name)
        for name in self._STR_FIELDS:
            if not isinstance(getattr(self, name), str):
                raise ValueError("%s must be a string" % name)
        if not isinstance(self.name, str) or not self.name:
            raise ValueError("name must be a non-empty string")
        if not isinstance(self.clarify_questions, list) or not self.clarify_questions:
            raise ValueError("clarify_questions must be a non-empty list")
        for question in self.clarify_questions:
            if not isinstance(question, dict) or "qid" not in question or "question" not in question:
                raise ValueError("each clarify question needs qid and question")
        if self.approval_timeout_ms <= 0 or self.clarify_timeout_ms <= 0:
            raise ValueError("timeout_ms values must be > 0")

    def to_dict(self) -> dict[str, Any]:
        data: dict[str, Any] = {}
        for item in fields(self):
            data[item.name] = getattr(self, item.name)
        return data

    def copy(self, **changes: Any) -> "ScenarioConfig":
        data = self.to_dict()
        data.update(changes)
        return ScenarioConfig(**data)

    @classmethod
    def from_dict(cls, name: str, data: dict[str, Any]) -> "ScenarioConfig":
        allowed = {item.name for item in fields(cls)} - {"name"}
        unknown = set(data) - allowed
        if unknown:
            raise ValueError("unknown scenario option(s): %s" % ", ".join(sorted(unknown)))
        config = cls(name=name, **data)
        return config


def _base_descriptions() -> dict[str, str]:
    return {
        "normal": "默认：分片立即送达，无工具/审批，正常完成一轮对话。",
        "slow_stream": "慢流：小分片 + 明显间隔，用于流式 UI、取消、引导和重连测试。",
        "long_output": "长输出：约 2000 字符、26 个分片，用于滚动/截断/性能测试。",
        "tool_failure": "工具失败：tool.start → tool.complete(ok=false/error) → 正常文本收尾。",
        "approval_hold": "审批保持：工具调用停在 approval 服务端请求，直到客户端回答或超时。",
        "approval_timeout": "审批超时：300ms 后发 request.cancel + approval.cancelled，turn 以 interrupted 结束。",
        "approval_cancel": "审批取消：150ms 后以 reason=cancelled 撤回审批卡（非用户拒绝）。",
        "clarify_hold": "追问保持：工具调用停在 clarify 服务端请求，直到回答、锁定或超时。",
        "clarify_timeout": "追问超时：300ms 后发 request.cancel（不发 approval.cancelled）。",
        "clarify_cancel": "追问取消：150ms 后发 request.cancel，reason=cancelled。",
        "reconnect_replay": "重连回放：慢速流 + 工具事件，断开后可用 session.events.since 补齐。",
        "replay_gap": "回放缺口：事件环只保留 4 条，溢出后 events.since 要求重新拉快照。",
        "concurrent_sessions": "并发会话：较慢分片，便于两个会话/连接交错验证不串帧。",
        "server_disconnect": "服务端断开：发出 2 条事件后以 1011 关闭连接并轮换 epoch。",
        "client_upgrade_required": "REST 会话写接口强制要求 request_id/expected_revision，缺失返回 409 client_upgrade_required。",
    }


def build_scenarios() -> dict[str, ScenarioConfig]:
    descriptions = _base_descriptions()
    configs: dict[str, ScenarioConfig] = {}

    def add(name: str, **overrides: Any) -> None:
        values: dict[str, Any] = {"name": name, "description": descriptions[name]}
        values.update(overrides)
        configs[name] = ScenarioConfig(**values)

    add("normal")
    add(
        "slow_stream",
        reply_text="慢速流式输出：每个分片之间都有明显延迟。",
        chunk_size=2,
        chunk_delay_ms=60,
    )
    add(
        "long_output",
        reply_text="Hermes fixture long output: " + "0123456789" * 200,
        chunk_size=80,
        chunk_delay_ms=2,
    )
    add(
        "tool_failure",
        tool_use=True,
        tool_fail=True,
        reply_text="工具执行失败，已回退到安全路径。",
    )
    add(
        "approval_hold",
        tool_use=True,
        approval_mode="hold",
        reply_text="审批已通过，命令执行完成。",
    )
    add(
        "approval_timeout",
        tool_use=True,
        approval_mode="timeout",
        approval_timeout_ms=300,
        reply_text="",
    )
    add(
        "approval_cancel",
        tool_use=True,
        approval_mode="cancel",
        approval_cancel_ms=150,
        reply_text="",
    )
    add(
        "clarify_hold",
        tool_use=True,
        clarify_mode="hold",
        reply_text="已收到你的回答。",
    )
    add(
        "clarify_timeout",
        tool_use=True,
        clarify_mode="timeout",
        clarify_timeout_ms=300,
        reply_text="",
    )
    add(
        "clarify_cancel",
        tool_use=True,
        clarify_mode="cancel",
        clarify_cancel_ms=150,
        reply_text="",
    )
    add(
        "reconnect_replay",
        tool_use=True,
        reply_text="重连回放测试：断开后可用 session.events.since 补齐这段输出。",
        chunk_size=3,
        chunk_delay_ms=25,
        replay_limit=64,
    )
    add(
        "replay_gap",
        replay_limit=4,
        reply_text="回放环只有 4 条事件，超出后要求快照。",
        chunk_size=3,
    )
    add(
        "concurrent_sessions",
        reply_text="并发会话各自独立，输出不会串帧。",
        chunk_size=3,
        chunk_delay_ms=15,
    )
    add(
        "server_disconnect",
        disconnect_after_events=2,
        disconnect_code=1011,
        reply_text="这段输出不会送达：服务端在发送中途断开。",
        chunk_size=2,
        chunk_delay_ms=30,
    )
    add("client_upgrade_required", client_upgrade_required=True)
    return configs


SCENARIOS: dict[str, ScenarioConfig] = build_scenarios()


def get_scenario(name: str, overrides: dict[str, Any] | None = None) -> ScenarioConfig:
    if name not in SCENARIOS:
        raise ValueError("unknown scenario: %s (known: %s)" % (name, ", ".join(sorted(SCENARIOS))))
    base = SCENARIOS[name]
    if overrides:
        unknown = set(overrides) - ({item.name for item in fields(ScenarioConfig)} - {"name"})
        if unknown:
            raise ValueError("unknown scenario override(s): %s" % ", ".join(sorted(unknown)))
        return base.copy(**overrides)
    return base.copy()


def list_scenarios() -> dict[str, ScenarioConfig]:
    return {name: config.copy() for name, config in SCENARIOS.items()}


def load_scenario_file(path: str | Path) -> dict[str, Any]:
    """Load a custom scenario file.

    Accepted shapes::

        {"default_scenario": "slow_stream", "scenarios": {"custom": {"chunk_delay_ms": 120}}}

        {"name": "custom", "chunk_delay_ms": 120}          # one custom scenario, used as default

        {"chunk_delay_ms": 120}                              # overrides applied to ``normal``

    Returns ``{"default": <name>, "configs": {<name>: ScenarioConfig}}`` and registers the
    custom scenarios in the module registry (base scenarios may be overridden on purpose).
    """
    raw = json.loads(Path(path).read_text(encoding="utf-8"))
    if not isinstance(raw, dict):
        raise ValueError("scenario file must contain a JSON object")
    configs: dict[str, ScenarioConfig] = {}
    default_name: str | None = None
    if "scenarios" in raw:
        scenarios = raw["scenarios"]
        if not isinstance(scenarios, dict):
            raise ValueError("'scenarios' must be an object")
        for name, data in scenarios.items():
            if not isinstance(data, dict):
                raise ValueError("scenario %r must be an object" % name)
            configs[name] = ScenarioConfig.from_dict(name, data)
        default_name = raw.get("default_scenario") or raw.get("scenario")
    elif "name" in raw:
        name = raw["name"]
        if not isinstance(name, str) or not name:
            raise ValueError("'name' must be a non-empty string")
        data = {key: value for key, value in raw.items() if key != "name"}
        configs[name] = ScenarioConfig.from_dict(name, data)
        default_name = name
    else:
        configs["normal"] = ScenarioConfig.from_dict("normal", raw)
        default_name = "normal"
    for name, config in configs.items():
        SCENARIOS[name] = config
    return {"default": default_name, "configs": configs}


def validate_override(value: str) -> None:  # pragma: no cover - helper kept for CLI clarity
    if value not in SCENARIOS:
        raise ValueError("unknown scenario: %s" % value)
