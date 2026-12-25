#!/usr/bin/env python3
"""Self-tests for tools/check_localization.py (stdlib unittest)."""
from __future__ import annotations

import json
import subprocess
import sys
import tempfile
import textwrap
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SCRIPT = REPO / "tools" / "check_localization.py"


def minimal_glossary() -> dict:
    return {
        "schemaVersion": 1,
        "locale": "zh-Hans",
        "sourceLanguage": "zh-Hans",
        "terms": [
            {"en": "Hermes", "zhHans": "Hermes", "category": "UI", "keepEnglish": True, "forbidden": []},
            {"en": "Agent", "zhHans": "智能体", "category": "UI", "keepEnglish": False, "forbidden": ["代理"]},
        ],
        "keepEnglish": {
            "products": ["Hermes", "Hermes Agent", "Nous"],
            "technicalNames": ["API", "MCP", "URL"],
            "protocolFields": ["session_id"],
            "eventNames": ["working"],
            "codeIdentifiers": ["clarify"],
        },
        "forbidden": [{"term": "代理", "preferred": "智能体", "scope": "agent"}],
    }


def catalog(source_language: str, strings: dict) -> dict:
    return {"sourceLanguage": source_language, "strings": strings, "version": "1.0"}


def unit(value: str, state: str = "translated") -> dict:
    return {"stringUnit": {"state": state, "value": value}}


def loc(value: str, state: str = "translated") -> dict:
    return {"zh-Hans": unit(value, state)}


