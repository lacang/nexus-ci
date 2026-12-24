#!/usr/bin/env python3
"""Self-tests for tools/check_secrets.py (stdlib unittest)."""
from __future__ import annotations

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SCRIPT = REPO / "tools" / "check_secrets.py"


def fake_github() -> str:
    return "ghp_" + "A" * 36


def fake_sk() -> str:
    return "sk-" + "Q" * 24


def fake_aws() -> str:
    return "AKIA" + "B" * 16


def fake_jwt() -> str:
    return "eyJ" + "a" * 20 + "." + "b" * 20 + "." + "c" * 20


def fake_bearer() -> str:
    return "Bearer " + "Z" * 24


def fake_password() -> str:
    return "Correct" + "HorseBatteryStaple9"


class CheckSecretsTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def write(self, rel: str, text: str) -> Path:
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        return path

    def write_bytes(self, rel: str, data: bytes) -> Path:
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return path

    def scan(self, *args: str):
        cmd = [sys.executable, str(SCRIPT), "--root", str(self.root), "--json", *args]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        try:
            return proc.returncode, json.loads(proc.stdout), proc.stdout
        except json.JSONDecodeError:
            return proc.returncode, None, proc.stdout + proc.stderr

    def types(self, result: dict) -> set[str]:
        return {f["type"] for f in result["findings"]}

    def test_detects_tokens_and_never_prints_values(self) -> None:
        secrets = [fake_github(), fake_sk(), fake_aws(), fake_jwt(), fake_bearer(),
                   "-----BEGIN " + "RSA PRIVATE KEY-----"]
        content = "\n".join([
            "github = " + secrets[0],
            "openai = " + secrets[1],
            "aws = " + secrets[2],
            "jwt = " + secrets[3],
            "Authorization: " + secrets[4],
            secrets[5],
            "https://" + "realuser:realpass@" + "corp-mail.com/path",
        ]) + "\n"
        self.write("src/app.py", content)
        rc, result, out = self.scan()
        self.assertEqual(rc, 1, out)
        self.assertIsNotNone(result)
        self.assertIn("github_token", self.types(result))
        self.assertIn("openai_style_key", self.types(result))
        self.assertIn("aws_access_key", self.types(result))
        self.assertIn("jwt", self.types(result))
        self.assertIn("bearer_token", self.types(result))
        self.assertIn("private_key", self.types(result))
        self.assertIn("url_credentials", self.types(result))
        # Never echo matched values; only path/line/type.
        for value in secrets + ["realuser", "realpass"]:
            self.assertNotIn(value, out)
        for f in result["findings"]:
            self.assertIn("path", f)
            self.assertIn("line", f)
            self.assertIn("type", f)
            self.assertNotIn("value", f)
            self.assertNotIn("match", f)

    def test_credential_assignment_and_placeholders(self) -> None:
        self.write("src/config.py", "password = \"" + fake_password() + "\"\n")
        self.write("src/placeholders.py", "\n".join([
            "token = \"fixture-token\"",
            "password = \"definitely-wrong\"",
            "api_key = \"synthetic-key\"",
            "access_token = \"old-access-token\"",
            "refresh_token = \"refresh-secret\"",
            "session_token = \"loopback-token\"",
            "deviceTokenHeader = \"X-Hermes-Mobile-Device-Token\"",
            "token_file = \"/tmp/token\"",
            "SECRET = new_secret",
            "OPENAI_API_KEY = $OPENAI_API_KEY",
            "DEEPSEEK_API_KEY = \"OPENAI_API_KEY\"",
        ]) + "\n")
        rc, result, out = self.scan()
        self.assertEqual(rc, 1, out)
        self.assertIsNotNone(result)
        self.assertEqual([f["path"] for f in result["findings"]], ["src/config.py"])
        self.assertEqual(result["findings"][0]["type"], "credential_assignment")
        self.assertNotIn(fake_password(), out)

    def test_unquoted_env_assignment_detected(self) -> None:
        self.write("deploy.sh", "export OPENAI_API_KEY=" + ("A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6") + "\n")
        rc, result, _ = self.scan()
        self.assertEqual(rc, 1)
        self.assertIn("credential_assignment", self.types(result))

    def test_allowlist_paths_values_patterns(self) -> None:
        token = fake_github()
        self.write("src/safe.txt", token + "\n")
        self.write("src/other.txt", token + "\n")
        allowlist = self.root / "allow.json"
        allowlist.write_text(json.dumps({
            "paths": ["src/safe.txt"],
            "values": [],
            "patterns": [],
        }), encoding="utf-8")
        rc, result, _ = self.scan("--allowlist", str(allowlist))
        self.assertEqual(rc, 1)
        self.assertEqual([f["path"] for f in result["findings"]], ["src/other.txt"])

        allowlist.write_text(json.dumps({
            "values": [token],
            "patterns": ["^src/other"],
        }), encoding="utf-8")
        rc, result, _ = self.scan("--allowlist", str(allowlist))
        self.assertEqual(rc, 0, result)

        # values + path allowlist together
        allowlist.write_text(json.dumps({"values": [token]}), encoding="utf-8")
        rc, result, _ = self.scan("--allowlist", str(allowlist))
        self.assertEqual(rc, 0, result)

    def test_forbidden_files_binary_and_large_file(self) -> None:
        self.write(".env", "SAFE_PLACEHOLDER=1\n")
        self.write("secrets/deploy.p12", "binary-ish")
        self.write("releases/app.ipa", "not really an ipa")
        self.write("profiles/app.mobileprovision", "profile")
        self.write_bytes("assets/icon.png", b"\x89PNG\r\n\x1a\n\x00\x00\x00")
        self.write_bytes("assets/blob.bin", b"\x00\x01\x02\x03" * 8)
        self.write("src/large.txt", "x" * 500)
        rc, result, _ = self.scan("--max-file-bytes", "100")
        self.assertEqual(rc, 1)
        types = self.types(result)
        for expected in ("forbidden_file:env", "forbidden_file:p12", "forbidden_file:ipa",
                         "forbidden_file:mobileprovision", "large_file", "unexpected_binary"):
            self.assertIn(expected, types)
        # Normal image is allowed and under max not checked; no finding for icon.png.
        self.assertNotIn("assets/icon.png", [f["path"] for f in result["findings"]])

    def test_image_under_limit_allowed(self) -> None:
        self.write_bytes("assets/icon.png", b"\x89PNG\r\n\x1a\n\x00\x00\x00")
        rc, result, _ = self.scan()
        self.assertEqual(rc, 0, result)
        self.assertEqual(result["findings"], [])

    def test_emails_and_phones_are_warnings_only(self) -> None:
        self.write("docs/contacts.md", "\n".join([
            "联系人邮箱：" + "real.person@" + "corp-mail.com",
            "电话：" + "138" + "00138000",
            "示例：user@example.com / a@b.com / git@github.com",
        ]) + "\n")
        rc, result, out = self.scan()
        self.assertEqual(rc, 0, out)
        self.assertIsNotNone(result)
        types = self.types(result)
        self.assertIn("email_address", types)
        self.assertIn("phone_number", types)
        self.assertEqual(result["summary"]["errors"], 0)
        self.assertGreaterEqual(result["summary"]["warnings"], 2)
        self.assertNotIn("real.person", out)
        self.assertNotIn("138" + "00138000", out)

    def test_excludes_git_and_build_dirs(self) -> None:
        self.write(".git/leak.txt", fake_github() + "\n")
        self.write(".build/leak.txt", fake_sk() + "\n")
        self.write("build/leak.txt", fake_aws() + "\n")
        self.write("__pycache__/leak.txt", fake_jwt() + "\n")
        rc, result, _ = self.scan()
        self.assertEqual(rc, 0, result)
        self.assertEqual(result["files_scanned"], 0)
        self.assertEqual(result["findings"], [])

    def test_json_and_text_outputs(self) -> None:
        token = fake_sk()
        self.write("src/a.txt", token + "\n")
        rc, result, out = self.scan()
        self.assertEqual(rc, 1)
        self.assertEqual(result["exit_code"], 1)
        self.assertFalse(result["ok"])
        self.assertIn("summary", result)
        self.assertIn("files_scanned", result)
        self.assertNotIn(token, out)

        text_proc = subprocess.run(
            [sys.executable, str(SCRIPT), "--root", str(self.root)],
            capture_output=True, text=True, timeout=30,
        )
        self.assertEqual(text_proc.returncode, 1)
        self.assertIn("FAIL secrets check", text_proc.stdout)
        self.assertIn("src/a.txt", text_proc.stdout)
        self.assertNotIn(token, text_proc.stdout)

    def test_clean_root_passes(self) -> None:
        self.write("src/readme.md", "No secrets here.\n")
        rc, result, _ = self.scan()
        self.assertEqual(rc, 0, result)
        self.assertTrue(result["ok"])
        self.assertEqual(result["summary"]["errors"], 0)
        self.assertEqual(result["summary"]["warnings"], 0)
        self.assertEqual(result["files_scanned"], 1)


if __name__ == "__main__":
    unittest.main()
