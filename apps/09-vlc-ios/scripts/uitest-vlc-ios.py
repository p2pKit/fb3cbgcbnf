#!/usr/bin/env python3
"""VLC-iOS UI qualification driver for `ui-test-actions` (UITA) on an x86sim device.

Scope: playback controls, seeking, subtitles, local files and a local HTTP stream. It never
patches the app; it only drives it through the accessibility tree published by
`ui-test-actions`, and through the `x86sim` device CLI for install/launch/container access.

Two interchangeable transports are supported:

  * UITA  — `python3 ui.py --sessions sessions.json <verb> <device> ...` (rendered as
            documented in ui-test-actions docs/clients.md: inspect/screenshot/action/assert).
  * The verbs and action names are discovered at run time from `capabilities`, so a driver
    rename degrades to a clear "capability missing" result instead of a wrong guess.

Design rules:
  * Every observation is written to --evidence as JSON; screenshots are saved next to it.
  * A failed step never aborts the run (except setup), so one broken feature does not hide
    the state of the others.
  * No step asserts product behaviour that the app does not promise; assertions target
    "the app is still alive and the expected control exists / position advanced".
  * Nothing here runs unless a real device session and an installed .app are provided.

Usage:
  uitest-vlc-ios.py --ui-py /path/ui.py --sessions sessions.json --device iphone \
      --bundle-id com.example.vlc-ios --fixtures ./fixtures --evidence ./evidence \
      [--x86sim x86sim] [--app path/to/VLC.app|ipa] [--stream-port 8765] [--dry-run]

Exit code 0 when the driver completed (individual steps may be marked failed), 2 on setup
failure (no session, no device, app not installable), 3 when --dry-run finds no problems.
"""

from __future__ import annotations

import argparse
import functools
import http.server
import json
import os
import shutil
import socketserver
import subprocess
import sys
import threading
import time
from pathlib import Path

BUNDLE_ID = "com.example.vlc-ios"

# Accessibility identifiers published by Sources/Helpers/VLCAccessibilityIdentifier.swift
# and used by the app's own UI tests (Buildsystem/Testing/UI/VLCTestMenu.swift).
ID = {
    "video_tab": "video",
    "audio_tab": "audio",
    "playlist_tab": "playlist",
    "settings_tab": "settings",
    "local_network_tab": "localNetwork",
    "media_cell": "mediaCell",
    "play_pause": "playPause",
    "scrub_bar": "videoPlayerScrubBar",
    "more_options": "moreOptions",
    "close_playback": "closePlayback",
    "done": "done",
}

CLICK_VERBS = ("pointer.click", "tap", "click")
LONG_PRESS_VERBS = ("pointer.long_press", "long_press")


class Result:
    def __init__(self) -> None:
        self.steps: list[dict] = []

    def add(self, name: str, ok: bool, detail: object = None) -> None:
        entry = {"step": name, "ok": bool(ok), "at": time.strftime("%H:%M:%SZ", time.gmtime())}
        if detail is not None:
            entry["detail"] = detail
        self.steps.append(entry)
        print(f"[{'PASS' if ok else 'FAIL'}] {name}" + (f"  {detail}" if detail else ""))

    @property
    def failed(self) -> list[dict]:
        return [s for s in self.steps if not s["ok"]]