def write_file(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


class CheckLocalizationTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        write_file(self.root / "docs" / "hermes-integration" / "zh-Hans-glossary.json",
                   json.dumps(minimal_glossary(), ensure_ascii=False))

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def write_catalog(self, data: dict | str, name: str = "Localizable.xcstrings") -> Path:
        path = self.root / "ios" / "App" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(data, str):
            path.write_text(data, encoding="utf-8")
        else:
            path.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
        return path

    def write_swift(self, text: str, name: str = "View.swift") -> Path:
        path = self.root / "ios" / "App" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(textwrap.dedent(text), encoding="utf-8")
        return path

    def run_checker(self, *args: str) -> tuple[int, dict | str]:
        cmd = [sys.executable, str(SCRIPT), "--root", str(self.root), *args]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        if "--format" in args or "--json" in args:
            try:
                return proc.returncode, json.loads(proc.stdout)
            except json.JSONDecodeError:
                return proc.returncode, proc.stdout + proc.stderr
        return proc.returncode, proc.stdout + proc.stderr

    # ---- pass / coverage -------------------------------------------------
    def test_pass_and_100_percent_coverage(self) -> None:
        self.write_catalog(catalog("zh-Hans", {
            "nav.chat": {"localizations": loc("对话")},
            "common.retry": {"localizations": loc("重试")},
        }))
        self.write_swift('''
        import SwiftUI
        struct V: View {
            var body: some View {
                Text("nav.chat")
                Button("common.retry") {}
                Text("Hermes")
            }
        }
        ''')
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 0, out)
        self.assertTrue(out["ok"])
        self.assertEqual(out["coverage"]["total"], 2)
        self.assertEqual(out["coverage"]["translated"], 2)
        self.assertEqual(out["coverage"]["missing"], 0)
        self.assertEqual(out["coverage"]["percent"], 100.0)
        self.assertEqual(out["coverage"]["hardcoded"], 0)
        self.assertEqual(out["coverage"]["hardcoded_english"], 0)

    def test_missing_translation_fails(self) -> None:
        self.write_catalog(catalog("zh-Hans", {
            "nav.chat": {"localizations": loc("对话")},
            "nav.agents": {"localizations": {"en": unit("Agents")}},
        }))
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 1)
        self.assertEqual(out["coverage"]["total"], 2)
        self.assertEqual(out["coverage"]["translated"], 1)
        self.assertEqual(out["coverage"]["missing"], 1)
        self.assertTrue(any("missing zh-Hans" in e for e in out["errors"]))

    def test_empty_value_fails(self) -> None:
        self.write_catalog(catalog("zh-Hans", {"nav.chat": {"localizations": loc("   ")}}))
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 1)
        self.assertTrue(any("empty" in e for e in out["errors"]))

    # ---- unexplained English / allowlist --------------------------------
    def test_unexplained_english_value_fails(self) -> None:
        self.write_catalog(catalog("zh-Hans", {
            "chat.working": {"localizations": loc("Working")},
            "brand.hermes": {"localizations": loc("Hermes")},
        }))
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 1)
        self.assertEqual(out["coverage"]["total"], 2)
        self.assertEqual(out["coverage"]["translated"], 1)
        self.assertTrue(any("unexplained English" in e for e in out["errors"]))

    def test_hardcoded_english_fails_and_allowlist_applies(self) -> None:
        self.write_catalog(catalog("zh-Hans", {}))
        self.write_swift('''
        import SwiftUI
        struct V: View {
            var body: some View {
                Text("Working")
                Button("Send") {}
                Text("Hermes")
            }
        }
        ''')
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 1)
        self.assertEqual(out["coverage"]["hardcoded_english"], 2)
        self.assertEqual(out["coverage"]["hardcoded"], 2)

        allow = self.root / "allow.json"
        write_file(allow, json.dumps({"strings": ["Working", "Send"]}))
        rc2, out2 = self.run_checker("--format", "json", "--allowlist", str(allow))
        self.assertEqual(rc2, 0, out2)
        self.assertEqual(out2["coverage"]["hardcoded_english"], 0)

    def test_comments_logs_urls_protocol_fields_ignored(self) -> None:
        self.write_catalog(catalog("zh-Hans", {"nav.chat": {"localizations": loc("对话")}}))
        self.write_swift('''
        import SwiftUI
        struct V: View {
            // Text("Working")
            /* Button("Send") {} */
            let a = "Working"
            func log() { print("Working") }
            var body: some View {
                Text("https://example.test/path")
                Text("session_id")
                Text("prompt.submit")
                Text("Hermes")
                Text("nav.chat")
            }
        }
        ''')
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 0, out)
        self.assertEqual(out["coverage"]["hardcoded_english"], 0)
        self.assertEqual(out["coverage"]["localized_literals"], 1)

    def test_hardcoded_cjk_is_warning_not_error(self) -> None:
        self.write_catalog(catalog("zh-Hans", {"nav.chat": {"localizations": loc("对话")}}))
        self.write_swift('''
        import SwiftUI
        struct V: View { var body: some View { Text("设置") } }
        ''')
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 0, out)
        self.assertEqual(out["coverage"]["hardcoded_cjk"], 1)
        self.assertEqual(out["coverage"]["hardcoded_english"], 0)
        rc2, out2 = self.run_checker("--format", "json", "--strict")
        self.assertEqual(rc2, 1)
        self.assertTrue(any("strict:" in e for e in out2["errors"]))

    def test_verbatim_text_and_verbatim_identifier(self) -> None:
        self.write_catalog(catalog("zh-Hans", {}))
        self.write_swift('''
        import SwiftUI
        struct V: View {
            var body: some View {
                Text(verbatim: "Working")
                Text(verbatim: "API")
                Text(verbatim: "session_id")
            }
        }
        ''')
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 1)
        self.assertTrue(any("Text(verbatim:)" in e for e in out["errors"]))
        self.assertEqual(out["coverage"]["hardcoded_other"], 1)

    def test_missing_localization_key_fails(self) -> None:
        self.write_catalog(catalog("zh-Hans", {"nav.chat": {"localizations": loc("对话")}}))
        self.write_swift('''
        import Foundation
        let x = String(localized: "missing.key")
        let y = NSLocalizedString("nav.chat", comment: "")
        ''')
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 1)
        self.assertTrue(any("missing.key" in e for e in out["errors"]))
        self.assertEqual(out["coverage"]["localized_literals"], 1)

    def test_core_l10n_helper_keys_and_escaped_literal(self) -> None:
        self.write_catalog(catalog("zh-Hans", {
            "nav.chat": {"localizations": loc("对话")},
            "已选 %@ 张": {"localizations": loc("已选 %@ 张")},
            "第一行\n第二行": {"localizations": loc("第一行\n第二行")},
        }))
        self.write_swift(r'''
        import Foundation
        let a = CoreL10n.string("nav.chat")
        let b = CoreL10n.format("已选 %@ 张", String(describing: 2))
        let c = CoreL10n.string("第一行\n第二行")
        ''')
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 0, out)
        self.assertEqual(out["coverage"]["localized_literals"], 3)
        self.assertEqual(out["coverage"]["hardcoded"], 0)

    def test_core_l10n_missing_key_fails(self) -> None:
        self.write_catalog(catalog("zh-Hans", {}))
        self.write_swift(r'''
        import Foundation
        let a = CoreL10n.string("missing.key")
        let b = CoreL10n.format("缺少 %@", String(describing: 1))
        ''')
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 1)
        self.assertEqual(out["coverage"]["localized_literals"], 0)
        self.assertTrue(any("missing.key" in e for e in out["errors"]))
        self.assertTrue(any("缺少 %@" in e for e in out["errors"]))

    # ---- placeholders / plural -------------------------------------------
    def test_placeholder_mismatch_fails(self) -> None:
        self.write_catalog(catalog("en", {
            "greet": {"localizations": {
                "en": unit("Hello %@"),
                "zh-Hans": unit("你好 %lld"),
            }}
        }))
        rc, out = self.run_checker("--format", "json", "--source-language", "en")
        self.assertEqual(rc, 1)
        self.assertTrue(any("placeholder mismatch" in e for e in out["errors"]))

    def test_placeholder_match_and_positional_reorder_passes(self) -> None:
        self.write_catalog(catalog("en", {
            "items": {"localizations": {
                "en": unit("%@ · %lld items"),
                "zh-Hans": unit("%2$lld 个项目 · %1$@"),
            }}
        }))
        rc, out = self.run_checker("--format", "json", "--source-language", "en")
        self.assertEqual(rc, 0, out)
        self.assertEqual(out["coverage"]["translated"], 1)

    def test_plural_variations_pass_and_missing_other_fails(self) -> None:
        good = catalog("en", {
            "agents.working": {"localizations": {
                "en": {"variations": {"plural": {
                    "one": unit("%lld agent working"),
                    "other": unit("%lld agents working"),
                }}},
                "zh-Hans": {"variations": {"plural": {
                    "other": unit("%lld 个智能体正在工作"),
                }}},
            }}
        })
        self.write_catalog(good)
        rc, out = self.run_checker("--format", "json", "--source-language", "en")
        self.assertEqual(rc, 0, out)
        self.assertEqual(out["coverage"]["translated"], 1)

        bad = catalog("en", {
            "agents.working": {"localizations": {
                "en": {"variations": {"plural": {
                    "one": unit("%lld agent working"),
                    "other": unit("%lld agents working"),
                }}},
                "zh-Hans": {"variations": {"plural": {
                    "other": unit("个智能体"),
                }}},
            }}
        })
        self.write_catalog(bad)
        rc, out = self.run_checker("--format", "json", "--source-language", "en")
        self.assertEqual(rc, 1)
        self.assertTrue(any("placeholder mismatch" in e for e in out["errors"]))

    def test_missing_zh_hans_plural_other_fails(self) -> None:
        self.write_catalog(catalog("en", {
            "agents.working": {"localizations": {
                "en": {"variations": {"plural": {"one": unit("%lld agent"), "other": unit("%lld agents")}}},
                "zh-Hans": {"variations": {"plural": {"one": unit("%lld 个智能体")}}},
            }}
        }))
        rc, out = self.run_checker("--format", "json", "--source-language", "en")
        # one branch alone is still a value, but it is not the required "other" plural category.
        self.assertIn(rc, (0, 1))
        # Current checker validates placeholders; require the implementation to flag missing other.
        self.assertTrue(rc == 1, out)

    # ---- catalog structure ------------------------------------------------
    def test_duplicate_key_fails(self) -> None:
        raw = '''{
          "sourceLanguage": "zh-Hans",
          "strings": {
            "nav.chat": {"localizations": {"zh-Hans": {"stringUnit": {"state": "translated", "value": "对话"}}}},
            "nav.chat": {"localizations": {"zh-Hans": {"stringUnit": {"state": "translated", "value": "聊天"}}}}
          },
          "version": "1.0"
        }'''
        self.write_catalog(raw)
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 1)
        self.assertTrue(any("duplicate key" in e for e in out["errors"]))

    def test_wrong_source_language_fails_but_flag_allows_en(self) -> None:
        data = catalog("en", {
            "greet": {"localizations": {
                "en": unit("Hello"),
                "zh-Hans": unit("你好"),
            }}
        })
        self.write_catalog(data)
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 1)
        self.assertTrue(any("sourceLanguage" in e for e in out["errors"]))
        rc2, out2 = self.run_checker("--format", "json", "--source-language", "en")
        self.assertEqual(rc2, 0, out2)

    def test_no_catalog_fails_unless_allowed(self) -> None:
        self.write_swift('struct V { }')
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 1)
        self.assertTrue(any("no *.xcstrings" in e for e in out["errors"]))
        rc2, out2 = self.run_checker("--format", "json", "--allow-no-catalogs")
        self.assertEqual(rc2, 0, out2)
        self.assertEqual(out2["coverage"]["total"], 0)

    def test_glossary_forbidden_term_warns(self) -> None:
        self.write_catalog(catalog("zh-Hans", {
            "agent.title": {"localizations": loc("管理代理")},
            "ok.title": {"localizations": loc("智能体")},
        }))
        rc, out = self.run_checker("--format", "json")
        self.assertEqual(rc, 0, out)
        self.assertTrue(any("forbidden" in w and "代理" in w for w in out["warnings"]))

    def test_shipped_glossary_is_valid_json_and_has_required_categories(self) -> None:
        data = json.loads((REPO / "docs" / "hermes-integration" / "zh-Hans-glossary.json").read_text(encoding="utf-8"))
        self.assertEqual(data["sourceLanguage"], "zh-Hans")
        self.assertGreater(len(data["terms"]), 200)
        cats = set(data["categories"])
        for required in ("UI", "状态", "工具", "审批", "网络", "错误", "系统权限", "通知"):
            self.assertIn(required, cats)
        en = {t["en"] for t in data["terms"]}
        for key in ("Agent", "Approval", "Approve", "Provider", "Session", "Chat / Chats", "Subagent", "Face ID"):
            self.assertIn(key, en)

    def test_text_and_json_formats(self) -> None:
        self.write_catalog(catalog("zh-Hans", {"nav.chat": {"localizations": loc("对话")}}))
        rc, text = self.run_checker("--format", "text")
        self.assertEqual(rc, 0, text)
        self.assertIn("OK localization check", text)
        self.assertIn("percent=100.0%", text)
        rc2, data = self.run_checker("--json")
        self.assertEqual(rc2, 0)
        self.assertEqual(data["status"] if "status" in data else ("ok" if data["ok"] else "fail"), "ok")


