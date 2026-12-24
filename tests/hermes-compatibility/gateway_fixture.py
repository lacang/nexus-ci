#!/usr/bin/env python3
"""Launcher for the Hermes gateway protocol fixture.

Usage::

    python3 tests/hermes-compatibility/gateway_fixture.py serve --port 19501 --scenario normal
    python3 tests/hermes-compatibility/gateway_fixture.py scenarios
    python3 tests/hermes-compatibility/gateway_fixture.py version

The simulator is stdlib-only (Python 3.8+). It binds loopback by default and never contacts
a real Hermes gateway. Token lookup: ``--token`` > ``$HERMES_FIXTURE_TOKEN`` > ``--token-file``
> built-in fixture default. The token is never printed or written to the log.
"""

from __future__ import annotations

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from hermes_gateway_fixture.cli import main  # noqa: E402

if __name__ == "__main__":
    raise SystemExit(main())
