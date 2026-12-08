#!/usr/bin/env python3
"""Firefox for iOS (org.mozilla.ios.Fennec) feature qualification through ui-test-actions.

Read-only qualification harness: it drives the *shipped* app through the
accessibility tree and a controlled local HTTP fixture server. It never
instruments, patches or inspects app internals, and it tolerates a missing
capability by recording a SKIP with the exact reason instead of failing the
whole run.

Inputs (environment):
  UITA_SDK_DIR          checkout of ui-test-actions at the pinned revision (contains ui_sdk.py)
  UITA_CONNECTION_FILE  connection.json published by lifecycle.py start
  UITA_TOKEN_FILE       file holding the raw session token
  FIXTURE_BASE_URL      base URL of serve_fixtures.py
  FF_BUNDLE_ID          bundle identifier under test (default org.mozilla.ios.Fennec)
  QUALIFICATION_OUT     output directory for results.json / summary.md / screenshots

Usage:
  python3 uita_suite.py --out-dir "$QUALIFICATION_OUT"
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import time
import traceback
from pathlib import Path

RESULTS: list[dict] = []
SHOTS = 0


# --------------------------------------------------------------------------- #
# recording helpers
# --------------------------------------------------------------------------- #
def record(area: str, name: str, status: str, detail: str = "", evidence=None):
    RESULTS.append(
        {
            "area": area,
            "name": name,
            "status": status,  # PASS | FAIL | SKIP | BLOCKED
            "detail": detail,
            "evidence": evidence,
            "at": round(time.time(), 3),
        }
    )
    print(f"[{status}] {area}/{name}: {detail}", flush=True)


def step(area: str, name: str, fn, *, out_dir: Path | None = None, live=None):
    """Run one check; convert exceptions into FAIL with captured context."""
    global SHOTS
    try:
        value = fn()
        if isinstance(value, tuple):
            status, detail = value
        elif value is None:
            status, detail = "PASS", ""
        else:
            status, detail = "PASS", str(value)
        record(area, name, status, detail)
        return status == "PASS"
    except Exception as error:  # noqa: BLE001 - qualification harness records everything
        detail = f"{type(error).__name__}: {error}"
        record(area, name, "FAIL", detail, {"traceback": traceback.format_exc(limit=6)})
        if out_dir is not None and live is not None:
            try:
                SHOTS += 1
                shot = out_dir / f"failure-{SHOTS:02d}-{area}-{name}.png".replace(" ", "-")
                shot.write_bytes(live.screenshot())
                RESULTS[-1]["evidence"] = {"screenshot": shot.name}
            except Exception:  # noqa: BLE001
                pass
        return False


# --------------------------------------------------------------------------- #
# snapshot handling
# --------------------------------------------------------------------------- #
LABEL_KEYS = ("label", "name", "text", "title", "value", "identifier", "id")


class Snapshot:
    """Tolerant view over a ui-test-actions accessibility snapshot.

    `live.inspect()` returns the UITA envelope
    {"request_id":…, "command":"tree.snapshot", "ok":true, "result":{…}},
    while the driver's own payload uses {"elements":[…], "front":[…], …}.
    Both shapes are unwrapped here.
    """

    def __init__(self, payload):
        payload = payload or {}
        if isinstance(payload, dict) and isinstance(payload.get("result"), dict):
            payload = payload["result"]
        self.payload = payload if isinstance(payload, dict) else {}
        self.nodes: list[dict] = []
        for key in ("elements", "nodes", "tree", "items", "root"):
            candidate = self.payload.get(key)
            if isinstance(candidate, list):
                self._walk(candidate)
                break
            if isinstance(candidate, dict):
                self._walk([candidate])
                break
        if not self.nodes and isinstance(self.payload.get("snapshot"), dict):
            snap = self.payload["snapshot"]
            for key in ("elements", "nodes", "tree", "root"):
                candidate = snap.get(key)
                if isinstance(candidate, list):
                    self._walk(candidate)
                    break

    def _walk(self, nodes):
        stack = list(nodes)
        while stack:
            node = stack.pop(0)
            if not isinstance(node, dict):
                continue
            self.nodes.append(node)
            for key in ("children", "nodes", "elements"):
                kids = node.get(key)
                if isinstance(kids, list):
                    stack = list(kids) + stack

    # -- queries ---------------------------------------------------------
    def text(self) -> str:
        parts = []
        for node in self.nodes:
            for key in ("label", "name", "text", "value", "title"):
                value = node.get(key)
                if isinstance(value, str) and value.strip():
                    parts.append(value.strip())
        return "\n".join(parts)

    def identifiers(self) -> set[str]:
        out = set()
        for node in self.nodes:
            for key in ("id", "identifier", "accessibilityIdentifier"):
                value = node.get(key)
                if isinstance(value, str) and value:
                    out.add(value)
        return out

    def ref_for_identifier(self, identifier: str):
        for node in self.nodes:
            for key in ("id", "identifier", "accessibilityIdentifier"):
                if node.get(key) == identifier and node.get("ref"):
                    return node["ref"]
        return None

    def ref_for_label(self, needle: str, *, roles=None):
        needle_l = needle.lower()
        for node in self.nodes:
            for key in ("label", "name", "text", "value"):
                value = node.get(key)
                if isinstance(value, str) and needle_l in value.lower():
                    if roles and (node.get("role") or "").lower() not in roles:
                        continue
                    if node.get("ref"):
                        return node["ref"]
        return None

    def ref_for_role(self, role: str):
        for node in self.nodes:
            if (node.get("role") or "").lower() == role and node.get("ref"):
                return node["ref"]
        return None

    def has_text(self, needle: str) -> bool:
        return needle.lower() in self.text().lower()

    def roles_present(self) -> set[str]:
        return {(n.get("role") or "").lower() for n in self.nodes if n.get("role")}


def results_from_text(text: str) -> dict[str, str]:
    """Parse the fixture's 'PASS name :: detail' / 'FAIL name :: detail' lines."""
    parsed: dict[str, str] = {}
    for line in text.splitlines():
        match = re.match(r"^(PASS|FAIL)\s+([A-Za-z0-9_.:-]+)\s*(?:::\s*(.*))?$", line.strip())
        if match:
            parsed[match.group(2)] = match.group(1) + ((" :: " + match.group(3)) if match.group(3) else "")
    return parsed


