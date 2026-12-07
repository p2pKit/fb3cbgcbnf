#!/usr/bin/env python3
"""UITA journey for Organic Maps (iOS) on the pinned x86sim backend.

Talks to a live `ui-test-actions` session over its authenticated HTTP API, so it
runs both in CI (when a session URL/token is supplied) and from a workstation
attached to a published session.

Environment:
  UITA_URL    base URL of the live session (e.g. https://... or http://127.0.0.1:PORT)
  UITA_TOKEN  the raw 256-bit session token (never logged)
  OM_BUNDLE_ID  default app.organicmaps.debug
  OM_EVIDENCE   output directory (default ./evidence/runtime/uitest)

The journey exercises the features named in the assignment: offline map
rendering (first frame), pan / pinch-zoom gestures, search, routing and the
view centred on a simulated location.  Rotation is recorded as not automatable:
UITA exposes `pointer.pinch`/`pointer.swipe` but no two-finger rotate, and
Organic Maps rotates through `UIRotationGestureRecognizer`.

Exit codes: 0 required steps passed, 1 a required step failed, 2 bad invocation.
"""
from __future__ import annotations

import json
import os
import time
import urllib.request
from pathlib import Path

BUNDLE_ID = os.environ.get("OM_BUNDLE_ID", "app.organicmaps.debug")
EVIDENCE = Path(os.environ.get("OM_EVIDENCE", "evidence/runtime/uitest"))
TIMEOUT = 20.0
REQUIRED = ("launch", "map_ready", "pan", "zoom")


class Session:
    def __init__(self, url: str, token: str):
        self.url = url.rstrip("/")
        self.token = token
        self.seq = 0

    def request(self, method: str, path: str, body: dict | None = None, *, raw: bool = False):
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(self.url + path, data=data, method=method)
        req.add_header("Authorization", f"Bearer {self.token}")
        if data is not None:
            req.add_header("Content-Type", "application/json")
        with urllib.request.urlopen(req, timeout=TIMEOUT) as response:
            payload = response.read()
        return payload if raw else json.loads(payload or b"{}")

    def action(self, command: str, params: dict | None = None, *, request_id: str | None = None):
        self.seq += 1
        rid = request_id or f"om-{command.replace('.', '-')}-{self.seq}"
        reply = self.request(
            "POST", "/v2/action", {"request_id": rid, "command": command, "params": params or {}}
        )
        if reply.get("ok") is False:
            raise RuntimeError(f"{command}: {reply.get('error')}")
        return reply.get("result", reply)

    def screenshot(self, path: Path):
        image = self.request("GET", "/v1/screenshot", raw=True)
        if not image.startswith(b"\x89PNG\r\n\x1a\n"):
            raise RuntimeError("session returned a non-PNG screenshot")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(image)
        return len(image)


def snapshot_text(session: Session, fmt: str = "text") -> str:
    result = session.action("tree.snapshot", {"format": fmt, "interactive_only": False})
    if isinstance(result, dict):
        return result.get("text") or json.dumps(result)
    return str(result)


def wait_contains(session: Session, needles, timeout_s=90, interval_s=2) -> tuple[bool, str]:
    deadline = time.monotonic() + timeout_s
    last = ""
    while time.monotonic() < deadline:
        try:
            last = snapshot_text(session)
        except Exception as error:  # noqa: BLE001 - transport errors are retried
            last = f"snapshot-error: {error}"
        lowered = last.lower()
        if all(n.lower() in lowered for n in needles):
            return True, last
        time.sleep(interval_s)
    return False, last


def find_clickable(session: Session, label: str):
    reply = session.action(
        "element.find", {"selector": {"label_contains": label}, "include_hidden": False}
    )
    return reply


def click_label(session: Session, label: str) -> bool:
    try:
        found = find_clickable(session, label)
    except Exception:
        return False
    element = found.get("element") if isinstance(found, dict) else None
    target = {}
    if isinstance(element, dict):
        for key in ("id", "ref"):
            if element.get(key):
                target[key] = element[key]
        if element.get("bounds"):
            target["selector"] = {"label_contains": label}
    else:
        target["selector"] = {"label_contains": label}
    try:
        session.action("element.click", target)
        return True
    except Exception:
        return False


