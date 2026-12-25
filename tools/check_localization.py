#!/usr/bin/env python3
"""Nexus-HermesKit 本地化检查器（Python3 标准库）。

能力：
  1. 解析 iOS String Catalog（*.xcstrings）：zh-Hans 覆盖、空值/未解释英文、占位符、复数、
     sourceLanguage、重复 key、术语 lint。
  2. 扫描 Swift 用户可见硬编码字面量（Text/Button/Label/...、String(localized:)、
     NSLocalizedString、String(format:)、Text(verbatim:)），忽略注释/日志/URL/路径/协议字段/
     白名单；硬编码英文失败，硬编码中文作为迁移告警。
  3. 输出真实覆盖率（总 key/已译/缺失/硬编码），错误非零退出。

用法：
  python3 tools/check_localization.py
  python3 tools/check_localization.py --json
  python3 tools/check_localization.py --root . --glossary docs/hermes-integration/zh-Hans-glossary.json --format text
"""
from __future__ import annotations

import argparse
import json
import re
import sys
import unicodedata
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path

TARGET_LANGUAGE = "zh-Hans"
DEFAULT_SOURCE_LANGUAGE = "zh-Hans"
SKIP_DIR_NAMES = {".build", ".git", "DerivedData", "build", "Pods", "Carthage", "Tests", ".swiftpm", "node_modules"}
CJK_RE = re.compile(r"[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]")
LATIN_TOKEN_RE = re.compile(r"[A-Za-z][A-Za-z0-9._/-]*")
PLACEHOLDER_RE = re.compile(
    r"%(?:(\d+)\$)?([-+0# ]?\d*(?:\.\d+)?(?:lld|llu|ld|lu|hd|hu|d|u|i|f|s|@|x|X|o|c|%))"
)

USER_VISIBLE_PATTERNS = [
    ("swiftui", re.compile(
        r"(?<![A-Za-z0-9_])(?:Text|Button|Label|Toggle|Picker|Section|NavigationLink|TextField|"
        r"SecureField|LocalizedStringKey|TextEditor|ContentUnavailableView|GroupBox|Menu|Stepper|"
        r"Slider|DatePicker|ColorPicker|Link|ShareLink|Alert|DisclosureGroup)\s*\(\s*"
        r'"((?:[^"\\]|\\.)*)"'
    )),
    ("modifier", re.compile(
        r'\.(?:navigationTitle|alert|confirmationDialog|navigationBarTitle|accessibilityLabel|help)\s*\(\s*'
        r'"((?:[^"\\]|\\.)*)"'
    )),
    ("localized", re.compile(
        r'(?:String\s*\(\s*localized:\s*|NSLocalizedString\s*\(\s*|LocalizedStringResource\s*\(\s*|'
        r'LocalizedStringKey\s*\(\s*|CoreL10n\.(?:string|format)\s*\(\s*|L10n\.(?:string|format)\s*\(\s*)"((?:[^"\\]|\\.)*)"'
    )),
    ("format", re.compile(r'\bString\s*\(\s*format:\s*"((?:[^"\\]|\\.)*)"')),
    ("verbatim", re.compile(r'\bText\s*\(\s*verbatim:\s*"((?:[^"\\]|\\.)*)"')),
]

LOG_HINT_RE = re.compile(r"\b(print|debugPrint|NSLog|logger|Logger|os_log|log)\b")


def utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def has_cjk(value: str) -> bool:
    return bool(CJK_RE.search(value))


def strip_interpolations(value: str) -> str:
    """Remove Swift string interpolation segments (supports one level of nested parens)."""
    out = []
    i = 0
    n = len(value)
    while i < n:
        if value[i] == "\\" and i + 1 < n and value[i + 1] == "(":
            depth = 1
            i += 2
            while i < n and depth > 0:
                if value[i] == "(":
                    depth += 1
                elif value[i] == ")":
                    depth -= 1
                i += 1
            continue
        out.append(value[i])
        i += 1
    return "".join(out)


def decode_swift_literal(value: str) -> str:
    """Decode Swift string literal escapes (excluding interpolation segments)."""
    out = []
    i = 0
    n = len(value)
    mapping = {"n": "\n", "r": "\r", "t": "\t", '"': '"', "\\": "\\", "'": "'", "0": "\0"}
    while i < n:
        c = value[i]
        if c == "\\" and i + 1 < n:
            nxt = value[i + 1]
            if nxt == "u" and i + 2 < n and value[i + 2] == "{":
                j = value.find("}", i + 3)
                if j != -1:
                    try:
                        out.append(chr(int(value[i + 3:j], 16)))
                        i = j + 1
                        continue
                    except ValueError:
                        pass
            if nxt in mapping:
                out.append(mapping[nxt])
                i += 2
                continue
            # Keep interpolation marker and unknown escapes intact.
            out.append("\\" + nxt)
            i += 2
            continue
        out.append(c)
        i += 1
    return "".join(out)


