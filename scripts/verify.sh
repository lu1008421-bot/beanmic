#!/usr/bin/env bash
# Offline self-check for the BeanMic repository.
# Zero network, zero external side effects, safe to run from any directory.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

export PYTHONDONTWRITEBYTECODE=1
PYTHON_BIN="${PYTHON_BIN:-python3}"

say() { printf '%s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

say "==> [1/7] Required files"
REQUIRED=(
  AGENTS.md
  .env.example
  .gitignore
  README.md
  README.zh-CN.md
  docs/pipeline.md
  scripts/verify.sh
  scripts/build-app.sh
  fixtures/README.md
  fixtures/d3200-auth.synthetic.json
  fixtures/d3200-auth.bad-hex.json
  fixtures/d3200-auth.missing-field.json
  fixtures/seq-range.synthetic.json
  Package.swift
  LICENSE
  NOTICE
)
for f in "${REQUIRED[@]}"; do
  [ -f "$f" ] || fail "missing required file: $f"
done
compgen -G "Sources/*/*.swift" >/dev/null || fail "no Swift sources under Sources/"
compgen -G "Tests/*/*.swift" >/dev/null || fail "no Swift tests under Tests/"
say "required files present (${#REQUIRED[@]} fixed paths + Sources/Tests Swift files)"

say "==> [2/7] AGENTS.md line count (< 80)"
AGENTS_LINES="$(wc -l < AGENTS.md | tr -d ' ')"
[ "$AGENTS_LINES" -lt 80 ] || fail "AGENTS.md has $AGENTS_LINES lines (must be < 80)"
say "AGENTS.md lines: $AGENTS_LINES"

say "==> [3/7] .env.example placeholders and ignore status"
"$PYTHON_BIN" - <<'PY'
import re, subprocess, sys

path = ".env.example"
expected = {
    "BEANMIC_BUNDLE_ID",
    "BEANMIC_INSTALL_DIR",
    "BEANMIC_SIGN_IDENTITY",
    "BEANMIC_AUTH_FILE",
}
line_re = re.compile(r"^[A-Z][A-Z0-9_]*=<[A-Z0-9_]+>$")
seen = set()
for lineno, raw in enumerate(open(path, encoding="utf-8"), 1):
    line = raw.strip()
    if not line or line.startswith("#"):
        continue
    if not line_re.match(line):
        sys.exit(f"FAIL: {path}:{lineno} not a KEY=<PLACEHOLDER> line")
    key, value = line.split("=", 1)
    if value.strip("<>") == key:
        sys.exit(f"FAIL: {path}:{lineno} placeholder must not equal key")
    seen.add(key)
if seen != expected:
    sys.exit(f"FAIL: {path} keys mismatch: expected {sorted(expected)}, got {sorted(seen)}")
if subprocess.run(["git", "check-ignore", "--no-index", "-q", ".env.example"]).returncode == 0:
    sys.exit("FAIL: .env.example must not be ignored by .gitignore")
print(f".env.example ok: {len(seen)} placeholder keys, not ignored")
PY

say "==> [4/7] .gitignore coverage"
IGNORED_PATHS=(
  .env .env.local d3200-auth.json auth-copy.json token.pem private.key
  cert.p12 cert.pfx cert.cer profile.mobileprovision
  data.sqlite data.sqlite3 data.db trace.jsonl app.log
  logs/state tmp/scratch x.tmp x.bak x.orig x.rej
  a.wav a.ogg a.opus a.m4a a.mp3 a.mp4 a.mov
  .DS_Store .build/x .swiftpm/x Project.xcodeproj/x Project.xcworkspace/x dist/app x.dmg
)
for p in "${IGNORED_PATHS[@]}"; do
  git check-ignore --no-index -q "$p" || fail ".gitignore does not ignore: $p"
done
BASELINE_PATHS=(
  AGENTS.md .env.example .gitignore README.md README.zh-CN.md
  docs/pipeline.md scripts/verify.sh scripts/build-app.sh
  fixtures/README.md fixtures/d3200-auth.synthetic.json
  fixtures/d3200-auth.bad-hex.json fixtures/d3200-auth.missing-field.json
  fixtures/seq-range.synthetic.json
  Package.swift LICENSE NOTICE
  Sources/OpenBeanKit/Binding.swift Tests/OpenBeanKitTests/BindingAuthTests.swift
)
for p in "${BASELINE_PATHS[@]}"; do
  if git check-ignore --no-index -q "$p"; then
    fail ".gitignore must not ignore baseline file: $p"
  fi
done
say ".gitignore covers sensitive/data/temp/media paths and keeps baseline files tracked"

say "==> [5/7] Repository-wide sensitive scan"
"$PYTHON_BIN" - <<'PY'
import os, re, sys

root = os.getcwd()
skip_dirs = {".git", ".build", ".swiftpm"}

forbidden_ext = (
    ".wav", ".ogg", ".opus", ".m4a", ".mp3", ".mp4", ".mov",
    ".sqlite", ".sqlite3", ".db", ".jsonl", ".log", ".pem", ".key",
    ".p12", ".pfx", ".cer", ".mobileprovision", ".dmg",
    ".tmp", ".bak", ".orig", ".rej",
)

def forbidden_path(rel):
    parts = rel.split("/")
    base = parts[-1]
    if base == ".env" or (base.startswith(".env.") and base != ".env.example"):
        return True
    if base == "d3200-auth.json":
        return True
    if base.startswith("auth") and base.endswith(".json"):
        return True
    if base.endswith(forbidden_ext):
        return True
    if any(p in ("logs", "tmp") for p in parts[:-1]):
        return True
    return False

email_re = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
email_allow = ("example.com", "example.invalid")

def check_email(line):
    hits = []
    for m in email_re.finditer(line):
        domain = m.group(0).rsplit("@", 1)[1].lower()
        if domain not in email_allow:
            hits.append(m)
    return hits

patterns = [
    ("abs-path", re.compile("/" + "Users" + "/|/" + "Volumes" + "/")),
    ("tilde-path", re.compile("~" + r"/(?!(?:Applications|\.local/share/beanmic|Library/Application Support/openbean)(?:/|\b))")),
    ("email", None),
    ("serial", re.compile(r"(?<![A-Za-z0-9])(?=[A-Z0-9]{16,}(?![A-Za-z0-9]))(?=[A-Z0-9]*[A-Z])(?=[A-Z0-9]*[0-9])[A-Z0-9]{16,}")),
    ("serial", re.compile(r"\bSN[:_-]?[A-Z0-9]{8,}\b")),
    ("private-id", re.compile(r"\b(?:cli|ou|on|oc|om)_[A-Za-z0-9]{8,}")),
    ("secret", re.compile(r"ghp_[A-Za-z0-9]{20,}")),
    ("secret", re.compile(r"gho_[A-Za-z0-9]{20,}")),
    ("secret", re.compile(r"github_pat_[A-Za-z0-9_]{20,}")),
    ("secret", re.compile(r"sk-[A-Za-z0-9_-]{20,}")),
    ("secret", re.compile(r"xox[baprs]-[A-Za-z0-9-]{10,}")),
    ("secret", re.compile(r"AKIA[0-9A-Z]{16}")),
    ("secret", re.compile(r"eyJ[A-Za-z0-9_-]{20,}")),
    ("secret", re.compile(r"AIza[0-9A-Za-z_-]{35}")),
    ("private-key", re.compile("-----BEGIN " + r"[A-Z ]*" + "PRIVATE KEY-----")),
    ("uuid", re.compile(r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b")),
    ("phone", re.compile(r"(?<![0-9A-Za-z_])1[3-9][0-9]{9}(?![0-9A-Za-z_])")),
    ("phone", re.compile(r"\+86[ -]?1[3-9][0-9]{9}")),
    ("placeholder", re.compile("{" + "{" + r"[^}]*" + "}" + "}")),
]
bt_base_suffix = "-0000-1000-8000-00805f9b34fb"

files = []
for dirpath, dirnames, filenames in os.walk(root):
    dirnames[:] = sorted(d for d in dirnames if d not in skip_dirs)
    for fn in sorted(filenames):
        if fn == ".git":
            continue
        full = os.path.join(dirpath, fn)
        rel = os.path.relpath(full, root)
        files.append((rel, full))

hits = []
counts = {}
for rel, full in files:
    if forbidden_path(rel):
        hits.append((rel, 0, "forbidden-file"))
        counts["forbidden-file"] = counts.get("forbidden-file", 0) + 1
        continue
    try:
        data = open(full, "rb").read()
    except OSError as exc:
        hits.append((rel, 0, f"unreadable:{exc}"))
        continue
    if b"\x00" in data[:8192]:
        hits.append((rel, 0, "binary"))
        counts["binary"] = counts.get("binary", 0) + 1
        continue
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        hits.append((rel, 0, "binary"))
        counts["binary"] = counts.get("binary", 0) + 1
        continue
    for lineno, line in enumerate(text.splitlines(), 1):
        for cat, rx in patterns:
            if cat == "email":
                matched = check_email(line)
                found = bool(matched)
            else:
                matched = list(rx.finditer(line))
                if cat == "uuid":
                    matched = [m for m in matched if not m.group(0).lower().endswith(bt_base_suffix)]
                found = bool(matched)
            if found:
                hits.append((rel, lineno, cat))
                counts[cat] = counts.get(cat, 0) + 1

if hits:
    for rel, lineno, cat in hits:
        loc = f"{rel}:{lineno}" if lineno else rel
        print(f"{loc} [{cat}]")
    sys.exit(f"FAIL: sensitive scan found {len(hits)} hit(s) across {len(files)} files")
print(f"sensitive scan: {len(files)} files scanned, 0 hits")
PY

say "==> [6/7] Fixtures positive/negative smoke assertions"
"$PYTHON_BIN" - <<'PY'
import json, re, sys

hex_re = re.compile(r"^[0-9a-fA-F]{64}$")

def parse_auth(obj):
    """Mirror Sources/OpenBeanKit/Binding.swift BindingCredentials parsing rules."""
    if not isinstance(obj, dict):
        return "not-json-object"
    acc = obj.get("accountId")
    if not isinstance(acc, str) or not acc or len(acc.encode("utf-8")) > 250:
        return "bad-accountId"
    hx = obj.get("bindingKeyHex")
    if not isinstance(hx, str):
        return "missing-bindingKeyHex"
    if not hex_re.match(hx):
        return "bad-bindingKeyHex"
    return "ok"

def load(name):
    with open(f"fixtures/{name}", encoding="utf-8") as fh:
        return json.load(fh)

positive = load("d3200-auth.synthetic.json")
assert parse_auth(positive) == "ok", "positive auth fixture must parse"
assert len(positive["accountId"].encode("utf-8")) <= 250
assert set(positive["bindingKeyHex"]) == {"0"}, "positive fixture key must be obvious zeros"
assert positive.get("email") == "synthetic@example.invalid"
assert positive["email"].endswith("@example.invalid")

assert parse_auth(load("d3200-auth.bad-hex.json")) == "bad-bindingKeyHex", "bad-hex fixture must be rejected"
assert parse_auth(load("d3200-auth.missing-field.json")) == "missing-bindingKeyHex", "missing-field fixture must be rejected"

seq = load("seq-range.synthetic.json")
ranges = [tuple(r) for r in seq["ranges"]]
assert ranges and all(0 <= a <= b for a, b in ranges)
assert all(ranges[i][1] < ranges[i + 1][0] for i in range(len(ranges) - 1)), "ranges must be sorted and disjoint"
assert sum(b - a + 1 for a, b in ranges) == seq["count"]
missing = seq["missing"]
covered = set()
for a, b in ranges:
    covered.update(range(a, b + 1))
expected_missing = [s for s in range(missing["start"], missing["start"] + missing["count"]) if s not in covered]
got_missing = []
for a, b in missing["ranges"]:
    got_missing.extend(range(a, b + 1))
assert expected_missing == got_missing, "missing ranges must match complement within window"
print("fixtures ok: 1 positive auth, 2 negative auth, 1 sequence-range")
PY

say "==> [7/7] swift test (offline)"
TEST_OUT="$(swift test 2>&1)" || { printf '%s\n' "$TEST_OUT" | tail -n 40 >&2; fail "swift test failed"; }
printf '%s\n' "$TEST_OUT" | grep -E 'Test run with .* passed' | tail -n 1
printf '%s\n' "$TEST_OUT" | grep -q 'Test run with .* passed' || fail "swift test did not report a passing run"

say "ALL CHECKS PASSED"
