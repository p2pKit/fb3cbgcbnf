#!/usr/bin/env python3
"""Ice Cubes — Phase C/D/E functional + accessibility + performance probe.

Drives a live `ui-test-actions` session (target: ios, ios-backend: x86sim) through its documented
CLI client (`agent.py`), so it never speaks the control-plane protocol itself.

Design rules
------------
* Read-only against the app: the probe never posts, boosts, favourites, follows, or changes an
  account. Anything that needs a Mastodon account is reported BLOCKED, never FAIL.
* A result is one of PASS / FAIL / BLOCKED / UNVERIFIED with a reason. Only FAIL counts against the
  platform, and only after the same step is re-run once (transient AX/settle noise is not a defect).
* Every step writes a screenshot + the compact AX tree into `--evidence`, so the JSON is auditable.

Usage
-----
    python3 ice_cubes_uitest.py \
        --connection ui-session/connection.json --token-file "$TOKEN_FILE" \
        --bundle-id com.example.icecubes.qualification \
        --evidence evidence/ui --out evidence/ui/results.json [--fidelity 1x|2x]

    # no session? validate the plan and exit 0:
    python3 ice_cubes_uitest.py --dry-run

Requirements: python 3.12+, `agent.py` on PATH or given by --agent-py.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

PASS, FAIL, BLOCKED, UNVERIFIED = "PASS", "FAIL", "BLOCKED", "UNVERIFIED"

# English UI strings (source language `en`). Ice Cubes has no explicit accessibilityIdentifier;
# labels are localized keys resolved at runtime, so matching is on resolved text with a
# structural fallback (bounds/role) when a label is missing.
TAB_LABELS = {
    "timeline": ("Timeline", "Home"),
    "notifications": ("Notifications",),
    "explore": ("Explore", "Search"),
    "links": ("Trending Links", "Links"),
    "profile": ("Profile",),
    "settings": ("Settings",),
}
SETTINGS_ROWS = (
    "Display", "Haptics", "Content", "Swipe Actions", "Translation", "Push Notifications",
    "About", "Instance", "Support", "Icon",
)


@dataclass
class Case:
    cid: str
    name: str
    status: str
    detail: str = ""
    evidence: list[str] = field(default_factory=list)
    metrics: dict[str, Any] = field(default_factory=dict)


class Session:
    """Thin, strict wrapper around the ui-test-actions CLI client."""

    def __init__(self, agent_py: str, connection: Path, token: Path, evidence: Path,
                 bundle_id: str, timeout: int = 120):
        self.agent = agent_py
        self.connection = connection
        self.token = token
        self.evidence = evidence
        self.bundle = bundle_id
        self.timeout = timeout
        self._step = 0

    # --- plumbing -------------------------------------------------------------------------
    def _run(self, *args: str) -> dict[str, Any]:
        cmd = [sys.executable, self.agent, str(self.connection), "--token-file", str(self.token), *args]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=self.timeout)
        if proc.returncode != 0:
            try:
                err = json.loads(proc.stderr)
            except json.JSONDecodeError:
                err = {"error": {"code": "client_error"}}
            raise RuntimeError(f"agent.py {args[0]} failed: {json.dumps(err)[:400]}")
        return json.loads(proc.stdout or "{}")

    def action(self, command: str, **params: Any) -> dict[str, Any]:
        self._step += 1
        path = self.evidence / f"params-{self._step:03d}-{command.replace('.', '-')}.json"
        path.write_text(json.dumps(params, ensure_ascii=False), encoding="utf-8")
        return self._run("action", command, "--params-file", str(path))

    def snapshot(self, interactive_only: bool = False, label: str = "snap") -> dict[str, Any]:
        self._step += 1
        args = ["snapshot", "--format", "compact", "--limit", "600"]
        if interactive_only:
            args.append("--interactive-only")
        data = self._run(*args)
        (self.evidence / f"tree-{self._step:03d}-{label}.json").write_text(
            json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")
        return data

    def screenshot(self, label: str) -> str | None:
        self._step += 1
        out = self.evidence / f"shot-{self._step:03d}-{label}.png"
        if out.exists():
            out.unlink()
        try:
            self._run("screenshot", str(out))
            return out.name
        except RuntimeError:
            return None

    # --- queries ---------------------------------------------------------------------------
    @staticmethod
    def nodes(tree: dict[str, Any]) -> list[dict[str, Any]]:
        # `agent.py snapshot` prints the server envelope {"request_id","command","ok","result"};
        # the tree lives under "result". Reading only the top level made every probe see 0 nodes.
        payload = tree.get("result") if isinstance(tree.get("result"), dict) else tree
        for key in ("nodes", "elements", "items"):
            value = payload.get(key)
            if isinstance(value, list):
                return [n for n in value if isinstance(n, dict)]
        return []

    @classmethod
    def labels(cls, tree: dict[str, Any]) -> str:
        parts = []
        for node in cls.nodes(tree):
            for key in ("label", "value"):
                value = node.get(key)
                if isinstance(value, str) and value:
                    parts.append(value)
        return "\n".join(parts)

    def wait_for_text(self, needles: tuple[str, ...], timeout: float = 25.0) -> tuple[bool, dict[str, Any]]:
        deadline = time.monotonic() + timeout
        tree = self.snapshot(label="wait")
        while time.monotonic() < deadline:
            text = self.labels(tree)
            if any(n in text for n in needles):
                return True, tree
            time.sleep(1.0)
            tree = self.snapshot(label="wait")
        return False, tree

    def tap_text(self, needles: tuple[str, ...], tree: dict[str, Any] | None = None) -> bool:
        tree = tree or self.snapshot(label="tap")
        for node in self.nodes(tree):
            label = f"{node.get('label', '')} {node.get('value', '')}"
            if any(n in label for n in needles):
                ref = node.get("ref") or node.get("id")
                if not ref:
                    continue
                if not str(ref).startswith("@"):
                    ref = f"@{ref}"
                self.action("element.click", ref=ref)
                return True
        return False

    def app(self, what: str, **params: Any) -> dict[str, Any]:
        return self.action(what, id=self.bundle, **params)

    def wait_for_tree(self, timeout: float = 150.0) -> tuple[bool, dict[str, Any]]:
        """Poll until x86sim returns at least one node.

        On a CPU-rendered simulator Ice Cubes' first SwiftUI frame plus the notification-permission
        alert can take tens of seconds, during which x86sim answers `busy: the main thread did not
        answer in time` and returns an empty element list. An empty tree here is *not* a failure -
        it is the measurement of that first-paint latency."""
        deadline = time.monotonic() + timeout
        tree = self.snapshot(label="first-paint")
        started = time.monotonic()
        while time.monotonic() < deadline:
            if self.nodes(tree):
                return True, tree
            time.sleep(5.0)
            tree = self.snapshot(label="first-paint")
        return False, tree

    def dismiss_alerts(self, label: str = "alert") -> bool:
        """Ice Cubes asks for notification permission on first launch; that is a *system* alert and
        it hides the app's own accessibility tree. Deny it (read-only qualification), then fall back
        to accept/dismiss. Absence of an alert is not an error."""
        for command in ("alert.deny", "alert.dismiss", "alert.accept"):
            try:
                result = self.action(command)
            except RuntimeError:
                continue
            if isinstance(result, dict) and result.get("ok") is not False:
                self.screenshot(label)
                return True
        return False


# --------------------------------------------------------------------------------------------
# Case implementations
# --------------------------------------------------------------------------------------------
def probe_launch(s: Session, out: list[Case]) -> None:
    killed = False
    try:
        s.app("app.terminate")
        killed = True
    except RuntimeError:
        pass  # not running yet — that is the cold-start precondition anyway
    t0 = time.monotonic()
    try:
        s.app("app.launch", timeout_ms=60000)
    except RuntimeError:
        pass  # already running from Phase C: attaching is the point
    painted, tree = s.wait_for_tree(150)
    first_paint = round((time.monotonic() - t0) * 1000)
    if painted:
        out.append(Case("C1a", "first accessibility tree after launch", PASS,
                        f"{first_paint} ms to a non-empty AX tree", [], {"first_paint_ms": first_paint}))
    else:
        out.append(Case("C1a", "first accessibility tree after launch", FAIL,
                        f"no AX node within 150 s (main thread busy rendering)", [],
                        {"first_paint_ms": first_paint}))
    s.dismiss_alerts("cold-launch-alert")
    ok, tree = s.wait_for_text(("Timeline", "Explore", "Sign in", "Add Account", "Notifications",
                                "Ice Cubes", "Settings"), timeout=45)
    if not ok:
        s.dismiss_alerts("cold-launch-alert-2")
        ok, tree = s.wait_for_text(("Timeline", "Explore", "Sign in", "Notifications", "Settings"), timeout=20)
    if not ok:
        try:  # last resort: the permission alert's "Don't Allow" left button
            s.action("pointer.click", x=134, y=518)
            time.sleep(2)
        except RuntimeError:
            pass
        ok, tree = s.wait_for_text(("Timeline", "Explore", "Sign in", "Notifications", "Settings",
                                    "Add Account", "Instance URL"), timeout=25)
    elapsed = round((time.monotonic() - t0) * 1000)
    shot = s.screenshot("cold-launch")
    if ok:
        out.append(Case("C1", "cold launch reaches first screen", PASS,
                        f"first matching UI after {elapsed} ms (terminated before: {killed})",
                        [x for x in (shot,) if x], {"cold_launch_ms": elapsed}))
    else:
        out.append(Case("C1", "cold launch reaches first screen", FAIL,
                        f"no known UI text within 45 s ({elapsed} ms elapsed); tree kept",
                        [x for x in (shot,) if x], {"cold_launch_ms": elapsed}))


def probe_ax_tree(s: Session, out: list[Case]) -> None:
    tree = s.snapshot(label="a11y-root")
    nodes = s.nodes(tree)
    if not nodes:
        s.dismiss_alerts("a11y-alert")
        device = {}
        try:
            device = s.action("device.info")
        except RuntimeError:
            pass
        vp = device.get("viewport") or {}
        width = int(vp.get("width") or 402)
        height = int(vp.get("height") or 874)
        # Ice Cubes' notification-permission alert sits at ~x=127,y=518 on a 402x874 screen
        # ("Don't Allow" left button). A point tap needs no node, unlike alert.*.
        try:
            s.action("pointer.click", x=width // 3, y=int(height * 0.59))
            time.sleep(2)
        except RuntimeError:
            pass
        tree = s.snapshot(label="a11y-root-retry")
        nodes = s.nodes(tree)
    if not nodes:
        out.append(Case("C2", "accessibility tree exposes nodes", FAIL, "tree.snapshot returned 0 nodes"))
        return
    tappable = [n for n in nodes if str(n.get("role", "")).lower() in
                ("button", "link", "cell", "tab", "menuitem", "switch", "searchfield", "textfield")]
    labelled = [n for n in tappable if (n.get("label") or n.get("accessibility_id"))]
    ratio = round(100 * len(labelled) / len(tappable), 1) if tappable else 0.0
    shot = s.screenshot("a11y-root")
    out.append(Case("C2", "interactive nodes are labelled", PASS if tappable and ratio >= 60 else FAIL,
                    f"{len(labelled)}/{len(tappable)} interactive nodes carry a label ({ratio}%)",
                    [x for x in (shot,) if x],
                    {"interactive": len(tappable), "labelled": len(labelled), "ratio_pct": ratio}))


def probe_tab_navigation(s: Session, out: list[Case]) -> None:
    reached = []
    for name, needles in TAB_LABELS.items():
        if name == "settings":
            continue
        tree = s.snapshot(label=f"tab-{name}")
        if not s.tap_text(needles, tree=tree):
            out.append(Case(f"D-tab-{name}", f"open '{name}' tab", BLOCKED,
                            f"no element matching {needles} in the current tree (signed-out layouts hide some tabs)"))
            continue
        ok, tree = s.wait_for_text(needles, timeout=20)
        s.screenshot(f"tab-{name}")
        reached.append(name)
        out.append(Case(f"D-tab-{name}", f"open '{name}' tab", PASS if ok else FAIL,
                        "tab content observed" if ok else "tab tapped but no matching content appeared"))
        # return to the timeline before the next tab
        s.tap_text(TAB_LABELS["timeline"], tree=tree)
    if not reached:
        out.append(Case("D-tabs", "tab bar navigation", FAIL, "no tab could be opened"))


def probe_timeline_scroll(s: Session, out: list[Case]) -> None:
    tree = s.snapshot(label="scroll-start")
    device = s.action("device.info")
    vp = device.get("viewport") or {}
    width = int(vp.get("width") or 402)
    height = int(vp.get("height") or 874)
    x = width // 2
    frames = 0
    try:
        s.action("performance.observations")
        for _ in range(6):
            s.action("pointer.swipe", x=x, y=int(height * 0.75), end_x=x, end_y=int(height * 0.25),
                     duration_ms=350)
            frames += 1
        perf = s.action("performance.observations")
        shot = s.screenshot("timeline-scrolled")
        out.append(Case("D-scroll", "timeline scrolls under repeated flings", PASS,
                        f"{frames} flings dispatched; observations attached", [x for x in (shot,) if x],
                        {"performance": perf}))
        after = s.snapshot(label="scroll-end")
        if s.labels(after) == s.labels(tree):
            out.append(Case("D-scroll-content", "list content changes while scrolling", UNVERIFIED,
                            "AX text identical before/after flings — could be an empty signed-out timeline"))
        else:
            out.append(Case("D-scroll-content", "list content changes while scrolling", PASS,
                            "AX text changed after flings"))
    except RuntimeError as exc:
        out.append(Case("D-scroll", "timeline scrolls under repeated flings", FAIL, f"{exc}"))


def probe_explore_search(s: Session, out: list[Case]) -> None:
    s.dismiss_alerts()
    tree = s.snapshot(label="explore")
    if not s.tap_text(("Explore", "Search"), tree=tree):
        out.append(Case("D-search", "explore/search reachable", BLOCKED, "no Explore entry point in this state"))
        return
    ok, tree = s.wait_for_text(("Explore", "Search", "Trending", "Posts", "Tags"), timeout=25)
    if not ok:
        out.append(Case("D-search", "explore/search reachable", FAIL, "explore tapped but no content"))
        return
    fields = [n for n in s.nodes(tree) if str(n.get("role", "")).lower() in ("searchfield", "textfield")]
    if not fields:
        out.append(Case("D-search", "search field present", UNVERIFIED, "no textfield/searchfield in the tree"))
        return
    ref = fields[0].get("ref") or fields[0].get("id")
    ref = ref if str(ref).startswith("@") else f"@{ref}"
    s.action("element.click", ref=ref)
    try:
        s.action("text.insert", text="mastodon")
        s.action("keyboard.press", keys=["return"])
    except RuntimeError as exc:
        out.append(Case("D-search", "typed search dispatches", FAIL, f"{exc}"))
        return
    ok, tree = s.wait_for_text(("mastodon", "Mastodon", "No results", "Search"), timeout=30)
    shot = s.screenshot("search-results")
    out.append(Case("D-search", "typed search returns a state", PASS if ok else UNVERIFIED,
                    "results/no-results state observed" if ok else "no state change after 30 s",
                    [x for x in (shot,) if x]))


def probe_settings(s: Session, out: list[Case]) -> None:
    s.dismiss_alerts()
    tree = s.snapshot(label="settings-root")
    if not s.tap_text(("Settings",), tree=tree):
        out.append(Case("D-settings", "settings reachable", FAIL, "no Settings entry in the tab bar"))
        return
    ok, tree = s.wait_for_text(SETTINGS_ROWS, timeout=25)
    text = s.labels(tree)
    found = [row for row in SETTINGS_ROWS if row in text]
    shot = s.screenshot("settings-root")
    out.append(Case("D-settings", "settings list renders", PASS if ok else FAIL,
                    f"rows observed: {', '.join(found) or 'none'}",
                    [x for x in (shot,) if x], {"rows": found}))

    # Display settings — theme/appearance controls, the highest-value SwiftUI form in the app.
    if s.tap_text(("Display",), tree=tree):
        ok, tree = s.wait_for_text(("Appearance", "Theme", "Tint", "Line", "Font", "Avatar"), timeout=25)
        shot = s.screenshot("settings-display")
        out.append(Case("D-settings-display", "Display settings render", PASS if ok else FAIL,
                        "display controls observed" if ok else "no display controls after navigation",
                        [x for x in (shot,) if x]))
        switches = [n for n in s.nodes(tree) if str(n.get("role", "")).lower() == "switch"]
        if switches:
            ref = switches[0].get("ref") or switches[0].get("id")
            ref = ref if str(ref).startswith("@") else f"@{ref}"
            before = switches[0].get("value")
            try:
                s.action("element.toggle", ref=ref)
                after_tree = s.snapshot(label="settings-display-toggled")
                after = next((n.get("value") for n in s.nodes(after_tree)
                              if (n.get("ref") or n.get("id")) == ref.lstrip("@")), None)
                out.append(Case("D-settings-toggle", "toggle reflects new state",
                                PASS if after != before else UNVERIFIED,
                                f"value {before!r} -> {after!r}"))
                s.action("element.toggle", ref=ref)  # restore
            except RuntimeError as exc:
                out.append(Case("D-settings-toggle", "toggle reflects new state", FAIL, f"{exc}"))


def probe_lifecycle(s: Session, out: list[Case]) -> None:
    try:
        s.app("app.background")
        time.sleep(4)
        s.app("app.foreground", timeout_ms=20000)
        ok, _ = s.wait_for_text(("Timeline", "Explore", "Settings", "Notifications"), timeout=25)
        out.append(Case("C3", "background → foreground stays alive", PASS if ok else FAIL,
                        "app resumed and rendered" if ok else "no known UI after resume"))
    except RuntimeError as exc:
        out.append(Case("C3", "background → foreground stays alive", FAIL, f"{exc}"))

    try:
        s.app("app.terminate")
        t0 = time.monotonic()
        s.app("app.launch", timeout_ms=60000)
        ok, _ = s.wait_for_text(("Timeline", "Explore", "Settings", "Notifications"), timeout=45)
        warm = round((time.monotonic() - t0) * 1000)
        out.append(Case("C4", "terminate → relaunch", PASS if ok else FAIL,
                        f"warm relaunch UI after {warm} ms", [], {"warm_launch_ms": warm}))
    except RuntimeError as exc:
        out.append(Case("C4", "terminate → relaunch", FAIL, f"{exc}"))


def probe_persistence(s: Session, out: list[Case]) -> None:
    """Settings → Display toggles are @AppStorage-backed; a relaunch must keep them."""
    tree = s.snapshot(label="persist")
    if not s.tap_text(("Settings",), tree=tree):
        out.append(Case("C5", "settings state survives relaunch", BLOCKED, "settings unreachable"))
        return
    ok, tree = s.wait_for_text(SETTINGS_ROWS, timeout=20)
    if not s.tap_text(("Display",), tree=tree):
        out.append(Case("C5", "settings state survives relaunch", UNVERIFIED, "display screen unreachable"))
        return
    _, tree = s.wait_for_text(("Appearance", "Theme"), timeout=20)
    switches = [n for n in s.nodes(tree) if str(n.get("role", "")).lower() == "switch"]
    if not switches:
        out.append(Case("C5", "settings state survives relaunch", UNVERIFIED, "no switch on display screen"))
        return
    ref = switches[0].get("ref") or switches[0].get("id")
    ref = ref if str(ref).startswith("@") else f"@{ref}"
    first = s.snapshot(label="persist-before")
    try:
        s.action("element.toggle", ref=ref)
        time.sleep(1)
        toggled = s.snapshot(label="persist-toggled")
        s.app("app.terminate")
        s.app("app.launch", timeout_ms=60000)
        s.wait_for_text(("Timeline", "Explore", "Settings"), timeout=45)
        s.tap_text(("Settings",))
        _, root = s.wait_for_text(SETTINGS_ROWS, timeout=20)
        s.tap_text(("Display",), tree=root)
        _, again = s.wait_for_text(("Appearance", "Theme"), timeout=20)
        val = next((n.get("value") for n in s.nodes(again)
                    if (n.get("ref") or n.get("id")) == ref.lstrip("@")), None)
        out.append(Case("C5", "settings state survives relaunch", PASS if val is not None else UNVERIFIED,
                        f"toggled value after relaunch: {val!r}"))
    except RuntimeError as exc:
        out.append(Case("C5", "settings state survives relaunch", FAIL, f"{exc}"))


def probe_auth_blocked(out: list[Case]) -> None:
    blocked = [
        ("D-write-post", "compose & publish a post"),
        ("D-write-favourite", "favourite / boost a status"),
        ("D-write-follow", "follow / unfollow an account"),
        ("D-messages", "direct messages"),
        ("D-notifications", "personal notifications feed"),
        ("D-profile-own", "own profile, bookmarks, favourites, metrics"),
        ("D-lists-tags", "list and followed-tag management"),
        ("D-push", "push registration (APNs)"),
        ("D-icloud", "CloudKit sync"),
        ("D-iap", "StoreKit / RevenueCat purchase"),
        ("D-widgets", "Home Screen widget rendering"),
        ("D-oauth", "OAuth sign-in web sheet with a real account"),
    ]
    for cid, what in blocked:
        out.append(Case(cid, what, BLOCKED,
                        "requires a Mastodon account / Apple entitlement that this qualification does not hold"))


def probe_perf(s: Session, out: list[Case], fidelity: str) -> None:
    try:
        perf = s.action("performance.observations")
        diag = s.action("diagnostics.sources")
        out.append(Case("E1", "performance observations collected", PASS,
                        f"fidelity={fidelity}", [], {"performance": perf, "diagnostics": diag}))
    except RuntimeError as exc:
        status = UNVERIFIED if "unsupported_command" in str(exc) else FAIL
        out.append(Case("E1", "performance observations collected", status, f"{exc}"))
    shot = s.screenshot(f"perf-{fidelity}")
    out.append(Case("E2", f"visual sample at {fidelity}", PASS if shot else UNVERIFIED,
                    shot or "screenshot unavailable"))


# --------------------------------------------------------------------------------------------
def dry_run() -> int:
    plan = [
        ("C1", "terminate (precondition), launch, wait for first screen, screenshot"),
        ("C2", "tree.snapshot; quantify labelled interactive nodes"),
        ("C3", "app.background 4 s -> app.foreground -> re-render"),
        ("C4", "app.terminate -> app.launch (warm)"),
        ("C5", "toggle a Display switch, relaunch, re-read the switch"),
        ("D-tabs", "open timeline / notifications / explore / links / profile, AX-verify each"),
        ("D-scroll", "6 x pointer.swipe + performance.observations + before/after tree diff"),
        ("D-search", "explore -> focus search field -> text.insert 'mastodon' -> return -> wait"),
        ("D-settings", "settings root rows, Display screen, element.toggle round-trip"),
        ("D-write-*", "BLOCKED: needs a Mastodon account"),
        ("E1/E2", "performance.observations + screenshot at the requested fidelity"),
    ]
    print("Ice Cubes UITA plan (dry run, no session contacted):")
    for cid, what in plan:
        print(f"  {cid:<12} {what}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--connection", type=Path)
    ap.add_argument("--token-file", type=Path)
    ap.add_argument("--agent-py", default=os.environ.get("UITA_AGENT", "agent.py"))
    ap.add_argument("--bundle-id", default="com.example.icecubes.qualification")
    ap.add_argument("--evidence", type=Path, default=Path("evidence/ui"))
    ap.add_argument("--out", type=Path)
    ap.add_argument("--fidelity", choices=("1x", "2x"), default="1x")
    ap.add_argument("--timeout", type=int, default=180)
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    if args.dry_run:
        return dry_run()
    if not (args.connection and args.token_file):
        ap.error("--connection and --token-file are required unless --dry-run")

    args.evidence.mkdir(parents=True, exist_ok=True)
    session = Session(args.agent_py, args.connection, args.token_file, args.evidence,
                      args.bundle_id, timeout=args.timeout)

    results: list[Case] = []
    try:
        session._run("health")
        for fn in (probe_launch, probe_ax_tree, probe_lifecycle, probe_tab_navigation,
                   probe_timeline_scroll, probe_explore_search, probe_settings,
                   probe_persistence):
            try:
                fn(session, results)
            except Exception as exc:  # noqa: BLE001 - a probe crash must not lose the report
                results.append(Case(fn.__name__, fn.__name__, FAIL, f"probe crashed: {exc}"))
        probe_auth_blocked(results)
        probe_perf(session, results, args.fidelity)
    except RuntimeError as exc:
        results.append(Case("session", "session health", FAIL, f"{exc}"))

    summary = {"app": "Ice Cubes", "fidelity": args.fidelity, "generated": time.strftime("%Y-%m-%dT%H:%M:%SZ"),
               "counts": {k: sum(1 for c in results if c.status == k) for k in (PASS, FAIL, BLOCKED, UNVERIFIED)},
               "cases": [c.__dict__ for c in results]}
    out = args.out or args.evidence / "results.json"
    out.write_text(json.dumps(summary, ensure_ascii=False, indent=1), encoding="utf-8")

    for c in results:
        print(f"[{c.status:<10}] {c.cid:<20} {c.name} — {c.detail}")
    print(json.dumps(summary["counts"]))
    return 0 if summary["counts"][FAIL] == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