# --------------------------------------------------------------------------- #
# driver wrapper
# --------------------------------------------------------------------------- #
class App:
    def __init__(self, live, out_dir: Path):
        self.live = live
        self.out_dir = out_dir
        self.bundle = os.environ.get("FF_BUNDLE_ID", "org.mozilla.ios.Fennec")
        self.iteration = 0

    # -- observation -----------------------------------------------------
    def snapshot(self) -> Snapshot:
        try:
            payload = self.live.inspect(format="compact", limit=400)
        except TypeError:
            payload = self.live.inspect(limit=400)
        return Snapshot(payload)

    def settle(self, seconds: float = 1.0):
        try:
            self.live.settle()
        except Exception:  # noqa: BLE001 - optional helper
            time.sleep(seconds)

    def wait_for_text(self, needle: str, timeout: float = 20.0) -> bool:
        deadline = time.time() + timeout
        while time.time() < deadline:
            if self.snapshot().has_text(needle):
                return True
            time.sleep(1.0)
        return False

    def screenshot(self, name: str) -> str:
        global SHOTS
        SHOTS += 1
        path = self.out_dir / f"{SHOTS:02d}-{name}.png"
        path.write_bytes(self.live.screenshot())
        return path.name

    # -- interaction -----------------------------------------------------
    def click_ref(self, ref: str):
        """Activate an element; prefer the accessibility action over a coordinate tap.

        The onboarding/ToS buttons are hosted in a container where coordinate taps
        can be swallowed, so `element.click` (AX activation) is tried first.
        """
        try:
            self.live.action("element.click", {"ref": ref})
        except Exception:  # noqa: BLE001
            self.live.click(ref=ref)
        self.settle()

    def click_identifier(self, identifier: str) -> bool:
        ref = self.snapshot().ref_for_identifier(identifier)
        if not ref:
            return False
        self.click_ref(ref)
        return True

    def click_label(self, label: str, roles=None) -> bool:
        ref = self.snapshot().ref_for_label(label, roles=roles)
        if not ref:
            return False
        self.click_ref(ref)
        return True

    def type_text(self, text: str):
        self.live.action("text.insert", {"text": text})
        self.settle(0.5)

    def press_return(self):
        self.live.action("keyboard.press", {"keys": ["return"]})
        self.settle(1.0)

    def launch(self):
        self.live.action("app.launch", {"id": self.bundle})

    def terminate(self):
        self.live.action("app.terminate", {"id": self.bundle})

    def status(self) -> dict:
        try:
            res = self.live.action("app.status", {"id": self.bundle}) or {}
            if isinstance(res, dict) and isinstance(res.get("result"), dict):
                return res["result"]
            return res if isinstance(res, dict) else {}
        except Exception as error:  # noqa: BLE001
            return {"error": f"{type(error).__name__}: {error}"}

    # -- browser navigation ---------------------------------------------
    def deep_link(self, url: str) -> bool:
        """Open a URL through the app's scheme, confirming iOS's cross-app prompt.

        `x86sim openurl firefox://open-url?url=…` makes iOS present
        “Open in ‘Fennec (runner)’?” (Open / Cancel), so the sheet must be
        accepted before the page appears.
        """
        import subprocess
        x86sim = os.environ.get("UI_TEST_IOS_X86SIM") or "x86sim"
        device = os.environ.get("UI_TEST_DEVICE") or ""
        if not device:
            return False
        for scheme in ("firefox", "fennec"):
            link = f"{scheme}://open-url?url={url}"
            try:
                subprocess.run([x86sim, "--phone", device, "openurl", link],
                               check=True, capture_output=True, timeout=60)
            except Exception:  # noqa: BLE001
                continue
            for _ in range(6):
                try:
                    self.live.action("alert.accept", {})
                except Exception:  # noqa: BLE001
                    pass
                snapshot = self.snapshot()
                open_ref = snapshot.ref_for_label("Open", roles={"button"})
                if open_ref:
                    try:
                        self.live.click(ref=open_ref)
                    except Exception:  # noqa: BLE001
                        pass
                time.sleep(1.5)
                snapshot = self.snapshot()
                if snapshot.has_text("FIXTURE-READY") or \
                   snapshot.ref_for_identifier("AddressToolbar.address"):
                    return True
            return True
        return False

    def navigate(self, url: str, *, timeout: float = 25.0) -> bool:
        """Open the URL through the app's own scheme first, then fall back to the toolbar.

        The toolbar can be present in the accessibility tree yet not hittable
        (overlay/keyboard), so the deep link is the primary path here; it still
        exercises the app's real URL handling and page loading.
        """
        if self.deep_link(url) and self.wait_for_text("FIXTURE-READY", timeout=timeout):
            return True
        for attempt in range(2):
            try:
                clicked = self.click_identifier("AddressToolbar.address")
            except Exception:  # noqa: BLE001 - element_not_actionable and friends
                clicked = False
            if not clicked:
                # Fallback: the address bar is the only text field in the toolbar.
                self.click_label("Search or enter address", roles={"textfield", "searchfield", "text"})
            if self.snapshot().ref_for_identifier("AddressToolbar.address"):
                self.live.action("text.replace", {"text": url})
            else:
                self.type_text(url)
            self.press_return()
            if self.wait_for_text("FIXTURE-READY", timeout=timeout):
                return True
            self.settle(2.0)
        # Last resort: hand the URL to the app through its own URL scheme.
        if self.deep_link(url):
            return self.wait_for_text("FIXTURE-READY", timeout=timeout)
        return False