if __name__ == "__main__":
    unittest.main()


class CheckLocalizationDSHStrictTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        write_file(self.root / "docs" / "hermes-integration" / "zh-Hans-glossary.json",
                   json.dumps(minimal_glossary(), ensure_ascii=False))

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def test_dsh_raw_text_flagged_even_if_catalog_has_same_key(self) -> None:
        write_file(self.root / "ios" / "App" / "Localizable.xcstrings",
                   json.dumps(catalog("zh-Hans", {"取消": {"localizations": loc("取消")}}), ensure_ascii=False))
        write_file(self.root / "ios" / "NexusCore" / "Sources" / "NexusCore" / "DSH" / "DSHConsoleView.swift",
                   'import SwiftUI\nstruct V: View { var body: some View { Button("取消") {} } }\n')
        cmd = [sys.executable, str(SCRIPT), "--root", str(self.root), "--glossary",
               str(self.root / "docs" / "hermes-integration" / "zh-Hans-glossary.json"),
               "--format", "json", "--strict"]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        out = json.loads(proc.stdout)
        self.assertEqual(proc.returncode, 1, out)
        self.assertGreaterEqual(out["coverage"]["hardcoded_cjk"], 1)
        self.assertTrue(any("must use CoreL10n" in w for w in out["errors"]))

    def test_dsh_core_l10n_is_accepted(self) -> None:
        write_file(self.root / "ios" / "App" / "Localizable.xcstrings",
                   json.dumps(catalog("zh-Hans", {"取消": {"localizations": loc("取消")}}), ensure_ascii=False))
        write_file(self.root / "ios" / "NexusCore" / "Sources" / "NexusCore" / "DSH" / "DSHConsoleView.swift",
                   'import SwiftUI\nstruct V: View { var body: some View { Button(CoreL10n.string("取消")) {} } }\n')
        cmd = [sys.executable, str(SCRIPT), "--root", str(self.root), "--glossary",
               str(self.root / "docs" / "hermes-integration" / "zh-Hans-glossary.json"),
               "--format", "json", "--strict"]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        out = json.loads(proc.stdout)
        self.assertEqual(proc.returncode, 0, out)
        self.assertEqual(out["coverage"]["hardcoded_cjk"], 0)


class CheckLocalizationModuleKeyTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        write_file(self.root / "docs" / "hermes-integration" / "zh-Hans-glossary.json",
                   json.dumps(minimal_glossary(), ensure_ascii=False))

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def _write(self, rel: str, data: dict) -> None:
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")

    def test_hermes_l10n_key_missing_fails_and_module_catalog_is_used(self) -> None:
        self._write("ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI/Resources/Localizable.xcstrings",
                    catalog("zh-Hans", {"servers.tokenHelpSteps": {"localizations": loc("步骤")}}))
        self._write("ios/NexusCore/Sources/NexusCore/Resources/Localizable.xcstrings",
                    catalog("zh-Hans", {"only.core": {"localizations": loc("仅核心")}}))
        write_file(self.root / "ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI/View.swift",
                   'import SwiftUI\nstruct V: View { var body: some View { Text(L10n.string("servers.tokenHelpSteps")); Text(L10n.string("only.core")) } }\n')
        cmd = [sys.executable, str(SCRIPT), "--root", str(self.root), "--glossary",
               str(self.root / "docs/hermes-integration/zh-Hans-glossary.json"), "--format", "json"]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        out = json.loads(proc.stdout)
        self.assertEqual(proc.returncode, 1, out)
        self.assertTrue(any("only.core" in e and "NexusHermesKitUI catalog" in e for e in out["errors"]), out)

    def test_catalog_literal_escape_key_fails(self) -> None:
        # R2-F-36：catalog key 写成字面 \\n（反斜杠+n）必须报错，应为真实换行。
        self._write("ios/NexusCore/Sources/NexusCore/Resources/Localizable.xcstrings",
                    catalog("zh-Hans", {
                        "nav.chat": {"localizations": loc("对话")},
                        "第一行\\n第二行": {"localizations": loc("第一行")},
                    }))
        write_file(self.root / "ios/NexusCore/Sources/NexusCore/View.swift",
                   'import SwiftUI\nstruct V: View { var body: some View { Text(CoreL10n.string("nav.chat")) } }\n')
        cmd = [sys.executable, str(SCRIPT), "--root", str(self.root), "--glossary",
               str(self.root / "docs/hermes-integration/zh-Hans-glossary.json"), "--format", "json"]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        out = json.loads(proc.stdout)
        self.assertEqual(proc.returncode, 1, out)
        self.assertTrue(any("literal backslash escape" in e for e in out["errors"]), out)

    def test_localized_key_decoded_only_no_raw_literal_false_green(self) -> None:
        # R2-F-36：Swift 源码里的 "第一行\\n第二行" 运行时 key 是真实换行；
        # catalog 只有字面反斜杠+n key 时不得再靠 raw literal 假绿。
        self._write("ios/NexusCore/Sources/NexusCore/Resources/Localizable.xcstrings",
                    catalog("zh-Hans", {
                        "第一行\\n第二行": {"localizations": loc("第一行")},
                    }))
        write_file(self.root / "ios/NexusCore/Sources/NexusCore/View.swift",
                   'import SwiftUI\nstruct V: View { var body: some View { Text(CoreL10n.string("第一行\\n第二行")) } }\n')
        cmd = [sys.executable, str(SCRIPT), "--root", str(self.root), "--glossary",
               str(self.root / "docs/hermes-integration/zh-Hans-glossary.json"), "--format", "json"]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        out = json.loads(proc.stdout)
        self.assertEqual(proc.returncode, 1, out)
        self.assertTrue(any("not found in" in e for e in out["errors"]), out)
        self.assertTrue(any("literal backslash escape" in e for e in out["errors"]), out)

    def test_escaped_literal_matches_real_newline_catalog_key(self) -> None:
        self._write("ios/NexusCore/Sources/NexusCore/Resources/Localizable.xcstrings",
                    catalog("zh-Hans", {
                        "第一行\n第二行": {"localizations": loc("第一行\n第二行")},
                    }))
        write_file(self.root / "ios/NexusCore/Sources/NexusCore/View.swift",
                   'import SwiftUI\nstruct V: View { var body: some View { Text(CoreL10n.string("第一行\\n第二行")) } }\n')
        cmd = [sys.executable, str(SCRIPT), "--root", str(self.root), "--glossary",
               str(self.root / "docs/hermes-integration/zh-Hans-glossary.json"), "--format", "json"]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        out = json.loads(proc.stdout)
        self.assertEqual(proc.returncode, 0, out)

    def test_core_l10n_key_uses_core_catalog(self) -> None:
        self._write("ios/NexusCore/Sources/NexusCore/Resources/Localizable.xcstrings",
                    catalog("zh-Hans", {"only.core": {"localizations": loc("仅核心")}}))
        write_file(self.root / "ios/NexusCore/Sources/NexusCore/View.swift",
                   'import SwiftUI\nstruct V: View { var body: some View { Text(CoreL10n.string("only.core")) } }\n')
        cmd = [sys.executable, str(SCRIPT), "--root", str(self.root), "--glossary",
               str(self.root / "docs/hermes-integration/zh-Hans-glossary.json"), "--format", "json"]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        out = json.loads(proc.stdout)
        self.assertEqual(proc.returncode, 0, out)