def strip_comments(text: str) -> str:
    """Remove // and /* */ comments while preserving newlines and string literals."""
    out = []
    i = 0
    n = len(text)
    state = "code"
    while i < n:
        c = text[i]
        nxt = text[i + 1] if i + 1 < n else ""
        if state == "code":
            if c == "/" and nxt == "/":
                out.append("  ")
                i += 2
                state = "line"
            elif c == "/" and nxt == "*":
                out.append("  ")
                i += 2
                state = "block"
            elif c == '"':
                if text[i:i + 3] == '"""':
                    out.append('"""')
                    i += 3
                    state = "mstring"
                else:
                    out.append(c)
                    i += 1
                    state = "string"
            else:
                out.append(c)
                i += 1
        elif state == "line":
            if c == "\n":
                out.append("\n")
                state = "code"
            else:
                out.append(" ")
            i += 1
        elif state == "block":
            if c == "*" and nxt == "/":
                out.append("  ")
                i += 2
                state = "code"
            else:
                out.append("\n" if c == "\n" else " ")
                i += 1
        elif state == "string":
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if c == '"':
                state = "code"
            i += 1
        elif state == "mstring":
            if text[i:i + 3] == '"""':
                out.append('"""')
                i += 3
                state = "code"
            else:
                out.append(c)
                i += 1
    return "".join(out)


