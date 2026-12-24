"""Command line entry point for the Hermes gateway fixture."""

from __future__ import annotations

import argparse
import asyncio
import os
import signal
import sys
from typing import Any

from . import __version__
from .scenarios import SCENARIOS, get_scenario, list_scenarios, load_scenario_file
from .server import GatewaySimulator

DEFAULT_TOKEN = "fixture-token"


def _resolve_token(args: argparse.Namespace) -> str:
    if args.token is not None:
        return args.token
    env_name = args.token_env
    if env_name:
        value = os.environ.get(env_name)
        if value:
            return value
    if args.token_file:
        try:
            with open(args.token_file, "r", encoding="utf-8") as handle:
                value = handle.read().strip()
        except OSError as exc:
            raise SystemExit("cannot read token file %s: %s" % (args.token_file, exc.strerror))
        if not value:
            raise SystemExit("token file %s is empty" % args.token_file)
        return value
    return DEFAULT_TOKEN


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="gateway_fixture.py",
        description="Deterministic Hermes gateway simulator (WS /api/ws + REST /api/*). Stdlib only.",
    )
    parser.add_argument("--version", action="version", version="hermes-gateway-fixture " + __version__)
    sub = parser.add_subparsers(dest="command")

    serve = sub.add_parser("serve", help="run the simulator (default command)")
    serve.add_argument("--host", default="127.0.0.1", help="bind address (default loopback 127.0.0.1)")
    serve.add_argument("--port", type=int, default=19501, help="bind port (default 19501; avoids 19419)")
    serve.add_argument("--scenario", default=None, help="scenario name (default normal)")
    serve.add_argument("--scenario-file", default=None, help="JSON file with custom scenario definitions/overrides")
    serve.add_argument(
        "--token",
        default=None,
        help="static bearer/token value (fixture-only; prefer --token-env or --token-file)",
    )
    serve.add_argument(
        "--token-env",
        default="HERMES_FIXTURE_TOKEN",
        help="environment variable holding the token (default HERMES_FIXTURE_TOKEN)",
    )
    serve.add_argument("--token-file", default=None, help="file holding the token (never echoed or logged)")
    serve.add_argument("--no-auth", action="store_true", help="disable token/ticket auth (fixture debugging only)")
    serve.add_argument("--no-control", action="store_true", help="disable /__fixture/* control endpoints")

    sub.add_parser("scenarios", help="list built-in scenarios")
    sub.add_parser("version", help="print the fixture version")
    return parser


def _print_scenarios() -> None:
    configs = list_scenarios()
    width = max(len(name) for name in configs)
    for name in sorted(configs):
        print("%-*s  %s" % (width, name, configs[name].description))


async def _serve(args: argparse.Namespace) -> int:
    scenario_name = args.scenario
    file_default: str | None = None
    if args.scenario_file:
        try:
            loaded = load_scenario_file(args.scenario_file)
        except (OSError, ValueError) as exc:
            print("error: scenario file: %s" % exc, file=sys.stderr)
            return 2
        file_default = loaded.get("default")
    if scenario_name is None:
        scenario_name = file_default or "normal"
    try:
        get_scenario(scenario_name)
    except ValueError as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 2
    token = _resolve_token(args)
    auth_required = not args.no_auth
    simulator = GatewaySimulator(
        host=args.host,
        port=args.port,
        token=token if auth_required else (token or DEFAULT_TOKEN),
        auth_required=auth_required,
        scenario=scenario_name,
        control_enabled=not args.no_control,
    )
    await simulator.start()

    stop_event = asyncio.Event()

    def _request_stop(*_args: Any) -> None:
        stop_event.set()

    loop = asyncio.get_running_loop()
    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            loop.add_signal_handler(sig, _request_stop)
        except (NotImplementedError, RuntimeError, ValueError):
            pass
    print(
        "hermes-gateway-fixture listening on http://%s:%d/api/ws (scenario=%s, auth=%s, control=%s)"
        % (
            simulator.host,
            simulator.port,
            simulator.scenario.name,
            "required" if auth_required else "disabled",
            "on" if simulator.control_enabled else "off",
        ),
        flush=True,
    )
    try:
        await stop_event.wait()
    finally:
        await simulator.stop()
    return 0


def main(argv: list[str] | None = None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    parser = _build_parser()
    if not argv:
        argv = ["serve"]
    elif argv[0] not in ("serve", "scenarios", "version", "-h", "--help", "--version"):
        # Convenience: ``gateway_fixture.py --port 19501`` means ``serve --port 19501``.
        argv = ["serve"] + argv
    args = parser.parse_args(argv)
    if args.command == "scenarios":
        _print_scenarios()
        return 0
    if args.command == "version":
        print("hermes-gateway-fixture " + __version__)
        return 0
    try:
        return asyncio.run(_serve(args))
    except KeyboardInterrupt:
        return 0
    except OSError as exc:
        print("error: cannot bind %s:%s: %s" % (args.host, args.port, exc), file=sys.stderr)
        return 1


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
