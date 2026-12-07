#!/usr/bin/env python3
"""Generic WKWebView probe for any browser-like iOS app driven through ui-test-actions.

Used when the application under test cannot be built but a sibling/reference
browser from the same repository can (Firefox for iOS → SampleBrowser, the
WebEngine reference implementation). It makes no assumption about the app's
identifier scheme: it locates the first address/search field by role or by a
name containing "address"/"url", types the fixture URL, submits, and looks for
the fixture marker in the accessibility tree.

Outputs results.json / summary.md into --out-dir.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import time
from pathlib import Path

RESULTS: list[dict] = []


def record(name, status, detail=""):
    RESULTS.append({"name": name, "status": status, "detail": detail})
    print(f"[{status}] {name}: {detail}", flush=True)


def load_sdk():
    sdk = os.environ.get("UITA_SDK_DIR")
    if not sdk:
        record("harness", "BLOCKED", "UITA_SDK_DIR unset")
        return None
    sys.path.insert(0, sdk)
    try:
        from ui_sdk import LiveUI  # type: ignore
        return LiveUI
    except Exception as error:  # noqa: BLE001
        record("harness", "BLOCKED", f"sdk import: {type(error).__name__}: {error}")
        return None


def nodes_of(payload):
    out, stack = [], []
    for key in ("nodes", "elements", "tree"):
        if isinstance(payload.get(key), list):
            stack = list(payload[key])
            break
    while stack:
        node = stack.pop(0)
        if not isinstance(node, dict):
            continue
        out.append(node)
        for key in ("children", "nodes", "elements"):
            if isinstance(node.get(key), list):
                stack = list(node[key]) + stack
    return out


def text_of(nodes):
    parts = []
    for n in nodes:
        for key in ("label", "name", "text", "value", "title"):
            v = n.get(key)
            if isinstance(v, str) and v.strip():
                parts.append(v.strip())
    return "\n".join(parts)


def find_field(nodes):
    want_roles = {"textfield", "searchfield", "combobox"}
    for n in nodes:
        role = (n.get("role") or "").lower()
        ident = " ".join(str(n.get(k, "")) for k in ("identifier", "id"))
        label = " ".join(str(n.get(k, "")) for k in ("label", "name", "value"))
        if role in want_roles:
            return n
        if re.search(r"address|url|search", ident + " " + label, re.I) and n.get("ref"):
            return n
    return None


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out-dir", required=True)
    args = ap.parse_args()
    out = Path(args.out_dir)
    out.mkdir(parents=True, exist_ok=True)

    LiveUI = load_sdk()
    if LiveUI is None:
        (out / "results.json").write_text(json.dumps(RESULTS, indent=2))
        return 0

    conn = os.environ.get("UITA_CONNECTION_FILE")
    token = os.environ.get("UITA_TOKEN_FILE")
    base = os.environ.get("FIXTURE_BASE_URL", "http://127.0.0.1:8765").rstrip("/")
    try:
        live = LiveUI.open(Path(conn), Path(token))
        record("session", "PASS", "connected")
    except Exception as error:  # noqa: BLE001
        record("session", "BLOCKED", f"{type(error).__name__}: {error}")
        (out / "results.json").write_text(json.dumps(RESULTS, indent=2))
        return 0

    def snapshot():
        try:
            return live.inspect(format="compact", limit=400)
        except TypeError:
            return live.inspect(limit=400)

    def settle(s=0.8):
        try:
            live.settle()
        except Exception:  # noqa: BLE001
            time.sleep(s)

    time.sleep(4)
    snap = snapshot()
    nodes = nodes_of(snap)
    (out / "first-screen.png").write_bytes(live.screenshot())
    record("launch", "PASS" if nodes else "FAIL", f"{len(nodes)} accessibility nodes")

    field = find_field(nodes)
    if not field or not field.get("ref"):
        record("address-field", "SKIP", "no address/search field exposed in the tree")
        (out / "results.json").write_text(json.dumps(RESULTS, indent=2))
        return 0
    record("address-field", "PASS", f"role={field.get('role')} label={field.get('label') or field.get('name')}")

    url = f"{base}/index.html"
    try:
        live.click(ref=field["ref"])
        settle()
        try:
            live.action("text.replace", {"text": url})
        except Exception:  # noqa: BLE001
            live.action("text.insert", {"text": url})
        live.action("keyboard.press", {"keys": ["return"]})
        settle(2.0)
    except Exception as error:  # noqa: BLE001
        record("navigate", "FAIL", f"{type(error).__name__}: {error}")
        (out / "results.json").write_text(json.dumps(RESULTS, indent=2))
        return 0

    deadline = time.time() + 40
    seen = ""
    while time.time() < deadline:
        seen = text_of(nodes_of(snapshot()))
        if "Qualification fixture index" in seen or "FIXTURE-READY" in seen:
            break
        time.sleep(1.5)

    (out / "after-navigate.png").write_bytes(live.screenshot())
    ok = "Qualification fixture index" in seen or "FIXTURE-READY" in seen
    record("navigate", "PASS" if ok else "FAIL",
           "fixture rendered" if ok else f"fixture marker not seen; text sample: {seen[:180]!r}")

    # JavaScript probe: open the self-testing page and read its PASS/FAIL lines.
    url = f"{base}/js.html"
    try:
        f2 = find_field(nodes_of(snapshot()))
        if f2 and f2.get("ref"):
            live.click(ref=f2["ref"])
            settle()
            try:
                live.action("text.replace", {"text": url})
            except Exception:  # noqa: BLE001
                live.action("text.insert", {"text": url})
            live.action("keyboard.press", {"keys": ["return"]})
            settle(2.0)
            deadline = time.time() + 45
            js_text = ""
            while time.time() < deadline:
                js_text = text_of(nodes_of(snapshot()))
                if "FIXTURE-READY" in js_text and ("PASS " in js_text or "FAIL " in js_text):
                    break
                time.sleep(1.5)
            (out / "js-page.png").write_bytes(live.screenshot())
            parsed = re.findall(r"^(PASS|FAIL) ([A-Za-z0-9_.:-]+)", js_text, re.M)
            passed = sum(1 for s, _ in parsed if s == "PASS")
            failed = sum(1 for s, _ in parsed if s == "FAIL")
            record("javascript", "PASS" if parsed and failed == 0 else ("FAIL" if parsed else "SKIP"),
                   f"{passed} passed / {failed} failed" if parsed else "no PASS/FAIL lines exposed")
            (out / "js-results.txt").write_text(js_text, encoding="utf-8")
        else:
            record("javascript", "SKIP", "address field not found on second probe")
    except Exception as error:  # noqa: BLE001
        record("javascript", "FAIL", f"{type(error).__name__}: {error}")

    (out / "results.json").write_text(json.dumps(RESULTS, indent=2))
    lines = ["# Generic WKWebView probe", "", "| Check | Status | Detail |", "| --- | --- | --- |"]
    for r in RESULTS:
        lines.append(f"| {r['name']} | {r['status']} | {r['detail'][:200].replace('|', '/')} |")
    (out / "summary.md").write_text("\n".join(lines) + "\n")
    try:
        live.close_session()
    except Exception:  # noqa: BLE001
        pass
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