class Glossary:
    def __init__(self, data: dict | None, path: Path | None, extra_allowlist: dict | None = None):
        self.path = path
        self.data = data or {}
        self.terms = self.data.get("terms") or []
        self.keep_english_groups = self.data.get("keepEnglish") or {}
        self.localized_forbidden = self.data.get("forbidden") or []
        self.allow_exact: set[str] = set()
        self.allow_phrases: list[str] = []
        self.allow_words: set[str] = set()
        self.allow_regex: list[re.Pattern] = []
        self._load_allowlist()
        if extra_allowlist:
            self._merge_extra(extra_allowlist)

    def _add_exact(self, value: str, *, words: bool = False) -> None:
        value = str(value).strip()
        if not value:
            return
        self.allow_exact.add(value.casefold())
        self.allow_phrases.append(value)
        if words and " " not in value and "\t" not in value and len(value) > 1:
            self.allow_words.add(value.casefold())

    def _load_allowlist(self) -> None:
        groups = self.keep_english_groups
        # Scan allowlist: product/technical/model names + identifiers/commands/error codes/paths.
        # Deliberately EXCLUDES eventNames like "working" so a UI literal "Working" is still caught.
        for group_name in (
            "products", "technicalNames", "modelNames", "codeIdentifiers",
            "commands", "errorCodes", "paths", "tokenPrefixes", "examples",
        ):
            for item in groups.get(group_name) or []:
                self._add_exact(str(item), words=True)
        for term in self.terms:
            if not isinstance(term, dict):
                continue
            if term.get("keepEnglish"):
                self._add_exact(str(term.get("zhHans") or term.get("en") or ""), words=True)
                self._add_exact(str(term.get("en") or ""), words=False)
        # Common technical tokens allowed inside mixed Chinese strings.
        for word in (
            "App", "ID", "UUID", "QR", "STT", "TTS", "API", "URL", "HTTP", "HTTPS", "MCP", "OAuth",
            "OIDC", "PKCE", "JWT", "TLS", "SSE", "WebSocket", "JSON", "YAML", "SQLite", "APNs",
            "AES-256-GCM", "Face", "Siri", "Hermes", "Nous", "Intel", "Mac", "Windows", "Linux",
            "iOS", "iPadOS", "macOS", "Info.plist", "App Intents", "sudo", "cmd", "CPU", "PID",
            "KB", "MB", "GB", "ms", "Codex", "DSH", "Dot", "Nexus", "OpenRouter", "Anthropic",
            "OpenAI", "ChatGPT", "Claude", "xAI", "Gemini", "DeepSeek", "Ollama", "Notion", "Slack",
            "Asana", "Canva", "Shopify", "Discord", "SendGrid", "Tailscale", "Caddy", "nginx",
            "Traefik", "Authelia", "Keycloak", "Authentik", "Pro", "Plus", "Super", "Ultra", "OK",
        ):
            self.allow_words.add(word.casefold())

    def _merge_extra(self, extra: dict) -> None:
        for item in extra.get("strings") or []:
            self._add_exact(str(item), words=True)
        for pattern in extra.get("regex") or []:
            try:
                self.allow_regex.append(re.compile(str(pattern)))
            except re.error:
                pass

    def is_exact_allowed(self, value: str) -> bool:
        return value.strip().casefold() in self.allow_exact

    def is_technical_allowed(self, value: str) -> bool:
        s = value.strip()
        if not s:
            return True
        if self.is_exact_allowed(s):
            return True
        if any(rx.search(s) for rx in self.allow_regex):
            return True
        if re.search(r"(?:https?|wss?|nexus)://", s) or s.startswith("/") or s.startswith("~/") or re.match(r"^[A-Za-z]:\\", s):
            return True
        # Identifier / path / format token / model id: require a separator or digit.
        if re.fullmatch(r"[A-Za-z0-9_./:%+\-=$<>@\[\]{}*#]+", s) and re.search(r"[_./:%+\-=$<>@\[\]{}*#0-9]", s):
            return True
        if re.fullmatch(r"[\d\s.,:%+\-/()]+", s):
            return True
        if not re.search(r"[A-Za-z\u3400-\u9fff]", s):
            return True
        return False

    def is_unexplained_english(self, value: str) -> bool:
        s = value.strip()
        if not s:
            return False
        if has_cjk(s):
            return False
        if self.is_technical_allowed(s):
            return False
        core = PLACEHOLDER_RE.sub("", s)
        core = core.strip(" .,:;!?…·-—()[]{}")
        if not core:
            return False
        if self.is_technical_allowed(core):
            return False
        if self.is_exact_allowed(core):
            return False
        # Single-letter/technical version prefix (e.g. "v").
        if len(re.findall(r"[A-Za-z]", core)) <= 1:
            return False
        tokens = re.findall(r"[A-Za-z][A-Za-z0-9._/-]*", core)
        if tokens and all(
            t.casefold() in self.allow_words or self.is_exact_allowed(t) or self.is_technical_allowed(t)
            for t in tokens
        ):
            return False
        return True

    def unexplained_latin_words(self, value: str) -> list[str]:
        if not has_cjk(value):
            return []
        # Remove allowlisted phrases first so "Hermes Cloud"/"Face ID" etc. don't split into warnings.
        scan = PLACEHOLDER_RE.sub(" ", value)
        for phrase in sorted(self.allow_phrases, key=len, reverse=True):
            if " " in phrase and phrase.casefold() in scan.casefold():
                scan = re.sub(re.escape(phrase), " ", scan, flags=re.I)
        bad = []
        for tok in LATIN_TOKEN_RE.findall(scan):
            if tok.casefold() in self.allow_words:
                continue
            if self.is_exact_allowed(tok):
                continue
            if re.fullmatch(r"[A-Za-z0-9_.:%+\-=$<>@/]+", tok) and re.search(r"[_.:%+\-=$<>@/0-9]", tok):
                continue
            if len(tok) <= 1:
                continue
            bad.append(tok)
        return bad

    def forbidden_hits(self, value: str) -> list[dict]:
        hits = []
        for item in self.localized_forbidden:
            term = str(item.get("term") or "")
            if term and term in value:
                hits.append({"term": term, "preferred": item.get("preferred") or "", "scope": item.get("scope") or ""})
        for term in self.terms:
            if not isinstance(term, dict):
                continue
            for bad in term.get("forbidden") or []:
                bad = str(bad)
                if bad and bad in value and bad != term.get("zhHans"):
                    hits.append({"term": bad, "preferred": term.get("zhHans") or "", "scope": term.get("en") or ""})
        seen = set()
        out = []
        for h in hits:
            if h["term"] not in seen:
                seen.add(h["term"])
                out.append(h)
        return out


def load_json_no_duplicates(path: Path) -> tuple[dict | list | None, list[str]]:
    raw = path.read_text(encoding="utf-8")
    duplicates: list[str] = []

    def hook(pairs):
        obj = {}
        for k, v in pairs:
            if k in obj:
                duplicates.append(str(k))
            obj[k] = v
        return obj

    try:
        data = json.loads(raw, object_pairs_hook=hook)
    except json.JSONDecodeError as exc:
        raise ValueError(f"JSON decode error: {exc}") from exc
    return data, duplicates


