"""Hermes gateway protocol fixture (WS ``/api/ws`` + REST ``/api/*``), stdlib only.

Package layout:

* :mod:`hermes_gateway_fixture.server` — :class:`GatewaySimulator` (protocol + REST + scenarios)
* :mod:`hermes_gateway_fixture.scenarios` — deterministic scenario matrix
* :mod:`hermes_gateway_fixture.client` — reference HTTP + WebSocket JSON-RPC client
* :mod:`hermes_gateway_fixture.wsproto` — minimal RFC 6455 transport
* :mod:`hermes_gateway_fixture.cli` — ``serve`` / ``scenarios`` / ``version`` entry point
"""

from __future__ import annotations

__version__ = "1.0.0"

from .client import FixtureClient, HttpResponse, RpcError, http_request  # noqa: E402
from .scenarios import ScenarioConfig, get_scenario, list_scenarios  # noqa: E402
from .server import GatewaySimulator  # noqa: E402

__all__ = [
    "__version__",
    "FixtureClient",
    "GatewaySimulator",
    "HttpResponse",
    "RpcError",
    "ScenarioConfig",
    "get_scenario",
    "http_request",
    "list_scenarios",
]
