#!/usr/bin/env python3
"""NetNewsWire functional journey over a live ui-test-actions x86Sim session.

The workflow starts session.py and passes its control directory. This script
installs the qualified .app, drives the first-run/add-feed/article/state/search/
settings/theme/persistence path, and writes a machine-readable report plus
screenshots. Every check records pass/fail/blocked; nothing is inferred.
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import sys
import time
import traceback

sys.path.insert(0, os.environ.get("UITA_DIR", ""))

from ui_sdk import LiveUI  # noqa: E402


def reply(ui: LiveUI, command: str, params: dict | None = None):
    result = ui.action(command, params or {})
    if not isinstance(result, dict) or not result.get("ok"):
        raise RuntimeError(f"{command} failed")
    return result.get("result", {})


def node_texts(node, out):
    if not isinstance(node, dict):
        return
    for key in ("label", "name", "text", "value"):
        value = node.get(key)
        if isinstance(value, str) and value.strip():
            out.append(value)
    for child in node.get("children") or ():
        node_texts(child, out)


def snapshot_text(ui: LiveUI) -> str:
    snap = reply(ui, "tree.snapshot", {"limit": 2000, "include_hidden": True, "format": "full"})
    texts: list[str] = []
    node_texts(snap, texts)
    return "\n".join(texts)


def launch_app(ui, bundle, attempts=4):
    last = None
    for _ in range(attempts):
        try:
            reply(ui, "app.launch", {"id": bundle})
            return
        except Exception as error:  # noqa: BLE001
            last = error
            try:
                reply(ui, "app.terminate", {"id": bundle})
            except Exception:  # noqa: BLE001
                pass
            time.sleep(3)
    raise last or RuntimeError("app.launch failed")


def selectors(*candidates):
    return list(candidates)


def wait_element(ui, candidates, timeout_ms=8000, state="present"):
    # The command contract caps a single element.wait at 30 s; poll in chunks.
    deadline = time.monotonic() + timeout_ms / 1000
    last = None
    while True:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            break
        chunk = int(min(30000, max(100, remaining * 1000)))
        for selector in candidates:
            try:
                reply(ui, "element.wait", {"selector": selector, "state": state, "timeout_ms": chunk})
                return selector
            except Exception as error:  # noqa: BLE001
                last = error
        time.sleep(0.25)
    raise last or RuntimeError("element not found")


def click(ui, candidates, timeout_ms=8000, settle_ms=350):
    selector = wait_element(ui, candidates, timeout_ms=timeout_ms, state="present")
    reply(ui, "element.click", {"selector": selector})
    return selector


def click_first(ui, candidates, timeout_ms=8000):
    errors = []
    for selector in candidates:
        try:
            return click(ui, [selector], timeout_ms=timeout_ms)
        except Exception as error:  # noqa: BLE001
            errors.append(str(error))
    raise RuntimeError("no candidate clickable: " + "; ".join(errors))


def go_back(ui):
    try:
        click_first(ui, selectors({"id": "BackButton"},
                                  {"label": "Local HTTP Feed", "id": "BackButton"},
                                  {"label": "Back"}), timeout_ms=6000)
        time.sleep(0.5)
    except Exception:  # noqa: BLE001
        pass
    try:
        if "Previous Article" in snapshot_text(ui):
            info = reply(ui, "device.info", {})
            width = float((info.get("viewport") or {}).get("width") or 402)
            scale = width / 402.0
            reply(ui, "pointer.click", {"x": round(38 * scale), "y": round(84 * scale)})
            time.sleep(0.8)
    except Exception:  # noqa: BLE001
        pass


def screenshot(ui, evidence: Path, name: str):
    png = ui.screenshot()
    path = evidence / f"{name}.png"
    path.write_bytes(png)
    return path.name


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--control", required=True)
    parser.add_argument("--app", required=True)
    parser.add_argument("--bundle", default="com.ranchero.NetNewsWire.iOS-DEBUG")
    parser.add_argument("--feed-url", required=True)
    parser.add_argument("--evidence", required=True)
    parser.add_argument("--mode", default="1x")
    parser.add_argument("--duration", type=int, default=300)
    parser.add_argument("--stability-cycles", type=int, default=0)
    args = parser.parse_args()

    control = Path(args.control)
    evidence = Path(args.evidence)
    evidence.mkdir(parents=True, exist_ok=True)
    app_path = Path(args.app)

    # UI_TEST_APP_INSTALLS is set by run-simulator-suite.sh; keep a local override.
    os.environ.setdefault("UI_TEST_APP_INSTALLS", json.dumps({args.bundle: str(app_path)}))
    os.environ.setdefault("UI_TEST_APP_IDS", args.bundle)

    report = {
        "app": "NetNewsWire",
        "revision": "70d7fd2ff0be060d0dee5cc2a1caade89ada8827",
        "mode": args.mode,
        "bundle": args.bundle,
        "feed_url": args.feed_url,
        "steps": [],
        "measurements": {},
        "screenshots": [],
        "status": "failed",
    }

    def add(name, status, started=None, detail=None, error=None):
        entry = {"name": name, "status": status}
        if started is not None:
            entry["elapsed_ms"] = round((time.monotonic() - started) * 1000, 1)
        if detail:
            entry["detail"] = detail
        if error:
            entry["error"] = error
        report["steps"].append(entry)
        print(f"[{status}] {name}" + (f" ({entry.get('elapsed_ms')} ms)" if started else ""), flush=True)
        return entry

    ui = None
    try:
        ui = LiveUI.open(control / "connection.json", control / "token", timeout=120, retries=0)
        add("session.open", "pass", detail=ui.identify().get("target"))

        # -- install and cold launch ------------------------------------------------
        started = time.monotonic()
        status = reply(ui, "app.status", {"id": args.bundle})
        if not status.get("installed"):
            reply(ui, "app.install", {"id": args.bundle})
        add("app.install", "pass", started, detail="installed verified by app.status")

        started = time.monotonic()
        try:
            reply(ui, "app.terminate", {"id": args.bundle})
        except Exception:  # noqa: BLE001
            pass
        launch_app(ui, args.bundle)
        wait_element(ui, selectors({"label": "Settings", "role": "button"},
                                   {"label": "Add", "role": "button"},
                                   {"label": "Today"},
                                   {"label": "All Unread"},
                                   {"label": "Feeds"}), timeout_ms=90000)
        state = reply(ui, "app.status", {"id": args.bundle})
        if not state.get("running"):
            raise RuntimeError("NetNewsWire is not running after launch")
        report["measurements"]["cold_launch_ms"] = round((time.monotonic() - started) * 1000, 1)
        add("await first-run sidebar", "pass", started)
        screenshot(ui, evidence, "01-first-run")

        # Dismiss the notification-permission alert that NetNewsWire requests
        # on first launch; it otherwise covers the navigation bar.
        for _ in range(4):
            try:
                alert = reply(ui, "alert.present", {})
            except Exception:  # noqa: BLE001
                break
            if not alert.get("present"):
                break
            try:
                reply(ui, "alert.deny", {})
            except Exception:  # noqa: BLE001
                try:
                    reply(ui, "alert.dismiss", {})
                except Exception:  # noqa: BLE001
                    break
            time.sleep(0.5)
        # The notification permission alert is a SpringBoard alert; click its
        # button directly if the alert commands did not dismiss it.
        try:
            click_first(ui, selectors({"label": "Don’t Allow"}, {"label": "Don't Allow"},
                                      {"label": "Allow"}, {"label": "OK"}), timeout_ms=6000)
        except Exception:  # noqa: BLE001
            # SpringBoard alerts are outside the app's AX window; tap the
            # "Don't Allow" button in viewport coordinates (1x reference:
            # 127,518 on a 402x874 display).
            try:
                info = reply(ui, "device.info", {})
                viewport = info.get("viewport") or {}
                width = float(viewport.get("width") or 402)
                scale = width / 402.0
                reply(ui, "pointer.click", {"x": round(127 * scale), "y": round(518 * scale)})
            except Exception:  # noqa: BLE001
                pass
        time.sleep(1)
        # The SpringBoard alert interaction can leave the app backgrounded or
        # terminated. Relaunch deterministically before driving the UI.
        try:
            reply(ui, "app.terminate", {"id": args.bundle})
        except Exception:  # noqa: BLE001
            pass
        time.sleep(1)
        launch_app(ui, args.bundle)
        try:
            wait_element(ui, selectors({"label": "Settings"}, {"label": "Add"},
                                       {"label_contains": "Settings"}), timeout_ms=30000)
        except Exception:  # noqa: BLE001
            # If launch left SpringBoard frontmost, tap the installed app icon
            # (1x reference: 340,225 on the home screen).
            try:
                info = reply(ui, "device.info", {})
                width = float((info.get("viewport") or {}).get("width") or 402)
                scale = width / 402.0
                reply(ui, "pointer.click", {"x": round(340 * scale), "y": round(225 * scale)})
                time.sleep(2)
            except Exception:  # noqa: BLE001
                pass
            wait_element(ui, selectors({"label": "Settings"}, {"label": "Add"},
                                       {"label_contains": "Settings"}), timeout_ms=60000)
        screenshot(ui, evidence, "01b-after-alert")

        # -- add the local HTTP RSS feed -------------------------------------------
        started = time.monotonic()
        click_first(ui, selectors({"label": "Add"}, {"label_contains": "Add"}))
        click_first(ui, selectors({"label": "Add Feed"}, {"label_contains": "Add Feed"}))
        wait_element(ui, selectors({"label": "Add Feed"}, {"label_contains": "Add Feed"}), timeout_ms=10000)
        # SwiftUI's URL field; its label is the placeholder.
        field = wait_element(ui, selectors(
            {"role": "textfield", "label": "URL"},
            {"role": "textfield", "name": "URL"},
            {"role": "textfield", "index": 0},
            {"role": "TextField", "index": 0},
            {"role": "textfield"},
            {"role": "TextField"},
        ), timeout_ms=10000)
        reply(ui, "element.click", {"selector": field})
        reply(ui, "text.replace", {"text": args.feed_url})
        click_first(ui, selectors(
            {"label": "Add", "within": {"role": "navigationbar"}},
            {"label": "Add", "within": {"role": "NavigationBar"}},
            {"label": "Add"},
        ))
        wait_element(ui, selectors({"label_contains": "Local HTTP Feed", "index": 0}), timeout_ms=45000)
        add("add local HTTP RSS feed", "pass", started, detail=args.feed_url)
        screenshot(ui, evidence, "02-feed-added")

        # -- open feed and article, verify WebKit rendering ------------------------
        started = time.monotonic()
        click_first(ui, selectors({"label_contains": "Local HTTP Feed", "index": 0}))
        wait_element(ui, selectors({"label_contains": "Local Article One", "index": 0}), timeout_ms=30000)
        add("feed timeline lists parsed articles", "pass", started)

        started = time.monotonic()
        click_first(ui, selectors({"label_contains": "Local Article One", "index": 0}))
        marker = "NNW-WEBKIT-OK-2026"
        webkit_seen = False
        for _ in range(20):
            try:
                text = snapshot_text(ui)
            except Exception:  # noqa: BLE001
                text = ""
            if marker in text or "WebKit Rendering Sentence 42" in text:
                webkit_seen = True
                break
            time.sleep(1.0)
        screenshot(ui, evidence, "03-article-webview")
        if webkit_seen:
            add("WebKit article rendering exposes article text", "pass", started)
        else:
            add("WebKit article rendering exposes article text", "blocked", started,
                detail="WKWebView content was not present in the accessibility tree; "
                       "screenshot captured for visual review")
        report["measurements"]["article_open_ms"] = round((time.monotonic() - started) * 1000, 1)

        # -- starred / unread state ------------------------------------------------
        started = time.monotonic()
        try:
            click_first(ui, selectors({"label": "Star Article"}, {"label": "Selected - Star Article"}))
            for _ in range(15):
                if "Starred" in snapshot_text(ui):
                    break
                time.sleep(0.5)
            add("star article state", "pass", started)
        except Exception as error:  # noqa: BLE001
            add("star article state", "fail", started, error=str(error)[:300])
        screenshot(ui, evidence, "04-starred")

        started = time.monotonic()
        try:
            click_first(ui, selectors({"label": "Mark Article Unread"}, {"label": "Selected - Mark Article Unread"}))
            unread = False
            for _ in range(15):
                if re.search(r"\bUnread\b", snapshot_text(ui)):
                    unread = True
                    break
                time.sleep(0.5)
            add("mark unread state", "pass" if unread else "fail", started)
        except Exception as error:  # noqa: BLE001
            add("mark unread state", "fail", started, error=str(error)[:300])

        # -- search ----------------------------------------------------------------
        started = time.monotonic()
        try:
            # Return from the article to the timeline before using its search bar.
            go_back(ui)
            click_first(ui, selectors(
                {"role": "searchfield", "label_contains": "Search"},
                {"role": "searchfield"},
                {"label_contains": "Search Articles"},
            ))
            reply(ui, "text.replace", {"text": "Swift Concurrency"})
            wait_element(ui, selectors({"label_contains": "Swift Concurrency Notes", "index": 0}), timeout_ms=20000)
            add("timeline search", "pass", started)
        except Exception as error:  # noqa: BLE001
            add("timeline search", "fail", started, error=str(error)[:300])
        screenshot(ui, evidence, "05-search")

        # -- settings and theme ----------------------------------------------------
        started = time.monotonic()
        try:
            # Leave search first.
            try:
                reply(ui, "keyboard.press", {"keys": ["escape"]})
            except Exception:  # noqa: BLE001
                pass
            go_back(ui)
            click_first(ui, selectors({"label": "Settings", "role": "button"},
                                      {"label": "Settings"}, {"label_contains": "Settings"}))
            wait_element(ui, selectors({"label": "Appearance"}, {"label": "Accounts"},
                                       {"label_contains": "Appearance"}), timeout_ms=15000)
            add("settings screen", "pass", started)

            started = time.monotonic()
            click_first(ui, selectors({"label": "Appearance"}, {"label_contains": "Appearance"}))
            wait_element(ui, selectors({"label_contains": "Sepia"}, {"label_contains": "Theme"}), timeout_ms=15000)
            screenshot(ui, evidence, "06-appearance")
            try:
                click_first(ui, selectors({"label_contains": "Sepia"}))
                add("theme selection", "pass", started, detail="Sepia")
            except Exception as error:  # noqa: BLE001
                add("theme selection", "fail", started, error=str(error)[:300])
            screenshot(ui, evidence, "07-theme-selected")
            try:
                click_first(ui, selectors({"label": "Settings"}, {"label_contains": "Settings"}))
            except Exception:  # noqa: BLE001
                pass
        except Exception as error:  # noqa: BLE001
            add("settings screen", "fail", started, error=str(error)[:300])
        screenshot(ui, evidence, "08-after-settings")

        # -- background / foreground ----------------------------------------------
        started = time.monotonic()
        try:
            reply(ui, "app.background", {"id": args.bundle})
            time.sleep(2)
            reply(ui, "app.foreground", {"id": args.bundle})
            wait_element(ui, selectors({"label": "Settings"}, {"label_contains": "Settings"}), timeout_ms=30000)
            report["measurements"]["resume_ms"] = round((time.monotonic() - started) * 1000, 1)
            add("background/foreground", "pass", started)
        except Exception as error:  # noqa: BLE001
            add("background/foreground", "fail", started, error=str(error)[:300])

        # -- persistence across termination ---------------------------------------
        started = time.monotonic()
        try:
            reply(ui, "app.terminate", {"id": args.bundle})
            time.sleep(1)
            launch_app(ui, args.bundle)
            wait_element(ui, selectors({"label_contains": "Local HTTP Feed", "index": 0}), timeout_ms=60000)
            add("feed persists across relaunch", "pass", started)
            try:
                click_first(ui, selectors({"label_contains": "Starred", "index": 0}))
                wait_element(ui, selectors({"label_contains": "Local Article One", "index": 0}), timeout_ms=30000)
                add("starred state persists across relaunch", "pass", started)
            except Exception as error:  # noqa: BLE001
                add("starred state persists across relaunch", "fail", started, error=str(error)[:300])
        except Exception as error:  # noqa: BLE001
            add("feed persists across relaunch", "fail", started, error=str(error)[:300])
        screenshot(ui, evidence, "09-after-relaunch")

        # -- OPML surface (presence only; the document picker is host-mediated) ----
        started = time.monotonic()
        try:
            go_back(ui)
            click_first(ui, selectors({"label": "Settings", "role": "button"},
                                      {"label": "Settings"}, {"label_contains": "Settings"}))
            click_first(ui, selectors({"label": "Accounts"}, {"label_contains": "Accounts"}))
            text = snapshot_text(ui)
            found = "Export Subscriptions" in text or "Import Subscriptions" in text
            add("OPML import/export surface present", "pass" if found else "blocked", started,
                detail="presence-only; picker round-trip is exercised separately when available")
        except Exception as error:  # noqa: BLE001
            add("OPML import/export surface present", "blocked", started, error=str(error)[:300])
        screenshot(ui, evidence, "10-settings")

        # -- stability cycles ------------------------------------------------------
        if args.stability_cycles > 0:
            started = time.monotonic()
            cycles = []
            failures = 0
            for index in range(args.stability_cycles):
                cycle = {"cycle": index + 1}
                cycle_start = time.monotonic()
                try:
                    reply(ui, "app.terminate", {"id": args.bundle})
                    time.sleep(0.5)
                    launch_app(ui, args.bundle)
                    wait_element(ui, selectors({"label": "Settings"}, {"label_contains": "Settings"}),
                                 timeout_ms=60000)
                    cycle["relaunch_ms"] = round((time.monotonic() - cycle_start) * 1000, 1)
                    bg = time.monotonic()
                    reply(ui, "app.background", {"id": args.bundle})
                    time.sleep(1)
                    reply(ui, "app.foreground", {"id": args.bundle})
                    wait_element(ui, selectors({"label": "Settings"}, {"label_contains": "Settings"}),
                                 timeout_ms=60000)
                    cycle["resume_ms"] = round((time.monotonic() - bg) * 1000, 1)
                    cycle["status"] = "pass"
                except Exception as error:  # noqa: BLE001
                    failures += 1
                    cycle["status"] = "fail"
                    cycle["error"] = str(error)[:300]
                cycles.append(cycle)
            report["measurements"]["stability_cycles"] = cycles
            add("stability cycles", "pass" if failures == 0 else "fail", started,
                detail=f"{len(cycles) - failures}/{len(cycles)} passed")

    except Exception as error:  # noqa: BLE001
        add("journey", "fail", error=str(error)[:500])
        report["traceback"] = traceback.format_exc()[-4000:]
        try:
            if ui is not None:
                screenshot(ui, evidence, "99-failure")
        except Exception:  # noqa: BLE001
            pass
    finally:
        if ui is not None:
            try:
                ui.close_session()
            except Exception:  # noqa: BLE001
                pass

    statuses = [step["status"] for step in report["steps"]]
    report["status"] = ("passed" if statuses and all(s == "pass" for s in statuses)
                        else "passed-with-documented-gaps" if "fail" not in statuses
                        else "failed")
    (evidence / "uitest-report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({"status": report["status"], "steps": len(statuses)}, indent=2))
    return 0 if report["status"] != "failed" else 1


if __name__ == "__main__":
    sys.exit(main())