def placeholder_info(text: str) -> tuple[Counter, list[int], list[str]]:
    kinds: Counter = Counter()
    positions: list[int] = []
    raw: list[str] = []
    for m in PLACEHOLDER_RE.finditer(text):
        idx, conv = m.group(1), m.group(2)
        if conv.endswith("%"):
            continue
        raw.append(m.group(0))
        if conv.endswith("@"):
            kind = "@"
        elif conv[-1] in ("f", "e", "g"):
            kind = "f"
        elif conv.endswith("s"):
            kind = "s"
        elif conv.endswith("c"):
            kind = "c"
        elif conv[-1] in ("d", "i", "u", "x", "X", "o"):
            kind = "int"
        else:
            kind = "other"
        kinds[kind] += 1
        if idx:
            positions.append(int(idx))
    issues = []
    if positions:
        expected = set(range(1, len(positions) + 1))
        if set(positions) != expected or len(positions) != len(set(positions)):
            issues.append("positional placeholders must be a permutation of 1..N")
        if kinds.get("other"):
            issues.append("unrecognized placeholder")
    return kinds, positions, issues + ([] if not issues else [])


def extract_localization_values(loc: dict) -> list[tuple[str, str]]:
    """Return [(variation_path, value)] for a localization entry."""
    values: list[tuple[str, str]] = []
    if not isinstance(loc, dict):
        return values
    if isinstance(loc.get("stringUnit"), dict):
        val = loc["stringUnit"].get("value")
        if isinstance(val, str):
            values.append(("", val))
    variations = loc.get("variations")
    if isinstance(variations, dict):
        for kind, variants in variations.items():
            if not isinstance(variants, dict):
                continue
            for cat, entry in variants.items():
                if isinstance(entry, dict) and isinstance(entry.get("stringUnit"), dict):
                    val = entry["stringUnit"].get("value")
                    if isinstance(val, str):
                        values.append((f"{kind}:{cat}", val))
    return values


def state_of(loc: dict) -> str:
    if isinstance(loc, dict):
        if isinstance(loc.get("stringUnit"), dict):
            return str(loc["stringUnit"].get("state") or "")
        variations = loc.get("variations")
        if isinstance(variations, dict):
            for variants in variations.values():
                if isinstance(variants, dict):
                    for entry in variants.values():
                        if isinstance(entry, dict) and isinstance(entry.get("stringUnit"), dict):
                            return str(entry["stringUnit"].get("state") or "")
    return ""


def pick_source_value(source_values: list[tuple[str, str]], cat_path: str) -> tuple[str, str] | None:
    if not source_values:
        return None
    if len(source_values) == 1 and not cat_path:
        return source_values[0]
    target_cat = cat_path.split(":", 1)[1] if ":" in cat_path else ""
    if target_cat:
        for p, v in source_values:
            if p.endswith(":" + target_cat):
                return p, v
        for p, v in source_values:
            if p.endswith(":other"):
                return p, v
    return source_values[0]


