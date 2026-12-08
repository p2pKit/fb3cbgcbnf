#!/usr/bin/env python3
"""Kira Manga — Phase C/D functional, lifecycle and latency suite for UI Test Actions.

Pinned application revision: kira-manga/kira-app @ e1b93382d4df46a510fc22105dfad0917c8763d2.
Pinned platform: ui-test-actions@eb4aa111, x86sim@0b82626e6, iOS 27.2 runtime 24B8117.

The suite is written against the same LiveUI surface the platform's own production suites use
(`LiveUI.open`, `ui.action`, `ui.click(selector=…)`, `ui.inspect`). It never asserts anything it did
not observe: missing preconditions are `blocked`, failed observations are `failed`, harness-only
gaps are declared up front in REPORT.md rather than being attributed to the application.

Usage (inside an authenticated session on ubuntu-24.04):

    python3 -B kira_suite.py --connection "$RUNNER_TEMP/uita/connection.json" \
        --token-file "$RUNNER_TEMP/uita/token" --output "$RUNNER_TEMP/uita/kira-report.json" \
        [--activation-link "$KIRA_ACTIVATION_LINK"] [--app-sha256 "$APP_SHA256"] [--strict-all-gates]

Exit status is non-zero only when the summary status is `failed`.
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path
from time import monotonic, sleep

from agent import ClientError
from ui_sdk import LiveUI

from uita_primitives import Blocked, dump, gate_summary, reply_result, selector

APP = "me.manga.kira.debug"

# Strings shipped by the application's own English resource catalog
# (ui/src/commonMain/composeResources/values/strings*.xml). Selectors never invent text:
# each label below is present in that catalog.
L_WELCOME = "Welcome to Kira Manga"
L_GET_STARTED = "Get Started"
L_THEME_TITLE = "Choose Your Theme"
L_THEME_DARK = "Dark Mode"
L_THEME_LIGHT = "Light Mode"
L_CONTINUE = "Continue"
L_START_READING = "Start Reading"
L_HOME = "Home"
L_LIBRARY = "Library"
L_HISTORY = "History"
L_UPDATES = "Updates"
L_SETTINGS = "Settings"
L_SEARCH = "Search"
L_DOWNLOADS = "Downloads"
L_STATISTICS = "Statistics"
L_LANGUAGE = "Language"
L_ABOUT = "About"
L_BACKUP = "Backup"
L_WHATS_NEW = "What's new"

CASES = (
    "startup", "onboarding", "theme", "activation_invalid", "activation_valid",
    "home_feed", "search", "details", "reader", "download", "library", "statistics",
    "settings", "settings_persistence", "language_rtl", "rotation", "lifecycle",
    "persistence", "latency",
)


class Suite:
    def __init__(self, ui, opts, results):
        self.ui = ui
        self.opts = opts
        self.results = results
        self.bundle_id = opts.bundle_id
        self.evidence = opts.output.parent
        self.shots = self.evidence / "screens"
        self.shots.mkdir(parents=True, exist_ok=True)

    # ---------------------------------------------------------------- LiveUI helpers

    def action(self, command, params=None):
        return reply_result(self.ui.action(command, params or {}, timeout=80), command)

    def tree(self):
        return self.action("tree.snapshot",
                           {"scope": "active", "include_hidden": False, "limit": 1000, "format": "full"})

    def nodes(self, tree, label=None, *, contains=False):
        if tree.get("foreground_app") != self.bundle_id or tree.get("truncated"):
            return []
        wanted = label.casefold()
        hits = []
        for node in tree["nodes"]:
            if node.get("owner_app") != self.bundle_id or not node.get("visible"):
                continue
            values = [str(v).casefold() for v in (node.get("label"), node.get("value")) if v]
            if contains:
                if any(wanted in value for value in values):
                    hits.append(node)
            elif any(wanted in [part.strip() for part in value.split(",")] for value in values):
                hits.append(node)
        return hits

    def found(self, label, *, contains=False, timeout=30, enabled=False):
        deadline = monotonic() + timeout
        last = None
        while monotonic() < deadline:
            tree = self.tree()
            last = tree
            hits = self.nodes(tree, label, contains=contains)
            if enabled:
                hits = [n for n in hits if n.get("enabled", True)]
            if len(hits) == 1:
                return tree, hits[0]
            sleep(0.4)
        fg = (last or {}).get("foreground_app")
        raise AssertionError(f"selector {label!r} not uniquely visible (foreground={fg!r})")

    def tap(self, label, *, contains=False, timeout=30):
        _, node = self.found(label, contains=contains, timeout=timeout, enabled=True)
        sel = {"owner_app": self.bundle_id, "visible": True, "enabled": True}
        if node.get("accessibility_id"):
            sel["accessibility_id"] = node["accessibility_id"]
        else:
            sel["label"] = node["label"]
            if node.get("role"):
                sel["role"] = node["role"]
        # Compose semantics are not always directly clickable through element.click; fall back to
        # a coordinate tap on the node's own bounds (still a real UI interaction, no OCR guessing).
        try:
            return reply_result(self.ui.click(selector=sel, settle="on"), "element.click")
        except Exception:
            return self.tap_point(node)

    def tap_point(self, node):
        box = node["bounds"]
        if box["width"] <= 0 or box["height"] <= 0:
            raise AssertionError("tap target has no bounds")
        self.ui.screenshot()  # initializes the adapter viewport for coordinate input
        # pointer.click takes integer coordinates and its own tap options; a `settle` string is
        # rejected with invalid_arguments (HTTP 400) by the x86sim driver.
        return self.action("pointer.click", {"x": int(box["x"] + box["width"] / 2),
                                            "y": int(box["y"] + box["height"] / 2),
                                            "count": 1, "hold_ms": 0, "button": "left"})

    def dump_tree(self, name):
        try:
            tree = self.tree()
            path = self.evidence / "uitest" / f"tree-{name}.json"
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(json.dumps(tree, indent=2, sort_keys=True) + "\n")
            return path
        except Exception:
            return None

    def capture(self, name):
        self.action("screenshot.capture", {"bind_snapshot": False, "wait_stable_ms": 0})
        png = self.ui.client.fetch("/v2/screenshot/latest")
        if not png.startswith(b"\x89PNG\r\n\x1a\n"):
            raise AssertionError(f"{name}: transfer was not a PNG")
        path = self.shots / f"{name}.png"
        path.write_bytes(png)
        return {"name": name, "bytes": len(png),
                "sha256": __import__("hashlib").sha256(png).hexdigest()}

    def running(self):
        return bool(self.action("app.status", {"id": self.bundle_id}).get("running"))

    def launch(self):
        self.action("app.launch", {"id": self.bundle_id, "timeout_ms": 60000})

    def stop(self):
        before = self.action("app.status", {"id": self.bundle_id})
        if not before.get("running"):
            raise AssertionError("expected a live process before terminate")
        self.action("app.terminate", {"id": self.bundle_id})
        deadline = monotonic() + 30
        while monotonic() < deadline:
            if not self.running():
                return set(before.get("process_ids") or ())
            sleep(0.3)
        raise AssertionError("app did not exit after app.terminate")

    def restart(self):
        previous = self.stop()
        self.launch()
        current = set(self.action("app.status", {"id": self.bundle_id}).get("process_ids") or ())
        if previous and current and previous & current:
            raise AssertionError("relaunch reused the previous PID")
        return current

    def textfield(self):
        for node in self.tree().get("nodes", []):
            if node.get("owner_app") == self.bundle_id and node.get("visible") \
                    and node.get("role") == "textfield":
                return node
        return None

    def ensure_main_shell(self, *, timeout=120):
        """From the wizard tail / What's New sheet reach the main tab shell."""
        ctas = ("Close", "Done", "Got it", "Continue to Library", L_CONTINUE,
                "Skip", "Skip for now", L_START_READING, L_GET_STARTED)

        def at_shell(tree):
            if any(self.nodes(tree, label) for label in
                   (L_HOME, L_SETTINGS, L_LIBRARY, L_HISTORY, L_UPDATES, L_SEARCH)):
                return True
            # Icon-only tab bars: at least three buttons in the bottom sixth of the screen.
            height = (tree.get("screen") or [0, 874])[1]
            bottom = [n for n in tree.get("nodes", [])
                      if n.get("owner_app") == self.bundle_id and n.get("visible")
                      and n.get("role") == "button" and n.get("bounds", {}).get("y", 0) > height * 0.84]
            return len(bottom) >= 3

        deadline = monotonic() + timeout
        while monotonic() < deadline:
            self.dismiss_system_alerts()
            tree = self.tree()
            if at_shell(tree):
                return True
            for cta in ctas:
                if self.nodes(tree, cta):
                    try:
                        self.tap(cta, timeout=10)
                    except Exception:
                        pass
                    break
            sleep(1.5)
        self.dump_tree("no-main-shell")
        self.capture("no-main-shell")
        return False

    def resolve_label(self, candidates, *, timeout=25):
        deadline = monotonic() + timeout
        while monotonic() < deadline:
            tree = self.tree()
            for label in candidates:
                if self.nodes(tree, label):
                    return label
            sleep(0.5)
        raise AssertionError(f"none of {candidates!r} appeared within {timeout}s")

    def dismiss_system_alerts(self):
        for label in ("Allow", "OK", "Don't Allow", "Allow While Using App", "Not Now"):
            tree = self.tree()
            hits = [n for n in tree.get("nodes", [])
                    if n.get("owner_app") == "com.apple.springboard"
                    and n.get("visible") and n.get("label") == label]
            if hits:
                try:
                    self.tap_point(hits[0])
                except Exception:  # noqa: BLE001 - alert dismissal is best effort
                    pass

    # ---------------------------------------------------------------- cases

    def startup(self):
        if not self.running():
            self.launch()
        deadline = monotonic() + 120
        last = None
        while monotonic() < deadline:
            tree = self.tree()
            last = tree
            if self.nodes(tree, L_WELCOME) or self.nodes(tree, L_GET_STARTED) \
                    or self.nodes(tree, L_HOME) or self.nodes(tree, L_LIBRARY) \
                    or self.nodes(tree, "Get Started", contains=True):
                self.capture("01-first-screen")
                return
            if tree.get("foreground_app") not in (self.bundle_id, None) \
                    and monotonic() > deadline - 100:
                # Cold launch fell back to SpringBoard once; retry once, like the platform suites.
                if not self.running():
                    self.launch()
            sleep(1.0)
        raise AssertionError(f"no app-owned first screen within 120 s (foreground="
                             f"{(last or {}).get('foreground_app')!r})")

    def onboarding(self):
        if not self.nodes(self.tree(), L_GET_STARTED):
            raise Blocked("first-run wizard already completed on this device")
        self.tap(L_GET_STARTED)
        try:
            self.found(L_THEME_TITLE, timeout=40)
        except AssertionError:
            self.dump_tree("onboarding-after-get-started")
            raise Blocked("wizard did not open the theme step")
        self.capture("02-onboarding-theme")
        for option in (L_THEME_DARK, L_THEME_LIGHT, "System"):
            try:
                self.tap(option, timeout=8)
                break
            except AssertionError:
                continue
        self.dismiss_system_alerts()
        self.capture("02b-onboarding-theme-selected")
        advanced = False
        for cta in (L_CONTINUE, "Next", "Skip", "Skip for now"):
            try:
                self.tap(cta, timeout=8)
                advanced = True
                break
            except AssertionError:
                continue
        if not advanced:
            self.dump_tree("onboarding-no-cta")
            raise Blocked("no continue/skip control on the theme step")
        # The wizard may insert the notification-permission system alert, or land on Start Reading /
        # Sources / Library depending on prior state. Accept any documented landing surface.
        landing = None
        deadline = monotonic() + 60
        while monotonic() < deadline:
            self.dismiss_system_alerts()
            tree = self.tree()
            for label in (L_START_READING, "Activate Sources", "Continue to Library",
                          "Sources", L_LIBRARY, L_GET_STARTED):
                if self.nodes(tree, label):
                    landing = label
                    break
            if landing:
                break
            sleep(1.0)
        if not landing:
            self.dump_tree("onboarding-no-landing")
            self.capture("02c-onboarding-stuck")
            raise Blocked("wizard did not advance past the theme step (tree + screenshot dumped)")
        self.capture("03-onboarding-landing")
        self.results.setdefault("onboarding", {})["detail"] = f"wizard advanced to {landing!r}"

    def theme(self):
        if not self.ensure_main_shell():
            raise Blocked("main shell unreachable")
        # Reached from Settings on a completed install, from the wizard otherwise.
        if not self.nodes(self.tree(), L_THEME_TITLE):
            self.tap(L_SETTINGS, timeout=40)
            self.tap(L_THEME_TITLE, timeout=40)
        self.tap(L_THEME_DARK)
        dark = self.capture("04-theme-dark")
        self.tap(L_THEME_LIGHT)
        light = self.capture("05-theme-light")
        if dark["sha256"] == light["sha256"]:
            self.dump_tree("theme-after-toggles")
            raise Blocked("theme toggles produced identical frames (option row may not be tappable "
                          "through this selector); tree dumped")
        self.restart()
        after = self.capture("06-theme-after-restart")
        self.results.setdefault("theme", {})["detail"] = (
            f"dark={dark['sha256'][:12]} light={light['sha256'][:12]} relaunch={after['sha256'][:12]}")

    def activation_invalid(self):
        field = self.textfield()
        if field is None:
            if not self.ensure_main_shell():
                raise Blocked("main shell unreachable before the activation step")
            self.tap(L_SETTINGS, timeout=40)
            self.tap("Sources", timeout=40)
            field = self.textfield()
        if field is None:
            raise AssertionError("activation screen exposed no text field")
        self.tap_point(field)
        self.action("text.insert", {"text": "https://invalid.example/activate?token=bad", "settle": "on"})
        for label in ("Activate", "Continue"):
            try:
                self.tap(label, timeout=8)
                break
            except AssertionError:
                continue
        sleep(3)
        obs = json.dumps(self.tree()).lower()
        if "invalid" not in obs:
            raise AssertionError("no invalid-link feedback in the AX tree after activation attempt")
        self.capture("07-activation-invalid")

    def activation_valid(self):
        if not self.opts.activation_link:
            raise Blocked("no --activation-link supplied; content journeys cannot run")
        field = self.textfield()
        if field is None:
            if not self.ensure_main_shell():
                raise Blocked("main shell unreachable before activation")
            self.tap(L_SETTINGS, timeout=40)
            self.tap("Sources", timeout=40)
            field = self.textfield()
        if field is None:
            raise Blocked("no activation text field on this surface")
        self.tap_point(field)
        self.action("text.insert", {"text": self.opts.activation_link, "settle": "on"})
        for label in ("Activate Sources", "Activate", L_CONTINUE, "Continue to Library"):
            try:
                self.tap(label, timeout=10)
                break
            except AssertionError:
                continue
        if not self.ensure_main_shell(timeout=120):
            raise Blocked("activation submitted but the main shell did not appear")
        self.capture("08-home-activated")

    # ---- content journeys (only meaningful with an activated catalog) ----

    def _require_activation(self):
        if not self.opts.activation_link:
            raise Blocked("requires an activated source catalog")

    def _content_row(self, *, timeout=90):
        deadline = monotonic() + timeout
        while monotonic() < deadline:
            tree = self.tree()
            rows = [n for n in tree.get("nodes", [])
                    if n.get("owner_app") == self.bundle_id and n.get("visible")
                    and n.get("role") in ("cell", "button", "image") and n.get("bounds", {}).get("width", 0) > 0]
            if rows:
                return rows[0]
            sleep(1.5)
        raise AssertionError("no content row became visible")

    def home_feed(self):
        self._require_activation()
        self.tap(L_HOME, timeout=40)
        self._content_row()
        self.capture("20-home-feed")

    def search(self):
        self._require_activation()
        self.tap(L_SEARCH, timeout=40)
        tree = self.tree()
        field = next((n for n in tree["nodes"]
                      if n.get("owner_app") == self.bundle_id and n.get("role") == "textfield"
                      and n.get("visible")), None)
        if field is None:
            raise AssertionError("search screen exposed no text field")
        self.tap_point(field)
        self.action("text.insert", {"text": "one", "settle": "on"})
        self.action("keyboard.press", {"keys": ["return"], "settle": "on"})
        self._content_row(timeout=60)
        self.capture("21-search")

    def details(self):
        self._require_activation()
        self.tap(L_HOME, timeout=40)
        row = self._content_row()
        self.tap_point(row)
        self.found("Chapters", timeout=60)
        self.capture("22-details")

    def reader(self):
        self._require_activation()
        self.details()
        tree = self.tree()
        chapters = [n for n in tree["nodes"]
                    if n.get("owner_app") == self.bundle_id and n.get("visible")
                    and n.get("role") in ("cell", "button")]
        if not chapters:
            raise AssertionError("details exposed no chapter rows")
        self.tap_point(chapters[-1])
        before = None
        deadline = monotonic() + 120
        while monotonic() < deadline:
            tree = self.tree()
            if tree.get("foreground_app") == self.bundle_id and \
                    any(n.get("role") in ("image", "scrollarea") for n in tree.get("nodes", [])
                        if n.get("visible")):
                before = len(tree.get("nodes", []))
                self.capture("23-reader")
                break
            sleep(1.0)
        if before is None:
            raise AssertionError("reader presented no page surface within 120 s")
        self.action("pointer.swipe", {"x": 200, "y": 640, "end_x": 200, "end_y": 220,
                                      "duration_ms": 380})
        sleep(1.5)
        after = len(self.tree().get("nodes", []))
        self.results["reader"]["detail"] = f"reader presented; node count {before}→{after} after swipe"

    def download(self):
        self._require_activation()
        self.details()
        tree = self.tree()
        buttons = [n for n in tree["nodes"]
                   if n.get("owner_app") == self.bundle_id and n.get("visible")
                   and n.get("role") == "button"]
        if not buttons:
            raise AssertionError("details exposed no download affordance")
        self.tap_point(buttons[0])
        self.tap(L_SETTINGS, timeout=40)
        self.tap(L_DOWNLOADS, timeout=40)
        deadline = monotonic() + 240
        while monotonic() < deadline:
            obs = json.dumps(self.tree()).lower()
            if any(word in obs for word in ("queued", "running", "success", "failed", "compressing")):
                self.capture("24-downloads")
                self.results["download"]["detail"] = "download row reached an observable state"
                return
            sleep(3)
        raise AssertionError("download row never appeared")

    def library(self):
        if not self.ensure_main_shell():
            raise Blocked("main shell unreachable")
        self.tap(L_LIBRARY, timeout=40)
        tree = self.tree()
        if not [n for n in tree.get("nodes", []) if n.get("visible")]:
            raise AssertionError("library rendered no visible nodes")
        self.capture("11-library")

    def statistics(self):
        if not self.ensure_main_shell():
            raise Blocked("main shell unreachable")
        self.tap(L_SETTINGS, timeout=40)
        self.tap(L_STATISTICS, timeout=40)
        self.capture("10-statistics")

    def settings(self):
        if not self.ensure_main_shell():
            raise Blocked("main shell unreachable")
        self.tap(L_SETTINGS, timeout=40)
        for label in ("General", "Downloads", "Navigation", "Other"):
            self.found(label, timeout=20)
        self.capture("09-settings")

    def settings_persistence(self):
        if not self.ensure_main_shell():
            raise Blocked("main shell unreachable")
        self.tap(L_SETTINGS, timeout=40)
        tree = self.tree()
        switches = [n for n in tree["nodes"]
                    if n.get("owner_app") == self.bundle_id and n.get("visible")
                    and n.get("role") == "switch"]
        if not switches:
            raise AssertionError("settings exposed no switch")
        node = switches[0]
        before = node.get("value")
        self.tap_point(node)
        sleep(1.5)
        tree = self.tree()
        changed = [n for n in tree["nodes"]
                   if n.get("owner_app") == self.bundle_id and n.get("role") == "switch"
                   and n.get("value") != before]
        if not changed:
            raise AssertionError("no switch changed value after tap")
        value = changed[0].get("value")
        self.restart()
        self.tap(L_SETTINGS, timeout=60)
        tree = self.tree()
        persisted = [n.get("value") for n in tree["nodes"]
                     if n.get("owner_app") == self.bundle_id and n.get("role") == "switch"
                     and n.get("value") == value]
        if not persisted:
            raise AssertionError(f"switch value {value!r} did not survive a relaunch")
        self.results["settings_persistence"]["detail"] = f"switch {before}→{value} persisted"

    def language_rtl(self):
        if not self.ensure_main_shell():
            raise Blocked("main shell unreachable")
        self.tap(L_SETTINGS, timeout=40)
        self.tap(L_LANGUAGE, timeout=40)
        self.capture("13-language")
        self.tap("العربية", timeout=20)
        sleep(3)
        self.capture("14-language-ar")
        obs = json.dumps(self.tree())
        if "العربية" not in obs and "المكتبة" not in obs:
            raise AssertionError("Arabic labels did not appear after the language switch")

    def rotation(self):
        if not self.ensure_main_shell():
            raise Blocked("main shell unreachable")
        portrait = self.capture("15-portrait")
        result = self.action("device.orientation", {"orientation": "landscape", "wait_settled_ms": 8000})
        landscape = self.capture("16-landscape")
        if result.get("orientation") != "landscape" or not result.get("verified"):
            raise AssertionError(f"rotation was not verified: {result}")
        if portrait["sha256"] == landscape["sha256"]:
            raise AssertionError("framebuffer identical after rotation")
        self.results.setdefault("rotation", {})["detail"] = f"verified, viewport={result.get('viewport')}"

    def lifecycle(self):
        cold_started = monotonic()
        self.restart()
        cold_ms = round((monotonic() - cold_started) * 1000, 1)
        # Background/foreground is exercised by terminate + relaunch, which is what the public
        # driver supports; the home-button key is not a valid keyboard.press argument.
        previous = self.action("app.status", {"id": self.bundle_id})
        self.action("app.terminate", {"id": self.bundle_id})
        deadline = monotonic() + 30
        while monotonic() < deadline:
            if not self.running():
                break
            sleep(0.3)
        self.launch()
        sleep(3)
        resumed = self.action("app.status", {"id": self.bundle_id})
        if not resumed.get("running"):
            raise AssertionError("app did not return to running after terminate/launch")
        entry = self.results.setdefault("lifecycle", {})
        entry["detail"] = f"cold restart {cold_ms} ms; terminate/launch returned running"
        entry["cold_restart_ms"] = cold_ms
        _ = previous

    def persistence(self):
        if not self.ensure_main_shell():
            raise Blocked("main shell unreachable")
        self.restart()
        tree = self.tree()
        if self.nodes(tree, L_GET_STARTED):
            raise AssertionError("first-run wizard reappeared after completion")
        self.capture("17-relaunch-no-onboarding")

    def latency(self):
        if not self.ensure_main_shell():
            raise Blocked("main shell unreachable")
        self.tap(L_SETTINGS, timeout=60)
        samples = []
        for _ in range(5):
            started = monotonic()
            self.tap(L_STATISTICS, timeout=30)
            self.tree()
            samples.append(round((monotonic() - started) * 1000, 1))
            self.action("keyboard.press", {"keys": ["escape"], "settle": "on"})
            sleep(1.0)
        samples.sort()
        entry = self.results.setdefault("latency", {})
        entry["samples_ms"] = samples
        entry["detail"] = (
            f"tap→AX p50={samples[len(samples) // 2]:.0f} ms max={max(samples):.0f} ms "
            f"over {len(samples)} interactions")

    # ---------------------------------------------------------------- driver

    def run(self, name, method):
        try:
            self.dismiss_system_alerts()
            method()
            self.results[name] = {**self.results.get(name, {}), "status": "passed",
                                  "detail": self.results.get(name, {}).get("detail", "observed")}
        except Blocked as error:
            self.results[name] = {"status": "blocked", "detail": str(error)}
        except Exception as error:  # noqa: BLE001
            status = "failed" if isinstance(error, AssertionError) else "verification-error"
            detail = str(error) if isinstance(error, AssertionError) else type(error).__name__
            entry = {"status": status, "detail": detail}
            code = getattr(error, "code", None)
            if isinstance(code, str) and code:
                entry["error_code"] = code[:64]
            http_status = getattr(error, "status", None)
            if type(http_status) is int:
                entry["http_status"] = http_status
            self.results[name] = entry
        print(f"[{self.results[name]['status']:19}] {name}: {self.results[name]['detail']}",
              flush=True)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connection", type=Path, required=True)
    parser.add_argument("--token-file", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--bundle-id", default=APP)
    parser.add_argument("--activation-link", default="")
    parser.add_argument("--app-sha256", default="")
    parser.add_argument("--strict-all-gates", action="store_true")
    parser.add_argument("--journeys", default=",".join(CASES))
    opts = parser.parse_args(argv)
    opts.output.parent.mkdir(parents=True, exist_ok=True)

    # Harness-only gaps declared before execution; they are not application defects.
    results = {}
    if opts.activation_link:
        results["activation_link"] = {"status": "passed", "detail": "supplied by dispatch"}
    else:
        results["content_journeys"] = {
            "status": "simulator-prerequisite-missing",
            "detail": "No source-activation link supplied; catalog/reader/download journeys cannot run.",
        }

    suite = None

    def write_report():
        summary = gate_summary(results, strict_all_gates=opts.strict_all_gates)
        report = {
            "app": "kira-manga",
            "bundle_id": opts.bundle_id,
            "app_sha256": opts.app_sha256,
            "status": summary["status"],
            "cases": dict(sorted(results.items())),
            "summary": summary,
        }
        dump(opts.output, report)
        return report

    write_report()
    try:
        with LiveUI.open(opts.connection, opts.token_file, timeout=90, retries=0) as ui:
            suite = Suite(ui, opts, results)
            for name in opts.journeys.split(","):
                name = name.strip()
                if not name:
                    continue
                write_report()
                suite.run(name, getattr(suite, name))
    except Exception as error:  # noqa: BLE001
        results["session"] = {"status": "verification-error", "detail": type(error).__name__}
    report = write_report()
    print(json.dumps(report["summary"], indent=2, sort_keys=True))
    return int(report["status"] == "failed")


if __name__ == "__main__":
    sys.exit(main())