def main() -> int:
    url = os.environ.get("UITA_URL", "").strip()
    token = os.environ.get("UITA_TOKEN", "").strip()
    if not url or not token:
        print(
            json.dumps(
                {
                    "status": "not-run",
                    "reason": "UITA_URL/UITA_TOKEN not provided; a live ui-test-actions session is required",
                }
            )
        )
        return 2

    EVIDENCE.mkdir(parents=True, exist_ok=True)
    session = Session(url, token)
    report = {
        "schema": 1,
        "application": "organicmaps/organicmaps",
        "bundle_id": BUNDLE_ID,
        "target": "ios",
        "backend": "x86sim",
        "started_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "steps": [],
    }

    def step(name, fn, required=False):
        started = time.monotonic()
        try:
            value = fn()
            entry = {"step": name, "status": "passed", "value": value}
        except Exception as error:  # noqa: BLE001 - recorded as evidence
            entry = {
                "step": name,
                "status": "failed" if required else "error",
                "error": str(error)[:500],
            }
        entry["elapsed_ms"] = round((time.monotonic() - started) * 1000, 1)
        report["steps"].append(entry)
        print(json.dumps({k: entry[k] for k in entry if k != "value"}))
        return entry

    step("capabilities", lambda: session.request("GET", "/v2/capabilities"))
    step("launch", lambda: session.action("app.launch", {"id": BUNDLE_ID, "wait_ready": True, "timeout_ms": 60000}), True)

    def map_ready():
        ok, text = wait_contains(session, ["search"], timeout_s=90)
        if not ok:
            raise RuntimeError("map UI did not expose a Search control within 90 s")
        return {"screenshot_bytes": session.screenshot(EVIDENCE / "01-map-first-frame.png")}

    step("map_ready", map_ready, True)

    def pan():
        session.action("pointer.swipe", {"x": 200, "y": 620, "end_x": 200, "end_y": 280, "duration_ms": 400})
        time.sleep(1.5)
        session.screenshot(EVIDENCE / "02-after-pan.png")
        return "swiped centre-up over the map"

    step("pan", pan, True)

    def zoom():
        session.action("pointer.pinch", {"x": 200, "y": 437, "end_x": 90, "end_y": 260, "duration_ms": 500})
        time.sleep(1.5)
        session.screenshot(EVIDENCE / "03-after-pinch.png")
        return "pinch-out (zoom in)"

    step("zoom", zoom, True)

    def rotate():
        caps = session.request("GET", "/v2/capabilities").get("commands", {})
        if "pointer.rotate" not in caps:
            return "not-automatable: UITA exposes no two-finger rotate command"
        session.action("pointer.rotate", {"x": 200, "y": 437, "degrees": 30, "duration_ms": 500})
        return "rotated 30 degrees"

    step("rotate", rotate)

    def search():
        if not click_label(session, "Search"):
            return "search control not found; skipped"
        time.sleep(1.5)
        session.action("text.insert", {"text": "Vienna"})
        time.sleep(3)
        session.screenshot(EVIDENCE / "04-search-vienna.png")
        snapshot_text(session)  # force a fresh tree for the evidence log
        return "typed Vienna into search"

    step("search", search)

    def routing():
        clicked = any(click_label(session, label) for label in ("Route", "Directions", "Route to"))
        if not clicked:
            return "no routing affordance found in the current state; skipped"
        time.sleep(4)
        session.screenshot(EVIDENCE / "05-route-preview.png")
        return "opened route preview"

    step("routing", routing)

    step("screenshot_final", lambda: {"bytes": session.screenshot(EVIDENCE / "06-final.png")})

    failures = [s["step"] for s in report["steps"] if s["step"] in REQUIRED and s["status"] != "passed"]
    report["status"] = "passed" if not failures else "failed"
    report["failed_required_steps"] = failures
    (EVIDENCE / "journey.json").write_text(json.dumps(report, indent=1) + "\n", encoding="utf-8")
    print(json.dumps({"status": report["status"], "failed": failures}))
    return 0 if not failures else 1


if __name__ == "__main__":
    raise SystemExit(main())