def check_catalog(path: Path, root: Path, source_language: str, glossary: Glossary) -> dict:
    try:
        data, duplicates = load_json_no_duplicates(path)
    except (OSError, ValueError) as exc:
        return {
            "path": str(path.relative_to(root)), "sourceLanguage": None, "total": 0,
            "translated": 0, "missing": 0, "exempt": 0,
            "errors": [f"{path}: cannot read catalog: {exc}"], "warnings": [],
        }
    result = {
        "path": str(path.relative_to(root)),
        "sourceLanguage": None,
        "total": 0,
        "translated": 0,
        "missing": 0,
        "exempt": 0,
        "errors": [],
        "warnings": [],
    }
    errors = result["errors"]
    warnings = result["warnings"]
    for dup in sorted(set(duplicates)):
        errors.append(f"duplicate key in {result['path']}: {dup!r}")
    if not isinstance(data, dict):
        errors.append(f"{result['path']}: top-level JSON must be an object")
        return result
    actual_source = data.get("sourceLanguage")
    result["sourceLanguage"] = actual_source
    if actual_source != source_language:
        errors.append(
            f"{result['path']}: sourceLanguage={actual_source!r}, expected {source_language!r}"
        )
    strings = data.get("strings")
    if not isinstance(strings, dict):
        errors.append(f"{result['path']}: missing/invalid 'strings' object")
        return result

    for key, entry in strings.items():
        if not isinstance(entry, dict):
            errors.append(f"{result['path']}: key {key!r} must map to an object")
            result["total"] += 1
            result["missing"] += 1
            continue
        if entry.get("shouldTranslate") is False:
            result["exempt"] += 1
            continue
        if "\\" in key:
            # R2-F-36：String Catalog key 必须是 runtime 字符串（真实换行/字符），
            # 不允许写成 `\\n` 这类源码转义字面量；否则运行时永远匹配不到。
            errors.append(
                f"{result['path']}: key {key!r} contains a literal backslash escape; "
                "use the decoded runtime key (real newline/character)"
            )
            result["total"] += 1
            result["missing"] += 1
            continue
        result["total"] += 1
        localizations = entry.get("localizations")
        if not isinstance(localizations, dict):
            errors.append(f"{result['path']}: key {key!r} has no localizations")
            result["missing"] += 1
            continue
        target = localizations.get(TARGET_LANGUAGE)
        target_values = extract_localization_values(target) if isinstance(target, dict) else []
        if not target_values:
            errors.append(f"missing {TARGET_LANGUAGE} value for key {key!r}")
            result["missing"] += 1
            continue
        if any(p.startswith("plural:") for p, _ in target_values):
            if not any(p.endswith(":other") for p, _ in target_values):
                errors.append(f"missing plural 'other' for key {key!r} ({TARGET_LANGUAGE})")
                result["missing"] += 1
                continue

        source_loc = localizations.get(source_language)
        source_values = extract_localization_values(source_loc) if isinstance(source_loc, dict) else []
        en_values = extract_localization_values(localizations.get("en")) if isinstance(localizations.get("en"), dict) else []

        key_valid = True
        for cat_path, value in target_values:
            stripped = value.strip()
            if not stripped:
                errors.append(f"empty {TARGET_LANGUAGE} value for key {key!r}")
                key_valid = False
                continue
            if glossary.is_unexplained_english(stripped):
                errors.append(
                    f"unexplained English in {TARGET_LANGUAGE} for key {key!r}: {stripped[:120]!r}"
                )
                key_valid = False
            state = state_of(target)
            if state and state != "translated":
                warnings.append(f"{result['path']}: key {key!r} {TARGET_LANGUAGE} state={state!r}")
            for hit in glossary.forbidden_hits(stripped):
                warnings.append(
                    f"glossary: key {key!r} uses forbidden {hit['term']!r} (prefer {hit['preferred']!r})"
                )
            bad_words = glossary.unexplained_latin_words(stripped)
            if bad_words:
                warnings.append(
                    f"{result['path']}: key {key!r} has unexplained Latin token(s) {bad_words} in {stripped[:120]!r}"
                )

            # Placeholder validation: target vs source (en source), or vs en when zh-Hans is source.
            reference_values = source_values
            if source_language == TARGET_LANGUAGE:
                reference_values = en_values
            ref = pick_source_value(reference_values, cat_path) if reference_values else None
            t_kinds, t_pos, t_issues = placeholder_info(stripped)
            for issue in t_issues:
                errors.append(f"placeholder issue for key {key!r}: {issue}")
                key_valid = False
            if ref is not None:
                ref_path, ref_value = ref
                r_kinds, r_pos, r_issues = placeholder_info(ref_value)
                for issue in r_issues:
                    warnings.append(f"source placeholder issue for key {key!r} ({ref_path}): {issue}")
                if t_kinds != r_kinds:
                    errors.append(
                        f"placeholder mismatch for key {key!r} ({cat_path or 'stringUnit'} vs {ref_path or 'source'}): "
                        f"{dict(t_kinds)} != {dict(r_kinds)}"
                    )
                    key_valid = False

        if key_valid:
            result["translated"] += 1
        else:
            result["missing"] += 1
    return result


def list_swift_files(root: Path) -> list[Path]:
    ios = root / "ios"
    if not ios.is_dir():
        return []
    files = []
    for p in ios.rglob("*.swift"):
        if any(part in SKIP_DIR_NAMES for part in p.parts):
            continue
        if p.name.endswith("Tests.swift"):
            continue
        files.append(p)
    return sorted(files)


def list_catalogs(root: Path) -> list[Path]:
    ios = root / "ios"
    if not ios.is_dir():
        return []
    out = []
    for p in ios.rglob("*.xcstrings"):
        if any(part in SKIP_DIR_NAMES for part in p.parts):
            continue
        out.append(p)
    return sorted(out)


def normalize_interpolation(literal: str) -> str:
    # Text("Hello \\(name)") -> "Hello %@" candidate key.
    return re.sub(r"\\\([^()]*\)", "%@", literal)


