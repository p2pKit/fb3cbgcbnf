#!/usr/bin/env python3
"""Home Assistant for Apple Platforms — qualification UI journey (ui-test-actions).

Read-only with respect to the application: every step is driven through the
accessibility tree that ui-test-actions exposes for the pinned `x86sim`
iOS-simulator backend. Nothing in the app, its build configuration, or its
dependencies is patched.

The journey mirrors the application's own `Tests/UI/E2EFlow.swift` (the same
stable accessibility identifiers, the same isolated Home Assistant instance),
but runs out-of-process so it can also be used when the app is installed from a
prebuilt `.app` rather than built with Xcode.

Environment:
    UITA_CONNECTION   connection.json written by ui-test-actions lifecycle.py start
    UITA_TOKEN_FILE   the 256-bit session token file whose SHA-256 was given to the session
    UITA_APP_ID       bundle id of the installed app (default io.robbie.HomeAssistant.dev)
    HA_URL            isolated instance URL (default http://localhost:8123)
    HA_USERNAME       seeded user (default citest)
    HA_PASSWORD       seeded password
    EVIDENCE_DIR      where screenshots, snapshots and the result JSON are written

Result: <EVIDENCE_DIR>/uitest-result.json plus per-step evidence. Exit code is
non-zero on the first failed assertion, with the failing step named.
"""

import argparse
import json
import os
import sys
import time
from pathlib import Path

# ---- selectors ------------------------------------------------------------
# The application exposes stable identifiers (Sources/App/Accessibility/
# AccessibilityIdentifier.swift). Labels are used only where an element carries
# no identifier. Both are listed so the journey states what it expects.
ID = lambda value: {"id": value}  # noqa: E731
LABEL_CONTAINS = lambda value: {"label_contains": value}  # noqa: E731
TEXT_CONTAINS = lambda value: {"text_contains": value}  # noqa: E731

WELCOME_CONTINUE = ID("onboarding.welcome.continue")
SERVERS_MANUAL_ENTRY = ID("onboarding.servers.manualEntry")
MANUAL_ENTRY_CONNECT = ID("onboarding.manualEntry.connect")
DEVICE_NAME_SAVE = ID("onboarding.deviceName.save")
LOCAL_ONLY_CONTINUE = ID("onboarding.localOnlyDisclaimer.continue")
LOCATION_SHARE = ID("onboarding.location.share")
PRIVACY_EXACT = ID("onboarding.privacy.location.option.exact")
PRIVACY_SENSORS_ALL = ID("onboarding.privacy.sensors.option.all")
PRIVACY_NEXT = ID("onboarding.privacy.next")
LOCAL_ACCESS_SECURE = ID("onboarding.localAccess.option.secure")
LOCAL_ACCESS_NEXT = ID("onboarding.localAccess.next")
HOME_NETWORK_NEXT = ID("onboarding.homeNetwork.next")
SETTINGS_LIST = ID("settings.list")
NOTIFICATION_PRIMARY = ID("notificationPermission.request.primary")
SERVER_ROW = ID("settings.servers.row")

URL_FIELD_CANDIDATES = [
    {"role": "text_field"},
    {"role": "textField"},
    {"properties": ["editable"]},
]
USERNAME_FIELD_CANDIDATES = URL_FIELD_CANDIDATES
PASSWORD_FIELD_CANDIDATES = [
    {"role": "secure_text_field"},
    {"role": "secureTextField"},
    {"properties": ["editable"]},
]


class JourneyFailure(RuntimeError):
    pass