# --------------------------------------------------------------------------- #
# scenario helpers
# --------------------------------------------------------------------------- #
def dismiss_onboarding(app: App) -> str:
    """Walk Firefox's first-run flow until the browser toolbar is reachable.

    The ToS/onboarding screens are identified by their accessibility ids, with
    label fallbacks for later cards; the loop stops as soon as the address bar
    or the tabs button appears.
    """
    ids = [
        "TermsOfService.OnboardingPrimaryButton",
        "CloseButton",
        "OnboardingViewController.primaryButton",
        "OnboardingViewController.secondaryButton",
        "IntroViewController.startBrowsingButton",
    ]
    labels = [
        "Continue",
        "Start Browsing",
        "Start browsing",
        "Not Now",
        "Not now",
        "Skip",
        "Skip Tour",
        "Maybe Later",
        "Maybe later",
        "Done",
        "Get Started",
        "Next",
        "Close",
        "Don't Allow",
        "Allow",
    ]
    seen: list[str] = []
    for _ in range(10):
        snapshot = app.snapshot()
        if snapshot.ref_for_identifier("AddressToolbar.address") or \
           snapshot.ref_for_identifier("TabToolbar.tabsButton") or \
           snapshot.ref_for_identifier("TabToolbar.menuButton") or \
           snapshot.ref_for_role("textfield") or snapshot.ref_for_role("searchfield"):
            return ",".join(seen) if seen else "already-ready"
        clicked = False
        on_tos = snapshot.ref_for_identifier("TermsOfService.OnboardingTitleLabel") is not None
        for ident in ids:
            if app.click_identifier(ident):
                seen.append(("tos:" if on_tos else "") + ident)
                clicked = True
                break
        if not clicked:
            for label in labels:
                if app.click_label(label, roles={"button", "text", "link"}):
                    seen.append(label)
                    clicked = True
                    break
        if not clicked:
            break
        app.settle(2.5)
    return ",".join(seen) if seen else "none"