def scan_swift(root: Path, glossary: Glossary, catalog_keys: set[str], hermes_keys: set[str] | None = None, core_keys: set[str] | None = None) -> dict:
    occurrences = []
    errors = []
    warnings = []
    localized_hits = 0
    for path in list_swift_files(root):
        try:
            raw = path.read_text(encoding="utf-8")
        except OSError:
            continue
        stripped = strip_comments(raw)
        rel = str(path.relative_to(root))
        strict_dsh = rel.startswith("ios/NexusCore/Sources/NexusCore/DSH/")
        for kind, pattern in USER_VISIBLE_PATTERNS:
            for m in pattern.finditer(stripped):
                literal = m.group(1)
                decoded = decode_swift_literal(literal)
                line = stripped.count("\n", 0, m.start()) + 1
                # Strings that are only whitespace/symbols are not UI copy.
                if not literal.strip():
                    continue
                if kind == "format":
                    line_start = stripped.rfind("\n", 0, m.start()) + 1
                    if LOG_HINT_RE.search(stripped[line_start:m.start()]):
                        continue
                if kind == "verbatim":
                    if glossary.is_technical_allowed(literal):
                        continue
                    errors.append(
                        f"{rel}:{line}: Text(verbatim:) contains user-visible text {literal[:100]!r}; "
                        "use a String Catalog key instead"
                    )
                    occurrences.append({
                        "file": rel, "line": line, "literal": literal, "kind": "verbatim",
                        "severity": "error",
                    })
                    continue
                if kind == "localized":
                    if glossary.is_exact_allowed(decoded):
                        localized_hits += 1
                        continue
                    # R2-F-36：helper 的 runtime key 是解码后的字符串；
                    # 只允许 decoded 候选，禁止 raw literal 匹配（否则 catalog 字面 \\n 会假绿）。
                    candidates = {decoded, normalize_interpolation(decoded)}
                    matched_text = m.group(0)
                    effective_keys = catalog_keys
                    scope = "any"
                    if "CoreL10n." in matched_text and rel.startswith("ios/NexusCore/") and core_keys:
                        effective_keys = core_keys
                        scope = "NexusCore catalog"
                    elif "L10n." in matched_text and "CoreL10n." not in matched_text and rel.startswith("ios/Modules/NexusHermesKit/") and hermes_keys:
                        effective_keys = hermes_keys
                        scope = "NexusHermesKitUI catalog"
                    if candidates & effective_keys:
                        localized_hits += 1
                        continue
                    errors.append(
                        f"{rel}:{line}: localization key {literal!r} not found in {scope} (*.xcstrings)"
                    )
                    occurrences.append({
                        "file": rel, "line": line, "literal": literal, "kind": "missing_key",
                        "severity": "error",
                    })
                    continue
                # SwiftUI / format implicit localization key.
                candidates = {literal, decoded, normalize_interpolation(literal), normalize_interpolation(decoded)}
                if candidates & catalog_keys:
                    if strict_dsh and kind in ("swiftui", "modifier") and not glossary.is_technical_allowed(decoded) and (has_cjk(decoded) or glossary.is_unexplained_english(decoded)):
                        # DSH files must call CoreL10n explicitly: a same-named key in the catalog is not
                        # enough because NexusCore's catalog lives in NexusCore_NexusCore.bundle, not main.
                        is_cjk = has_cjk(decoded)
                        occurrences.append({
                            "file": rel, "line": line, "literal": literal,
                            "kind": "hardcoded_cjk" if is_cjk else "hardcoded_english",
                            "severity": "warning" if is_cjk else "error",
                        })
                        msg = f"{rel}:{line}: raw UI literal {literal[:100]!r} in DSH must use CoreL10n (catalog key exists but module bundle differs)"
                        if is_cjk:
                            warnings.append(msg)
                        else:
                            errors.append(msg)
                    else:
                        localized_hits += 1
                    continue
                if glossary.is_technical_allowed(decoded):
                    continue
                if not has_cjk(decoded) and not glossary.is_unexplained_english(decoded):
                    continue
                has_interp = "\\(" in decoded
                residual = strip_interpolations(decoded)
                if has_interp and not has_cjk(residual):
                    residual_core = PLACEHOLDER_RE.sub("", residual).strip(" .,:;!?…·-—()[]{}")
                    latin_words = re.findall(r"[A-Za-z][A-Za-z0-9._/-]*", residual_core)
                    if not latin_words or glossary.is_technical_allowed(residual_core) or not glossary.is_unexplained_english(residual_core):
                        occurrences.append({
                            "file": rel, "line": line, "literal": literal, "kind": "hardcoded_dynamic",
                            "severity": "warning",
                        })
                        warnings.append(
                            f"{rel}:{line}: hardcoded dynamic/user-visible literal {literal[:100]!r} "
                            "(not in String Catalog)"
                        )
                        continue
                if has_cjk(decoded):
                    occurrences.append({
                        "file": rel, "line": line, "literal": literal, "kind": "hardcoded_cjk",
                        "severity": "warning",
                    })
                    warnings.append(
                        f"{rel}:{line}: hardcoded Chinese/user-visible literal {literal[:100]!r} "
                        "(not in String Catalog)"
                    )
                else:
                    occurrences.append({
                        "file": rel, "line": line, "literal": literal, "kind": "hardcoded_english",
                        "severity": "error",
                    })
                    errors.append(
                        f"{rel}:{line}: hardcoded English user-visible literal {literal[:100]!r} "
                        "(not in String Catalog)"
                    )
        if strict_dsh:
            ternary = re.compile(
                r'(?:Text|Button|Label|Section|TextField|Toggle|Picker|accessibilityLabel|navigationTitle)'
                r'\s*\([^\n]*?\?\s*"((?:[^"\\]|\\.)*)"\s*:\s*"((?:[^"\\]|\\.)*)"'
            )
            for tm in ternary.finditer(stripped):
                if "CoreL10n." in tm.group(0) or "L10n." in tm.group(0):
                    continue
                for literal in tm.groups():
                    decoded = decode_swift_literal(literal)
                    if not literal.strip() or glossary.is_technical_allowed(decoded):
                        continue
                    if not has_cjk(decoded) and not glossary.is_unexplained_english(decoded):
                        continue
                    line = stripped.count("\n", 0, tm.start()) + 1
                    occurrences.append({
                        "file": rel, "line": line, "literal": literal,
                        "kind": "hardcoded_cjk" if has_cjk(decoded) else "hardcoded_english",
                        "severity": "warning" if has_cjk(decoded) else "error",
                    })
                    msg = f"{rel}:{line}: raw ternary UI literal {literal[:100]!r} in DSH must use CoreL10n"
                    if has_cjk(decoded):
                        warnings.append(msg)
                    else:
                        errors.append(msg)
    return {
        "occurrences": occurrences,
        "errors": errors,
        "warnings": warnings,
        "localized_literals": localized_hits,
    }