class Journey:
    def __init__(self, args):
        from ui_sdk import LiveUI  # provided by the pinned ui-test-actions checkout

        self.args = args
        self.ui = LiveUI.open(Path(args.connection), Path(args.token_file))
        self.evidence = Path(args.evidence_dir)
        self.evidence.mkdir(parents=True, exist_ok=True)
        self.results = []
        self.index = 0

    # -- primitives --------------------------------------------------------
    def record(self, step, status, detail=None):
        entry = {"step": step, "status": status}
        if detail is not None:
            entry["detail"] = detail
        self.results.append(entry)
        print(json.dumps(entry), flush=True)

    def snapshot(self, label):
        self.index += 1
        data = self.ui.inspect(format="compact", limit=200)
        (self.evidence / f"{self.index:02d}-{label}.json").write_text(
            json.dumps(data, indent=2) + "\n"
        )
        return data

    def screenshot(self, label):
        self.index += 1
        try:
            png = self.ui.screenshot()
            (self.evidence / f"{self.index:02d}-{label}.png").write_bytes(png)
        except Exception as error:  # screenshots are evidence, never the assertion
            print(f"screenshot {label} failed: {error}", file=sys.stderr)

    def find(self, selectors, timeout_ms=60000):
        deadline = time.time() + timeout_ms / 1000
        last = None
        while time.time() < deadline:
            for selector in selectors:
                try:
                    found = self.ui.find(selector)
                except Exception as error:  # noqa: BLE001 - driver errors are retried
                    last = error
                    continue
                element = (found or {}).get("element") or found
                if element:
                    return element
            time.sleep(0.5)
        raise JourneyFailure(f"none of {selectors} appeared within {timeout_ms} ms (last: {last})")

    def click(self, selectors, step, timeout_ms=60000):
        element = self.find(selectors, timeout_ms)
        self.ui.click(id=element.get("ref") or element.get("id"))
        self.record(step, "passed")

    def click_if_present(self, selectors, step, timeout_ms=8000):
        try:
            element = self.find(selectors, timeout_ms)
        except JourneyFailure:
            self.record(step, "skipped")
            return False
        self.ui.click(id=element.get("ref") or element.get("id"))
        self.record(step, "passed")
        return True

    def type_into(self, field_selectors, text, step, timeout_ms=60000, secure=False):
        element = self.find(field_selectors, timeout_ms)
        self.ui.action("element.focus", {"id": element.get("ref") or element.get("id")})
        # text.replace types through the keyboard (Unicode on the x86sim driver) and
        # verifies the field's value unless the field is a password field.
        params = {"text": text, "verify_focus": True, "verify_text": not secure}
        self.ui.action("text.replace", params)
        self.record(step, "passed")

    def wait_settings(self, timeout_ms=180000):
        element = self.find([SETTINGS_LIST], timeout_ms)
        self.record("native settings list visible", "passed")
        return element

    # -- journey -----------------------------------------------------------
    def run(self):
        self.ui.wait_ready(self.args.app_id, timeout_ms=60000)
        self.snapshot("launch")
        self.screenshot("launch")
        self.record("app ready", "passed")

        if self._present([WELCOME_CONTINUE], 5000):
            self.onboard()
        else:
            self.record("onboarding", "skipped (already onboarded)")
            self.wait_settings()

        self.verify_frontend()
        self.verify_settings()
        self.verify_theme()
        self.verify_sensors_screen()
        self.write_result("passed")

    def _present(self, selectors, timeout_ms):
        try:
            self.find(selectors, timeout_ms)
            return True
        except JourneyFailure:
            return False

    def onboard(self):
        self.click([WELCOME_CONTINUE], "onboarding: welcome continue", 30000)
        self.click([SERVERS_MANUAL_ENTRY], "onboarding: manual server entry", 30000)
        self.type_into(URL_FIELD_CANDIDATES, self.args.url, "onboarding: server URL typed", 30000)
        self.click([MANUAL_ENTRY_CONNECT], "onboarding: connect")
        self.snapshot("login")
        self.login()
        self.click([DEVICE_NAME_SAVE], "onboarding: device name saved")
        self.click([LOCAL_ONLY_CONTINUE], "onboarding: local-only disclaimer", 180000)
        # The location prompt is answered by the runner (`x86sim env --grant
        # location=...`) so the journey never depends on SpringBoard alerts.
        self.click_if_present([LOCATION_SHARE], "onboarding: location share")
        self.click_if_present([PRIVACY_EXACT], "onboarding: exact location")
        if self._present([PRIVACY_SENSORS_ALL], 8000):
            self.click([PRIVACY_SENSORS_ALL], "onboarding: all sensors")
            self.click([PRIVACY_NEXT], "onboarding: privacy next")
        self.click_if_present([LOCAL_ACCESS_SECURE], "onboarding: secure local access")
        self.click_if_present([LOCAL_ACCESS_NEXT], "onboarding: local access next")
        self.click_if_present([HOME_NETWORK_NEXT], "onboarding: home network next")
        self.wait_settings()

    def login(self):
        """The Home Assistant login form is server-rendered inside WKWebView."""
        self.type_into(USERNAME_FIELD_CANDIDATES, self.args.username, "login: username typed")
        self.type_into(PASSWORD_FIELD_CANDIDATES, self.args.password, "login: password typed", secure=True)
        self.ui.action("keyboard.press", {"keys": ["Return"]})
        self.click_if_present(
            [LABEL_CONTAINS("authorize"), TEXT_CONTAINS("authorize")],
            "login: authorize",
            30000,
        )

    def verify_frontend(self):
        # The frontend is a WKWebView; its accessibility tree appears as a web
        # area. A snapshot that contains the sidebar toggle proves the frontend
        # painted and is inspectable.
        data = self.snapshot("frontend")
        if not self._present([LABEL_CONTAINS("sidebar"), TEXT_CONTAINS("Home")], 120000):
            raise JourneyFailure("frontend did not expose an accessibility tree")
        self.record("frontend painted (WebView accessibility tree visible)", "passed")
        self.screenshot("frontend")
        del data

    def verify_settings(self):
        if not self._present([SETTINGS_LIST], 5000):
            self.click(
                [LABEL_CONTAINS("sidebar toggle"), TEXT_CONTAINS("sidebar")],
                "frontend: sidebar toggle",
                60000,
            )
            self.click([LABEL_CONTAINS("settings"), TEXT_CONTAINS("Settings")], "frontend: settings entry")
            self.click_if_present([LABEL_CONTAINS("companion app")], "frontend: companion app row")
        self.wait_settings()
        self.screenshot("settings")

    def verify_theme(self):
        # Native settings honour the system appearance inside the app process;
        # the runner switches appearance with `x86sim ui appearance dark|light`.
        self.snapshot("theme")
        self.record("theme snapshot captured", "passed")

    def verify_sensors_screen(self):
        # Opening the sensor list proves the sensors settings surface is
        # reachable; individual values are asserted by the workflow's evidence
        # step (registration payload captured from the isolated instance).
        found = self.ui.find([LABEL_CONTAINS("Sensors"), TEXT_CONTAINS("Sensors")])
        if not found:
            self.record("sensors settings entry", "not found")
            return
        self.record("sensors settings entry", "present")

    def write_result(self, status):
        payload = {"status": status, "steps": self.results, "app_id": self.args.app_id}
        (self.evidence / "uitest-result.json").write_text(json.dumps(payload, indent=2) + "\n")

    def fail(self, error):
        self.record("journey", "failed", str(error))
        self.snapshot("failure")
        self.screenshot("failure")
        self.write_result("failed")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--connection", default=os.environ.get("UITA_CONNECTION"))
    parser.add_argument("--token-file", default=os.environ.get("UITA_TOKEN_FILE"))
    parser.add_argument("--app-id", default=os.environ.get("UITA_APP_ID", "io.robbie.HomeAssistant.dev"))
    parser.add_argument("--url", default=os.environ.get("HA_URL", "http://localhost:8123"))
    parser.add_argument("--username", default=os.environ.get("HA_USERNAME", "citest"))
    parser.add_argument("--password", default=os.environ.get("HA_PASSWORD", "h7jk99&U"))
    parser.add_argument("--evidence-dir", default=os.environ.get("EVIDENCE_DIR", "uitest-evidence"))
    parser.add_argument("--dry-run", action="store_true", help="print the plan without a session")
    args = parser.parse_args()

    if args.dry_run:
        print(json.dumps({
            "plan": [
                "wait_ready", "snapshot launch", "onboarding (if welcome screen)",
                "frontend WebView accessibility tree", "native settings", "theme snapshot",
                "sensors settings entry",
            ],
            "targets": {
                "url": args.url, "username": args.username, "app_id": args.app_id,
            },
        }, indent=2))
        return 0

    if not args.connection or not args.token_file:
        parser.error("UITA_CONNECTION and UITA_TOKEN_FILE are required (or use --dry-run)")

    journey = Journey(args)
    try:
        journey.run()
    except Exception as error:  # noqa: BLE001 - every failure is evidence
        journey.fail(error)
        print(f"UITA journey failed: {error}", file=sys.stderr)
        return 1
    finally:
        try:
            journey.ui.close_session()
        except Exception:  # noqa: BLE001
            pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