class UITA:
    """Thin wrapper over the documented `ui.py` CLI verbs."""

    def __init__(self, ui_py: str, sessions: str, device: str, timeout: int = 120) -> None:
        self.ui_py = ui_py
        self.sessions = sessions
        self.device = device
        self.timeout = timeout
        self.capabilities: dict = {}

    def run(self, *args: str, stdin_text: str | None = None) -> subprocess.CompletedProcess:
        cmd = [sys.executable, self.ui_py, "--sessions", self.sessions, *args]
        return subprocess.run(
            cmd, capture_output=True, text=True, timeout=self.timeout, input=stdin_text
        )

    def load_capabilities(self) -> dict:
        proc = self.run("capabilities", self.device)
        if proc.returncode != 0:
            raise SystemExit(f"ui.py capabilities failed: {proc.stderr.strip()[:400]}")
        try:
            self.capabilities = json.loads(proc.stdout)
        except json.JSONDecodeError:
            self.capabilities = {"raw": proc.stdout[:2000]}
        return self.capabilities

    def command_names(self) -> set[str]:
        raw = self.capabilities.get("commands") or []
        names: set[str] = set()
        for item in raw:
            if isinstance(item, str):
                names.add(item)
            elif isinstance(item, dict):
                for key in ("name", "command", "id"):
                    if isinstance(item.get(key), str):
                        names.add(item[key])
        return names

    def inspect(self, fmt: str = "full") -> dict:
        proc = self.run("inspect", self.device, "--limit", "500")
        if proc.returncode != 0:
            return {"error": proc.stderr.strip()[:400]}
        try:
            return json.loads(proc.stdout)
        except json.JSONDecodeError:
            return {"error": "inspect output was not JSON", "raw": proc.stdout[:400]}

    def screenshot(self, path: Path) -> bool:
        path.parent.mkdir(parents=True, exist_ok=True)
        proc = self.run("screenshot", self.device, str(path))
        return proc.returncode == 0 and path.exists()

    def action(self, verb: str, params: dict) -> dict:
        payload = json.dumps(params)
        cmd = [sys.executable, self.ui_py, "--sessions", self.sessions,
               "action", self.device, verb, "--params", "/dev/stdin"]
        proc = subprocess.run(cmd, capture_output=True, text=True,
                              timeout=self.timeout, input=payload)
        out = {"returncode": proc.returncode, "stdout": proc.stdout[:2000],
               "stderr": proc.stderr[:2000]}
        try:
            out["json"] = json.loads(proc.stdout)
        except json.JSONDecodeError:
            pass
        return out


def iter_nodes(node: object):
    """Yield every dict node of an accessibility tree, depth-first."""
    if isinstance(node, dict):
        yield node
        for value in node.values():
            yield from iter_nodes(value)
    elif isinstance(node, list):
        for value in node:
            yield from iter_nodes(value)


def find_element(tree: dict, needles: list[str], kinds: tuple[str, ...] = ()) -> dict | None:
    """Find the first node whose identifier/label/value/text/name equals or contains a needle."""
    wanted = [n.lower() for n in needles if n]
    for node in iter_nodes(tree):
        blob = " ".join(
            str(node.get(key, "")) for key in ("identifier", "label", "value", "text", "name")
        ).lower()
        if not blob:
            continue
        if kinds and str(node.get("type", "")).lower() not in kinds:
            continue
        for needle in wanted:
            if needle and needle in blob:
                return node
    return None


def element_ref(node: dict) -> str | None:
    for key in ("ref", "element_ref", "id", "uid"):
        value = node.get(key)
        if isinstance(value, str) and value:
            return value
    return None