def collect_catalog_keys(root: Path, path_contains: str | None = None) -> set[str]:
    keys: set[str] = set()
    for path in list_catalogs(root):
        if path_contains is not None and path_contains not in str(path):
            continue
        try:
            data, _ = load_json_no_duplicates(path)
        except (OSError, ValueError):
            continue
        if isinstance(data, dict) and isinstance(data.get("strings"), dict):
            keys.update(str(k) for k in data["strings"].keys())
    return keys


def run(root: Path, glossary_path: Path | None, source_language: str, allowlist: dict | None,
        allow_no_catalogs: bool, strict: bool) -> dict:
    errors: list[str] = []
    warnings: list[str] = []
    glossary_data = None
    if glossary_path is not None:
        try:
            glossary_data, gdup = load_json_no_duplicates(glossary_path)
            if gdup:
                warnings.append(f"glossary has duplicate key(s): {sorted(set(gdup))[:5]}")
            if not isinstance(glossary_data, dict):
                raise ValueError("glossary top-level must be an object")
        except (OSError, ValueError) as exc:
            errors.append(f"glossary error ({glossary_path}): {exc}")
            glossary_data = None
    glossary = Glossary(glossary_data, glossary_path, allowlist)

    catalogs = list_catalogs(root)
    if not catalogs and not allow_no_catalogs:
        errors.append(
            "no *.xcstrings String Catalog found under ios/ (use --allow-no-catalogs for a migration baseline)"
        )
    catalog_results = [check_catalog(p, root, source_language, glossary) for p in catalogs]
    keys = collect_catalog_keys(root)
    hermes_keys = collect_catalog_keys(root, "NexusHermesKitUI/Resources/Localizable.xcstrings")
    core_keys = collect_catalog_keys(root, "NexusCore/Sources/NexusCore/Resources/Localizable.xcstrings")
    scan = scan_swift(root, glossary, keys, hermes_keys=hermes_keys, core_keys=core_keys)

    total = sum(c["total"] for c in catalog_results)
    translated = sum(c["translated"] for c in catalog_results)
    missing = sum(c["missing"] for c in catalog_results)
    exempt = sum(c["exempt"] for c in catalog_results)
    hardcoded_en = sum(1 for o in scan["occurrences"] if o["kind"] == "hardcoded_english")
    hardcoded_cjk = sum(1 for o in scan["occurrences"] if o["kind"] == "hardcoded_cjk")
    hardcoded_dynamic = sum(1 for o in scan["occurrences"] if o["kind"] == "hardcoded_dynamic")
    hardcoded_other = sum(1 for o in scan["occurrences"] if o["kind"] in ("verbatim", "missing_key"))
    hardcoded = hardcoded_en + hardcoded_cjk + hardcoded_dynamic + hardcoded_other
    percent = round((translated / total * 100.0), 1) if total else 0.0

    for c in catalog_results:
        errors.extend(c["errors"])
        warnings.extend(c["warnings"])
    errors.extend(scan["errors"])
    warnings.extend(scan["warnings"])
    if strict:
        errors.extend(f"strict: {w}" for w in warnings)
        warnings = []

    return {
        "ok": not errors,
        "exit_code": 0 if not errors else 1,
        "checked_at": utc_now(),
        "root": str(root),
        "sourceLanguage": source_language,
        "targetLanguage": TARGET_LANGUAGE,
        "glossary": {
            "path": str(glossary_path) if glossary_path else None,
            "terms": len(glossary.terms),
            "keepEnglishGroups": len(glossary.keep_english_groups),
        },
        "coverage": {
            "total": total,
            "translated": translated,
            "missing": missing,
            "exempt": exempt,
            "percent": percent,
            "hardcoded": hardcoded,
            "hardcoded_english": hardcoded_en,
            "hardcoded_cjk": hardcoded_cjk,
            "hardcoded_dynamic": hardcoded_dynamic,
            "hardcoded_other": hardcoded_other,
            "localized_literals": scan["localized_literals"],
        },
        "catalogs": catalog_results,
        "hardcoded": scan["occurrences"],
        "errors": errors,
        "warnings": warnings,
    }