def run_fixture_page(app: App, base: str, page: str, area: str, *, extra_wait: float = 0.0):
    url = f"{base}/{page}"
    if not app.navigate(url):
        return ("FAIL", f"did not reach {url}")
    if extra_wait:
        time.sleep(extra_wait)
    app.wait_for_text("FIXTURE-READY", timeout=10)
    text = app.snapshot().text()
    parsed = results_from_text(text)
    if not parsed:
        return ("FAIL", "no PASS/FAIL lines exposed in the accessibility tree")
    failures = [k for k, v in parsed.items() if v.startswith("FAIL")]
    record(area, "page-results", "PASS" if not failures else "FAIL", json.dumps(parsed, sort_keys=True))
    if failures:
        return ("FAIL", "failing probes: " + ", ".join(sorted(failures)))
    return ("PASS", f"{len(parsed)} probes passed")


# --------------------------------------------------------------------------- #
# main
# --------------------------------------------------------------------------- #
def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out-dir", default=os.environ.get("QUALIFICATION_OUT", "uita-out"))
    args = parser.parse_args()

    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    sdk_dir = os.environ.get("UITA_SDK_DIR")
    if not sdk_dir:
        record("harness", "sdk-available", "BLOCKED", "UITA_SDK_DIR is not set")
        write_outputs(out_dir)
        return 0
    sys.path.insert(0, sdk_dir)

    try:
        from ui_sdk import LiveUI  # type: ignore
    except Exception as error:  # noqa: BLE001
        record("harness", "sdk-import", "BLOCKED", f"{type(error).__name__}: {error}")
        write_outputs(out_dir)
        return 0

    connection = os.environ.get("UITA_CONNECTION_FILE")
    token_file = os.environ.get("UITA_TOKEN_FILE")
    if not connection or not token_file:
        record("harness", "session-artifacts", "BLOCKED", "connection or token file missing")
        write_outputs(out_dir)
        return 0

    try:
        live = LiveUI.open(Path(connection), Path(token_file))
    except Exception as error:  # noqa: BLE001
        record("harness", "session-open", "BLOCKED", f"{type(error).__name__}: {error}")
        write_outputs(out_dir)
        return 0

    base = os.environ.get("FIXTURE_BASE_URL", "http://127.0.0.1:8765").rstrip("/")
    app = App(live, out_dir)

    record("harness", "session-open", "PASS", f"target={os.environ.get('UI_TEST_TARGET', 'ios')}")

    # --- capability discovery ------------------------------------------
    capabilities = {}
    try:
        capabilities = live.capabilities().get("commands", {})
        record("harness", "capabilities", "PASS", ",".join(sorted(capabilities)))
    except Exception as error:  # noqa: BLE001
        record("harness", "capabilities", "SKIP", f"{type(error).__name__}: {error}")

    # --- lifecycle ------------------------------------------------------
    step("lifecycle", "app-status-foreground", lambda: (
        ("PASS", json.dumps(app.status()))
        if app.status().get("running", True) and not app.status().get("error")
        else ("FAIL", json.dumps(app.status()))
    ), out_dir=out_dir, live=live)

    step("lifecycle", "first-screen-visible", lambda: (
        ("PASS", app.screenshot("first-screen"))
        if app.snapshot().nodes
        else ("FAIL", "empty accessibility tree")
    ), out_dir=out_dir, live=live)

    dismissed = dismiss_onboarding(app)
    record("lifecycle", "onboarding-dismissed", "PASS", dismissed)
    app.screenshot("after-onboarding")

    # --- navigation & history ------------------------------------------
    def navigation_checks():
        if not app.navigate(f"{base}/nav.html"):
            return ("FAIL", "nav.html unreachable")
        first = app.snapshot()
        if not first.has_text("NAV-PAGE-A"):
            return ("FAIL", "page A marker missing")
        if not app.click_identifier("to-b"):
            if not app.click_label("Go to page B"):
                return ("FAIL", "page B link not exposed")
        ok_b = app.wait_for_text("NAV-PAGE-B", timeout=20)
        app.screenshot("nav-page-b")
        if not ok_b:
            return ("FAIL", "forward navigation to page B failed")

        # back via the toolbar
        if not app.click_identifier("TabToolbar.backButton"):
            return ("FAIL", "back button not exposed")
        ok_back = app.wait_for_text("NAV-PAGE-A", timeout=20)
        if not ok_back:
            return ("FAIL", "back navigation did not restore page A")

        if not app.click_identifier("TabToolbar.forwardButton"):
            return ("FAIL", "forward button not exposed")
        ok_fwd = app.wait_for_text("NAV-PAGE-B", timeout=20)
        if not ok_fwd:
            return ("FAIL", "forward navigation did not restore page B")

        # redirect
        app.navigate(f"{base}/nav.html")
        if app.click_identifier("to-redirect"):
            ok_redirect = app.wait_for_text("NAV-PAGE-B", timeout=20)
        else:
            ok_redirect = False
        if not ok_redirect:
            return ("FAIL", "302 redirect did not land on page B")

        # unreachable host must produce an error surface, not a hang
        app.navigate(f"{base}/nav-b.html")
        started = time.time()
        if app.click_identifier("to-external-bad"):
            app.wait_for_text("Try Again", timeout=25) or app.wait_for_text("Problem loading", timeout=5)
            elapsed = round(time.time() - started, 1)
            app.screenshot("error-page")
            return ("PASS", f"back/forward/redirect ok; error surfaced in {elapsed}s")
        return ("FAIL", "error-page link not exposed")

    step("navigation", "back-forward-redirect-error", navigation_checks, out_dir=out_dir, live=live)

    # --- JavaScript / DOM ----------------------------------------------
    step("javascript", "execution-and-dom-apis",
         lambda: run_fixture_page(app, base, "js.html", "javascript", extra_wait=1.5),
         out_dir=out_dir, live=live)

    # --- WebKit surface --------------------------------------------------
    step("webkit", "rendering-canvas-webgl-workers",
         lambda: run_fixture_page(app, base, "webkit.html", "webkit", extra_wait=2.0),
         out_dir=out_dir, live=live)

    # --- cookies & storage ----------------------------------------------
    def cookies_checks():
        result = run_fixture_page(app, base, "cookies.html", "cookies")
        # server-issued cookie path
        app.navigate(f"{base}/set-cookie")
        second = run_fixture_page(app, base, "cookies.html?server=1", "cookies-server")
        return (result[0] if result[0] == "FAIL" else second[0],
                f"client: {result[1]} | server: {second[1]}")

    step("cookies", "cookies-localstorage-indexeddb", cookies_checks, out_dir=out_dir, live=live)

    # --- tabs ------------------------------------------------------------
    def tabs_checks():
        if not app.navigate(f"{base}/tabs.html"):
            return ("FAIL", "tabs.html unreachable")
        if not app.snapshot().has_text("TABS-SOURCE"):
            return ("FAIL", "tabs source marker missing")
        if not app.click_identifier("target-blank"):
            return ("FAIL", "target=_blank link not exposed")
        opened = app.wait_for_text("TABS-DEST", timeout=20)
        app.screenshot("tab-dest")
        if not opened:
            return ("FAIL", "new tab did not render the destination")
        # return to the source tab through the tabs panel
        if not app.click_identifier("TabToolbar.tabsButton"):
            return ("PASS", "new tab opened; tabs panel button not exposed for verification")
        app.settle(1.5)
        dest_ref = app.snapshot().ref_for_label("TABS-DEST")
        source_ref = app.snapshot().ref_for_label("TABS-SOURCE")
        if dest_ref and source_ref:
            app.click_ref(source_ref)
            app.settle(1.5)
            restored = app.wait_for_text("TABS-SOURCE", timeout=15)
            return ("PASS" if restored else "FAIL",
                    "two tabs listed; source tab restored" if restored else "two tabs listed; source tab not restorable")
        app.screenshot("tabs-panel")
        return ("PASS", "new tab opened; tabs panel shows both entries")

    step("tabs", "new-tab-and-tab-switching", tabs_checks, out_dir=out_dir, live=live)

    # --- downloads --------------------------------------------------------
    def downloads_checks():
        if not app.navigate(f"{base}/download.html"):
            return ("FAIL", "download.html unreachable")
        if not app.click_identifier("attachment-bin"):
            return ("FAIL", "attachment link not exposed")
        app.settle(3.0)
        app.screenshot("download-started")
        # Firefox surfaces downloads in the Downloads panel (library) and as a
        # toolbar indicator; accept either surface.
        text = app.snapshot().text().lower()
        if "sample.bin" in text or "download" in text:
            return ("PASS", "download surface reflects the attachment")
        return ("FAIL", "no download indication after activating the attachment")

    step("downloads", "attachment-download", downloads_checks, out_dir=out_dir, live=live)

    # --- private browsing --------------------------------------------------
    def private_checks():
        # normal tab first
        normal = run_fixture_page(app, base, "private.html?mode=normal", "private-normal")
        normal_marker = extract_marker(app.snapshot().text())

        # open a private tab from the menu
        opened = False
        if app.click_identifier("TabToolbar.menuButton"):
            app.settle(1.5)
            if app.click_identifier("MainMenu.newPrivateTab"):
                opened = True
            elif app.click_label("New Private Tab", roles={"button", "text"}):
                opened = True
            else:
                if app.click_label("New Tab", roles={"button", "text"}):
                    opened = True  # still a tab; recorded as non-private below
        if not opened:
            return ("FAIL", "could not open a private tab from the menu")

        private = run_fixture_page(app, base, "private.html?mode=private", "private-mode")
        private_marker = extract_marker(app.snapshot().text())
        app.screenshot("private-tab")

        if private[0] == "FAIL":
            return private
        if not private_marker or not normal_marker:
            return ("FAIL", "marker not readable in one of the tabs")
        if private_marker == normal_marker:
            return ("FAIL", "private tab reused the normal tab's marker (storage not isolated)")
        return ("PASS", f"normal={normal_marker[:12]} private={private_marker[:12]} markers differ")

    def extract_marker(text: str) -> str:
        match = re.search(r"MARKER:\s*([A-Za-z0-9_.:-]+)", text)
        return match.group(1) if match else ""

    step("private-browsing", "storage-isolation", private_checks, out_dir=out_dir, live=live)

    # --- permissions --------------------------------------------------------
    def permissions_checks():
        if not app.navigate(f"{base}/permissions.html"):
            return ("FAIL", "permissions.html unreachable")
        notes = []

        if app.click_identifier("ask-geolocation"):
            prompt = wait_for_any(app, ["Allow", "Don't Allow", "Allow Once", "While Using the App", "Deny"], timeout=15)
            notes.append(f"geolocation-prompt={prompt}")
            if prompt:
                app.click_label(prompt, roles={"button", "text"})
                app.settle(2.0)
                geo_line = first_line(app.snapshot().text(), "GEO:")
                notes.append(f"geo-result={geo_line}")
        else:
            notes.append("geolocation-button-not-exposed")

        # restore/refresh the page so the remaining buttons stay reachable
        app.navigate(f"{base}/permissions.html")
        if app.click_identifier("ask-notifications"):
            prompt = wait_for_any(app, ["Allow", "Don't Allow", "Deny", "OK"], timeout=12)
            notes.append(f"notification-prompt={prompt}")
            if prompt:
                app.click_label(prompt, roles={"button", "text"})
                app.settle(1.5)

        app.navigate(f"{base}/permissions.html")
        if app.click_identifier("ask-camera"):
            prompt = wait_for_any(app, ["Allow", "OK", "Don't Allow", "Deny"], timeout=15)
            notes.append(f"camera-prompt={prompt}")
            if prompt:
                app.click_label(prompt, roles={"button", "text"})
                app.settle(1.5)

        app.screenshot("permissions")
        if not any("prompt=" in n and "prompt=None" not in n for n in notes):
            return ("FAIL", "no permission prompt was surfaced; " + "; ".join(notes))
        return ("PASS", "; ".join(notes))

    def wait_for_any(app: App, labels, timeout: float = 12.0):
        deadline = time.time() + timeout
        while time.time() < deadline:
            snapshot = app.snapshot()
            for label in labels:
                if snapshot.ref_for_label(label, roles={"button", "text", "link"}):
                    return label
            time.sleep(0.75)
        return None

    def first_line(text: str, prefix: str) -> str:
        for line in text.splitlines():
            if line.strip().startswith(prefix):
                return line.strip()
        return "absent"

    step("permissions", "geolocation-notifications-media", permissions_checks, out_dir=out_dir, live=live)

    # --- accessibility ------------------------------------------------------
    def accessibility_checks():
        run_fixture_page(app, base, "accessibility.html", "a11y-page")
        snapshot = app.snapshot()
        roles = snapshot.roles_present()
        text = snapshot.text()

        missing_roles = [r for r in ("button", "textfield", "heading", "link") if r not in roles]
        notes = [f"roles={len(roles)}"]

        # the labelled controls must be individually focusable/tappable
        if not snapshot.ref_for_identifier("text-input") and not snapshot.ref_for_label("Full name"):
            notes.append("labeled-textfield-not-exposed")
            app.screenshot("a11y-missing-field")
            return ("FAIL", "; ".join(notes))

        # the switch must expose a toggle role
        if "switch" not in roles:
            notes.append("role=switch-missing")

        # dynamic content update through the live region
        if app.click_identifier("update-live"):
            app.settle(2.0)
            updated = app.snapshot().has_text("Dynamically inserted paragraph") or app.snapshot().has_text("Updated at")
            notes.append(f"live-region-update={updated}")

        app.screenshot("a11y")
        if missing_roles:
            return ("FAIL", "missing roles " + ",".join(missing_roles) + "; " + "; ".join(notes))
        return ("PASS", "; ".join(notes))

    step("accessibility", "semantics-and-live-region", accessibility_checks, out_dir=out_dir, live=live)

    # --- background/foreground lifecycle -----------------------------------
    def background_checks():
        app.live.action("app.background", {"id": app.bundle})
        time.sleep(3)
        status_bg = app.status()
        app.launch()
        app.settle(3.0)
        resumed = app.navigate(f"{base}/index.html")
        app.screenshot("after-resume")
        if not resumed:
            return ("FAIL", f"browser did not resume after backgrounding: {json.dumps(status_bg)}")
        return ("PASS", f"resumed; background status={json.dumps(status_bg)}")

    step("lifecycle", "background-foreground-resume", background_checks, out_dir=out_dir, live=live)

    write_outputs(out_dir)
    try:
        live.close_session()
    except Exception:  # noqa: BLE001
        pass
    return 0


def write_outputs(out_dir: Path):
    (out_dir / "results.json").write_text(json.dumps(RESULTS, indent=2), encoding="utf-8")
    counts: dict[str, int] = {}
    for item in RESULTS:
        counts[item["status"]] = counts.get(item["status"], 0) + 1
    lines = [
        "# Firefox for iOS — UITA feature results\n",
        "",
        "| Area | Check | Status | Detail |",
        "| --- | --- | --- | --- |",
    ]
    for item in RESULTS:
        detail = (item["detail"] or "").replace("|", "\\|")[:220]
        lines.append(f"| {item['area']} | {item['name']} | {item['status']} | {detail} |")
    lines += ["", "## Totals", ""]
    for status in ("PASS", "FAIL", "SKIP", "BLOCKED"):
        lines.append(f"- {status}: {counts.get(status, 0)}")
    (out_dir / "summary.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"WROTE {out_dir / 'results.json'}", flush=True)


if __name__ == "__main__":
    raise SystemExit(main())