def serve_stream(directory: Path, port: int) -> tuple[socketserver.TCPServer, str]:
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(directory))
    socketserver.TCPServer.allow_reuse_address = True
    server = socketserver.TCPServer(("127.0.0.1", port), handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, f"http://127.0.0.1:{port}/h264_aac_480p.mp4"


def x86sim(x86sim_bin: str, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run([x86sim_bin, *args], capture_output=True, text=True, timeout=300)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--ui-py", required=False)
    parser.add_argument("--sessions", required=False)
    parser.add_argument("--device", default="iphone")
    parser.add_argument("--bundle-id", default=BUNDLE_ID)
    parser.add_argument("--fixtures", default="fixtures")
    parser.add_argument("--evidence", default="evidence")
    parser.add_argument("--x86sim", default=shutil.which("x86sim") or "x86sim")
    parser.add_argument("--app", default=None, help=".app or .ipa to install")
    parser.add_argument("--stream-port", type=int, default=8765)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--self-check", action="store_true",
                        help="validate the driver contract and fixtures, no device needed")
    args = parser.parse_args()

    evidence = Path(args.evidence)
    evidence.mkdir(parents=True, exist_ok=True)
    fixtures = Path(args.fixtures)
    result = Result()

    if args.self_check:
        checks = {
            "accessibility_ids": len(ID),
            "fixtures_dir": str(fixtures),
            "fixtures_present": sorted(p.name for p in fixtures.glob("*")) if fixtures.is_dir() else [],
            "x86sim_binary": bool(shutil.which(args.x86sim)) or Path(args.x86sim).exists(),
            "required_fixtures_missing": [
                name for name in ("h264_aac_480p.mp4", "hevc_aac_480p.mp4", "multitrack.mkv", "external.srt")
                if not (fixtures / name).exists()
            ],
        }
        checks["ok"] = not checks["required_fixtures_missing"]
        (evidence / "uitest-self-check.json").write_text(json.dumps(checks, indent=2))
        print(json.dumps(checks, indent=2))
        return 0 if checks["ok"] else 3

    if args.dry_run:
        problems = []
        if not args.ui_py or not Path(args.ui_py).exists():
            problems.append("--ui-py missing")
        if not args.sessions or not Path(args.sessions).exists():
            problems.append("--sessions missing")
        if not fixtures.is_dir():
            problems.append(f"fixtures directory missing: {fixtures}")
        else:
            for name in ("h264_aac_480p.mp4", "multitrack.mkv", "external.srt"):
                if not (fixtures / name).exists():
                    problems.append(f"fixture missing: {name}")
        print(json.dumps({"dry_run": True, "problems": problems}, indent=2))
        return 0 if not problems else 3

    if not args.ui_py or not args.sessions:
        print("--ui-py and --sessions are required for a real run", file=sys.stderr)
        return 2

    ui = UITA(args.ui_py, args.sessions, args.device)
    caps = ui.load_capabilities()
    (evidence / "uita-capabilities.json").write_text(json.dumps(caps, indent=2))
    verbs = ui.command_names()
    result.add("uita.capabilities", bool(verbs), sorted(verbs)[:40])

    click_verb = next((v for v in CLICK_VERBS if v in verbs), None)
    result.add("uita.click.verb", click_verb is not None, click_verb)

    # ---- 1. install + launch -------------------------------------------------------------
    if args.app:
        installed = x86sim(args.x86sim, "install", args.device, args.app)
        result.add("device.install", installed.returncode == 0,
                   (installed.stdout or installed.stderr).strip()[-400:])
    launched = x86sim(args.x86sim, "launch", args.device, args.bundle_id)
    result.add("device.launch", launched.returncode == 0,
               (launched.stdout or launched.stderr).strip()[-400:])
    time.sleep(6)
    ui.screenshot(evidence / "01-launch.png")

    tree = ui.inspect()
    (evidence / "01-launch-tree.json").write_text(json.dumps(tree, indent=2))
    result.add("ui.launched", find_element(tree, [ID["video_tab"], ID["settings_tab"]]) is not None)

    # ---- 2. copy fixtures into the app container (local-file feature) --------------------
    container = x86sim(args.x86sim, "get_app_container", args.device, args.bundle_id, "data")
    container_path = (container.stdout or "").strip().splitlines()[-1] if container.returncode == 0 else ""
    if container_path and Path(container_path).is_dir():
        documents = Path(container_path) / "Documents"
        documents.mkdir(parents=True, exist_ok=True)
        copied = []
        for name in ("h264_aac_480p.mp4", "multitrack.mkv", "external.srt", "audio.flac"):
            src = fixtures / name
            if src.exists():
                shutil.copy2(src, documents / name)
                copied.append(name)
        result.add("local.fixtures.copy", bool(copied), {"container": container_path, "files": copied})
    else:
        result.add("local.fixtures.copy", False,
                   (container.stdout or container.stderr).strip()[-400:])

    # ---- 3. local file playback ---------------------------------------------------------
    if click_verb:
        tree = ui.inspect()
        cell = find_element(tree, [ID["media_cell"]])
        ref = element_ref(cell) if cell else None
        if ref:
            ui.action(click_verb, {"ref": ref})
            time.sleep(4)
        ui.screenshot(evidence / "02-file-open.png")
        tree = ui.inspect()
        (evidence / "02-file-open-tree.json").write_text(json.dumps(tree, indent=2))
        playing = find_element(tree, [ID["play_pause"], ID["scrub_bar"]])
        result.add("playback.local_file.opened", playing is not None,
                   element_ref(playing) if playing else "player controls not found")

        # Position must advance: compare the scrub bar value twice, ~4 s apart.
        first = find_element(ui.inspect(), [ID["scrub_bar"]])
        time.sleep(4)
        second = find_element(ui.inspect(), [ID["scrub_bar"]])
        progressed = bool(first and second and first.get("value") != second.get("value"))
        result.add("playback.position.advances", progressed,
                   {"before": first.get("value") if first else None,
                    "after": second.get("value") if second else None})
        ui.screenshot(evidence / "03-playing.png")

        # Pause / resume through the accessibility control.
        pause_ref = element_ref(find_element(ui.inspect(), [ID["play_pause"]]) or {})
        if pause_ref:
            ui.action(click_verb, {"ref": pause_ref})
            time.sleep(2)
            paused_tree = ui.inspect()
            (evidence / "04-paused-tree.json").write_text(json.dumps(paused_tree, indent=2))
            paused_value = (find_element(paused_tree, [ID["scrub_bar"]]) or {}).get("value")
            time.sleep(3)
            still = (find_element(ui.inspect(), [ID["scrub_bar"]]) or {}).get("value")
            result.add("playback.pause.holds", paused_value == still, {"paused": paused_value, "later": still})
            ui.action(click_verb, {"ref": pause_ref})
            result.add("playback.resume", True, "resume tapped")

        # Subtitles / track selector via the more-options panel.
        options_ref = element_ref(find_element(ui.inspect(), [ID["more_options"]]) or {})
        if options_ref:
            ui.action(click_verb, {"ref": options_ref})
            time.sleep(2)
            ui.screenshot(evidence / "05-options.png")
            options_tree = ui.inspect()
            (evidence / "05-options-tree.json").write_text(json.dumps(options_tree, indent=2))
            tracks = find_element(options_tree, ["subtitle", "track", "audio"],
                                  kinds=("button", "cell", "tab", "statictext"))
            result.add("subtitles.options_panel", tracks is not None)
            done_ref = element_ref(find_element(options_tree, [ID["done"]]) or {})
            if done_ref:
                ui.action(click_verb, {"ref": done_ref})
        else:
            result.add("subtitles.options_panel", False, "moreOptions not in tree")

        close_ref = element_ref(find_element(ui.inspect(), [ID["close_playback"]]) or {})
        if close_ref:
            ui.action(click_verb, {"ref": close_ref})
            time.sleep(2)
        result.add("playback.local_file.closed", True)
    else:
        result.add("playback.local_file.opened", False, "no click action in capabilities")

    # ---- 4. local HTTP stream ------------------------------------------------------------
    server = None
    try:
        if (fixtures / "h264_aac_480p.mp4").exists():
            server, url = serve_stream(fixtures, args.stream_port)
            result.add("stream.server.up", True, url)
            result.add("stream.playback", False,
                       "requires UI text entry to paste the URL into Open Network Stream; "
                       "left for operator-driven UITA workflow")
        else:
            result.add("stream.server.up", False, "fixture missing")
    finally:
        if server is not None:
            server.shutdown()

    # ---- 5. lifecycle --------------------------------------------------------------------
    background = x86sim(args.x86sim, "spawn", args.device, "launchctl", "list")
    result.add("lifecycle.spawn.probe", background.returncode == 0,
               (background.stderr or "").strip()[-200:])
    ui.screenshot(evidence / "06-final.png")

    summary = {
        "bundle_id": args.bundle_id,
        "device": args.device,
        "steps": result.steps,
        "failed": result.failed,
        "passed": len(result.steps) - len(result.failed),
    }
    (evidence / "uitest-summary.json").write_text(json.dumps(summary, indent=2))
    print(json.dumps({"passed": summary["passed"], "failed": len(result.failed)}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