def render_text(result: dict) -> str:
    cov = result["coverage"]
    lines = [
        f"{'OK' if result['ok'] else 'FAIL'} localization check "
        f"(source={result['sourceLanguage']}, target={result['targetLanguage']})",
        f"coverage: total={cov['total']} translated={cov['translated']} missing={cov['missing']} "
        f"exempt={cov['exempt']} percent={cov['percent']}%",
        f"hardcoded: total={cov['hardcoded']} english={cov['hardcoded_english']} "
        f"cjk={cov['hardcoded_cjk']} dynamic={cov['hardcoded_dynamic']} other={cov['hardcoded_other']} "
        f"localized_literals={cov['localized_literals']}",
    ]
    for cat in result["catalogs"]:
        lines.append(
            f"catalog {cat['path']}: sourceLanguage={cat['sourceLanguage']} "
            f"{cat['translated']}/{cat['total']} translated, missing={cat['missing']}, exempt={cat['exempt']}"
        )
    if result["errors"]:
        lines.append(f"errors ({len(result['errors'])}):")
        lines.extend(f"  - {e}" for e in result["errors"][:80])
    if result["warnings"]:
        lines.append(f"warnings ({len(result['warnings'])}):")
        lines.extend(f"  - {w}" for w in result["warnings"][:40])
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    default_root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description="Nexus-HermesKit localization checker")
    parser.add_argument("--root", default=str(default_root), help="repository root")
    parser.add_argument("--glossary", default=None, help="zh-Hans-glossary.json path")
    parser.add_argument("--format", choices=("text", "json"), default="text")
    parser.add_argument("--json", action="store_true", help="alias for --format json")
    parser.add_argument("--source-language", default=DEFAULT_SOURCE_LANGUAGE,
                        help="expected catalog sourceLanguage (default zh-Hans)")
    parser.add_argument("--allowlist", default=None,
                        help="optional JSON file with {'strings': [...], 'regex': [...]}")
    parser.add_argument("--allow-no-catalogs", action="store_true",
                        help="do not fail when no *.xcstrings exists (migration baseline)")
    parser.add_argument("--strict", action="store_true", help="treat warnings as errors")
    args = parser.parse_args(argv)
    root = Path(args.root).resolve()
    if args.glossary:
        glossary_path = Path(args.glossary)
        if not glossary_path.is_absolute():
            glossary_path = root / glossary_path
    else:
        candidate = root / "docs" / "hermes-integration" / "zh-Hans-glossary.json"
        glossary_path = candidate if candidate.is_file() else None
    allowlist = None
    if args.allowlist:
        ap = Path(args.allowlist)
        if not ap.is_absolute():
            ap = root / ap
        try:
            allowlist = json.loads(ap.read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            print(f"ERROR: cannot read allowlist {ap}: {exc}", file=sys.stderr)
            return 1
    result = run(
        root=root,
        glossary_path=glossary_path,
        source_language=args.source_language,
        allowlist=allowlist if isinstance(allowlist, dict) else None,
        allow_no_catalogs=args.allow_no_catalogs,
        strict=args.strict,
    )
    fmt = "json" if args.json else args.format
    if fmt == "json":
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(render_text(result))
    return int(result["exit_code"])


if __name__ == "__main__":
    sys.exit(main())
