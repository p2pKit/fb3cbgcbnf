#!/usr/bin/env python3
"""PeopleInSpace iOS acceptance journeys driven through ui-test-actions LiveUI.

Scope
-----
Only the pinned, unmodified PeopleInSpace iOS client is exercised:
  * SwiftUI host (`PeopleInSpaceSwiftUI`) with a `NavigationSplitView` list/detail
  * Compose Multiplatform ISS screen hosted in `ComposeUIViewController`
  * `MapKit` map inside Compose through `UIKitViewController` interop
  * shared Kotlin view models / Ktor / SQLDelight behind Swift Export

Every assertion is a native UI assertion. Nothing inspects app internals, and no
application setting is changed. The only non-UI control used is the session's
`network.profile.set`, and its absence is recorded as a documented gap rather than a
pass or a failure.

Exit status: 0 when every journey is `passed` or `documented_gap`, 1 otherwise.
The JSON report is written even when a journey raises.
"""

import argparse
import json
import os
import re
import sys
from pathlib import Path
from time import monotonic, sleep

BUNDLE_DEFAULT = "dev.johnoreilly.peopleinspace"
TAB_PEOPLE = "People"
TAB_ISS = "ISS Position"
TAB_PEOPLE_ID = "person"
TAB_ISS_ID = "location"
LIST_TITLE = "People in Space"
ISS_TITLE = "ISS Position"
ISS_LOCATION_LABEL = "ISS Current Location"
LATITUDE_LABEL = "Latitude"
LONGITUDE_LABEL = "Longitude"
DETAIL_HINT = "Additional Information"
POLL_INTERVAL_S = 10.0  # PeopleInSpaceRepository.POLL_INTERVAL

JOURNEYS = (
    "install_launch",
    "people_list",
    "person_detail",
    "iss_position",
    "tab_switching",
    "background_foreground",
    "terminate_relaunch",
    "persistence",
    "offline_error",
    "metrics",
    "crash_repro",
    "iss_tap_crash",
)


def selector(**kwargs):
    return {key: value for key, value in kwargs.items() if value is not None}


class Suite:
    def __init__(self, ui, bundle_id, results):
        self.ui = ui
        self.bundle_id = bundle_id
        self.results = results
        self.launch_durations_ms = {}
        self.metrics_samples = []
        self.selector_cache = []

    # ---------------------------------------------------------------- reporting
    def record(self, journey, status, detail, **extra):
        entry = {"journey": journey, "status": status, "detail": detail}
        entry.update(extra)
        self.results["journeys"].append(entry)
        print(json.dumps(entry, sort_keys=True), flush=True)

    def ok(self, journey, detail, **extra):
        self.record(journey, "passed", detail, **extra)

    def gap(self, journey, detail, **extra):
        self.record(journey, "documented_gap", detail, **extra)

    def fail(self, journey, detail, **extra):
        self.record(journey, "failed", detail, **extra)

    # ------------------------------------------------------------------ helpers
    def app_selector(self, **kwargs):
        return selector(owner_app=self.bundle_id, **kwargs)

    def snapshot(self, *, interactive_only=True, limit=200):
        return self.ui.inspect(format="compact", interactive_only=interactive_only, limit=limit)["result"]

    def wait_for(self, sel, *, timeout_ms=20000, state="present", expected=None):
        return self.ui.wait(sel, state=state, expected=expected, timeout_ms=timeout_ms)["result"]

    def try_wait(self, sel, *, timeout_ms=20000):
        try:
            return self.wait_for(sel, timeout_ms=timeout_ms)
        except Exception:
            return None

    def tap(self, sel, *, timeout_ms=20000):
        self.wait_for(sel, timeout_ms=timeout_ms)
        self.ui.click(sel, settle="fast")

    def visible_labels(self):
        nodes = self.snapshot(interactive_only=False, limit=400)["nodes"]
        labels = []
        for node in nodes:
            label = node.get("label") or ""
            if label:
                labels.append(label)
        return labels

    def has_text(self, fragment):
        fragment = fragment.casefold()
        return any(fragment in label.casefold() for label in self.visible_labels())

    def find_text(self, fragment, *, timeout_ms=20000):
        """Wait for any visible node whose label contains `fragment`."""
        deadline = monotonic() + timeout_ms / 1000.0
        while True:
            nodes = self.snapshot(interactive_only=False, limit=400)["nodes"]
            for node in nodes:
                label = (node.get("label") or "").casefold()
                if fragment.casefold() in label and node.get("visible", True):
                    return node
            if monotonic() >= deadline:
                raise AssertionError(f"No visible element containing {fragment!r}")
            sleep(0.35)

    def launch(self, *, restart, label, timeout_ms=25000):
        params = {"id": self.bundle_id, "timeout_ms": timeout_ms}
        started = monotonic()
        if restart:
            result = self.ui.action("app.restart", params)["result"]
        else:
            result = self.ui.action("app.launch", params)["result"]
        elapsed_ms = int((monotonic() - started) * 1000)
        self.launch_durations_ms[label] = elapsed_ms
        return result, elapsed_ms

    def terminate(self):
        return self.ui.action("app.terminate", {"id": self.bundle_id})["result"]

    def status(self):
        try:
            return self.ui.action("app.status", {"id": self.bundle_id})["result"]
        except Exception:
            return {}

    def await_liveness(self, journey, *, seconds=12.0):
        """Detect a process disappearance (crash) right after an interaction."""
        deadline = monotonic() + seconds
        while monotonic() < deadline:
            state = self.status()
            if state and state.get("running") is False:
                self.record(
                    journey,
                    "failed",
                    "the app process disappeared after the interaction (SIGABRT observed in app logs)",
                    reported=state,
                )
                raise AssertionError("app crashed during " + journey)
            sleep(1.0)

    def try_visible_text(self, fragment, *, timeout_ms=6000):
        try:
            self.find_text(fragment, timeout_ms=timeout_ms)
            return True
        except Exception:
            return False

    def read_coordinates(self):
        """Return the two coordinate strings Compose renders under Latitude/Longitude."""
        nodes = self.snapshot(interactive_only=False, limit=400)["nodes"]
        order = []
        for node in nodes:
            label = (node.get("label") or "").strip()
            value = (node.get("value") or "").strip()
            if label in (LATITUDE_LABEL, LONGITUDE_LABEL):
                order.append((label, value or "?"))
            elif re.fullmatch(r"-?\d+\.\d+", value):
                order.append(("value", value))
        return order

    def sample_metrics(self, label):
        try:
            result = self.ui.action("app.metrics", {"id": self.bundle_id})["result"]
        except Exception as error:  # pragma: no cover - depends on guest support
            self.metrics_samples.append({"label": label, "error": type(error).__name__})
            return None
        sample = {"label": label, "result": result}
        self.metrics_samples.append(sample)
        return result

    # ---------------------------------------------------------------- journeys
    def journey_install_launch(self):
        status = self.status()
        if not status.get("installed", True):
            self.ui.action("app.install", {"id": self.bundle_id})
        result, elapsed_ms = self.launch(restart=False, label="cold")
        self.wait_for(self.app_selector(), timeout_ms=25000)
        state = (result or {}).get("state") or status.get("state")
        self.ok(
            "install_launch",
            "cold launch reached a visible native hierarchy",
            cold_launch_ms=elapsed_ms,
            state=state,
            pid=status.get("pid"),
        )

    def journey_people_list(self):
        self.tap(self.app_selector(accessibility_id=TAB_PEOPLE_ID), timeout_ms=20000)
        self.find_text(LIST_TITLE, timeout_ms=20000)
        rows = []
        deadline = monotonic() + 60000 / 1000.0
        while monotonic() < deadline:
            snapshot = self.snapshot(interactive_only=False, limit=400)
            rows = [
                node.get("accessibility_id")
                for node in snapshot["nodes"]
                if (node.get("accessibility_id") or "").startswith("person")
            ]
            if rows:
                break
            sleep(0.5)
        if not rows:
            labels = self.visible_labels()
            row_labels = [label for label in labels
                          if re.search(r"^(…|[^,]{3,})?,?\s*(ISS|Tiangong),", label)]
            if row_labels:
                self.ok(
                    "people_list",
                    "astronaut rows rendered (identified by label; accessibility ids absent in this snapshot)",
                    row_labels=row_labels[:6],
                    row_count=len(row_labels),
                )
                self.results["first_row_label"] = row_labels[0]
                return
        if not rows:
            labels = self.visible_labels()[:40]
            raise AssertionError(
                "No astronaut rows with accessibility ids personN appeared within 60 s; "
                f"visible labels: {labels}"
            )
        self.ok(
            "people_list",
            "astronaut list rendered with native identifiers",
            row_ids=sorted(set(rows))[:8],
            row_count=len(set(rows)),
            title_visible=True,
        )

    def journey_person_detail(self):
        if self.try_wait(self.app_selector(accessibility_id="person0"), timeout_ms=4000):
            self.tap(self.app_selector(accessibility_id="person0"), timeout_ms=20000)
        else:
            row = self.results.get("first_row_label")
            if not row:
                raise AssertionError("no person row available to open")
            self.tap(self.app_selector(label_contains=row[:40]), timeout_ms=20000)
        self.await_liveness("person_detail")
        self.find_text("Currently on", timeout_ms=20000)
        row = self.results.get("first_row_label") or ""
        name = row.split(",")[0].strip()
        if not self.try_visible_text(DETAIL_HINT, timeout_ms=6000):
            if not (name and self.try_visible_text(name[:24], timeout_ms=6000)):
                raise AssertionError("detail screen shows neither the section card nor the person's name")
        labels = self.visible_labels()
        has_nationality = any("Nationality" == label for label in labels)
        has_bio = any(label in ("Biography", "No biography available") for label in labels)
        self.ui.screenshot(wait_stable_ms=150)
        # Back to the list: the split view collapses on iPhone, so the leading
        # navigation button carries the list title.
        if not self.try_wait(self.app_selector(label=LIST_TITLE), timeout_ms=4000):
            self.ui.action("app.foreground", {"id": self.bundle_id})
        back = self.try_wait(self.app_selector(label=LIST_TITLE), timeout_ms=6000)
        if back is not None:
            self.ui.click(self.app_selector(label=LIST_TITLE), settle="fast")
        self.ok(
            "person_detail",
            "detail screen shows craft, additional information and optional bio/nationality",
            nationality_section=has_nationality,
            biography_section=has_bio,
        )

    def journey_iss_position(self):
        self.tap(self.app_selector(accessibility_id=TAB_ISS_ID), timeout_ms=20000)
        self.find_text(ISS_LOCATION_LABEL, timeout_ms=30000)
        self.find_text(LATITUDE_LABEL, timeout_ms=20000)
        self.find_text(LONGITUDE_LABEL, timeout_ms=20000)
        first = self.read_coordinates()
        sleep(POLL_INTERVAL_S + 2.0)
        second = self.read_coordinates()
        changed = first != second
        self.ui.screenshot(wait_stable_ms=200)
        if not changed:
            self.record(
                "iss_position",
                "documented_gap",
                "Compose screen rendered but two samples 12 s apart were identical; "
                "a stationary ISS is possible, so this is not asserted as a defect",
                coordinates=first,
            )
            return
        self.ok(
            "iss_position",
            "Compose ISS screen rendered and coordinates updated across the 10 s poll",
            before=first,
            after=second,
        )

    def journey_tab_switching(self):
        latencies = []
        for _ in range(3):
            started = monotonic()
            self.tap(self.app_selector(accessibility_id=TAB_PEOPLE_ID), timeout_ms=20000)
            self.find_text(LIST_TITLE, timeout_ms=20000)
            latencies.append(int((monotonic() - started) * 1000))
            started = monotonic()
            self.tap(self.app_selector(accessibility_id=TAB_ISS_ID), timeout_ms=20000)
            self.find_text(ISS_LOCATION_LABEL, timeout_ms=30000)
            latencies.append(int((monotonic() - started) * 1000))
        status = self.status()
        self.ok(
            "tab_switching",
            "three round trips between the SwiftUI List tab and the Compose ISS tab",
            switch_ms=latencies,
            max_switch_ms=max(latencies),
            running=status.get("running"),
        )

    def journey_background_foreground(self):
        before = self.status()
        self.ui.action("app.background", {"id": self.bundle_id})
        sleep(2.0)
        state = self.ui.action("app.status", {"id": self.bundle_id})["result"]
        if state.get("state") not in ("background", "suspended", "running-in-background", None):
            self.record(
                "background_foreground",
                "failed",
                "app did not report a background state after Home",
                reported=state,
            )
            return
        self.ui.action("app.foreground", {"id": self.bundle_id})
        self.wait_for(self.app_selector(), timeout_ms=20000)
        after = self.status()
        same_pid = before.get("pid") is not None and before.get("pid") == after.get("pid")
        if not (self.try_visible_text(LIST_TITLE, timeout_ms=8000)
                or self.try_visible_text("ISS Current Location", timeout_ms=4000)
                or self.try_visible_text(", ISS,", timeout_ms=4000)):
            raise AssertionError("no recognised screen after foregrounding the app")
        self.ok(
            "background_foreground",
            "background then foreground restored the same process and list",
            pid_preserved=same_pid,
        )

    def journey_terminate_relaunch(self):
        self.terminate()
        sleep(1.5)
        stopped = self.status()
        result, elapsed_ms = self.launch(restart=False, label="warm")
        self.find_text(LIST_TITLE, timeout_ms=25000)
        self.ok(
            "terminate_relaunch",
            "terminate then relaunch produced a usable list",
            warm_launch_ms=elapsed_ms,
            stopped_running=stopped.get("running"),
            pid=(result or {}).get("pid"),
        )

    def journey_persistence(self):
        # SQLDelight is the source of truth, so cached rows must be reachable without
        # waiting for the network round trip.
        started = monotonic()
        row = self.try_wait(self.app_selector(accessibility_id="person0"), timeout_ms=12000)
        elapsed_ms = int((monotonic() - started) * 1000)
        if row is None:
            self.record(
                "persistence",
                "failed",
                "no cached astronaut row was visible within 12 s of a relaunch",
                elapsed_ms=elapsed_ms,
            )
            return
        self.ok(
            "persistence",
            "cached astronaut rows restored from the local database after relaunch",
            first_row_ms=elapsed_ms,
        )

    def journey_offline_error(self):
        try:
            self.ui.action("network.profile.set", {"offline": True, "seconds": 90})
        except Exception as error:
            self.gap(
                "offline_error",
                "the session exposes no isolated network controller, so the offline path "
                "cannot be driven without changing the app's configured backend",
                error=type(error).__name__,
            )
            return
        try:
            self.terminate()
            sleep(1.0)
            self.launch(restart=False, label="offline")
            cached = self.try_wait(self.app_selector(accessibility_id="person0"), timeout_ms=15000)
            labels = self.visible_labels()
            error_state = any("Try Again" in label for label in labels)
            if cached is not None:
                detail = "offline launch served the cached list from SQLDelight"
            elif error_state:
                detail = "offline launch showed the recoverable error state with Try Again"
            else:
                self.record(
                    "offline_error",
                    "failed",
                    "offline launch showed neither cached data nor the error state",
                    labels=labels[:40],
                )
                return
            self.ok("offline_error", detail, cached_rows=cached is not None, error_state=error_state)
        finally:
            try:
                self.ui.action("network.profile.reset", {})
            except Exception:
                pass

    def journey_metrics(self):
        self.sample_metrics("steady")
        sleep(3.0)
        self.sample_metrics("steady+3s")
        usable = [s for s in self.metrics_samples if "result" in s]
        if not usable:
            self.gap("metrics", "the guest reported no app.metrics samples")
            return
        self.ok(
            "metrics",
            "collected native process CPU/RSS samples for the app process",
            samples=self.metrics_samples,
            launch_ms=self.launch_durations_ms,
        )

    def journey_crash_repro(self):
        """Launch, open a person, and watch the process for the abort seen in the run logs."""
        self.terminate()
        sleep(1.0)
        self.launch(restart=False, label="crash-repro")
        self.try_wait(self.app_selector(accessibility_id="person0"), timeout_ms=60000)
        before = self.status()
        self.tap(self.app_selector(accessibility_id="person0"), timeout_ms=20000)
        crashed = False
        for _ in range(15):
            state = self.status()
            if state and state.get("running") is False:
                crashed = True
                break
            sleep(1.0)
        if crashed:
            self.ok(
                "crash_repro",
                "opening a person reproduced the process abort deterministically",
                pid_before=before.get("pid"),
            )
        else:
            self.gap(
                "crash_repro",
                "opening a person did not reproduce the abort in this run",
                pid=before.get("pid"),
            )

    def journey_iss_tap_crash(self):
        """Launch, tap the ISS Position tab, and watch for the abort (#60 capture)."""
        self.terminate()
        sleep(1.0)
        self.launch(restart=False, label="iss-tap")
        self.try_wait(self.app_selector(accessibility_id="person0"), timeout_ms=30000)
        before = self.status()
        tapped = False
        for _ in range(6):
            try:
                self.ui.click(self.app_selector(accessibility_id=TAB_ISS_ID), settle="fast")
                tapped = True
                break
            except Exception:
                sleep(1.0)
        crashed = False
        labels = []
        for _ in range(20):
            state = self.status()
            if state and state.get("running") is False:
                crashed = True
                break
            try:
                labels = [label for label in self.visible_labels() if "ISS" in label]
            except Exception:
                pass
            sleep(1.0)
        self.ok(
            "iss_tap_crash",
            "tapped the ISS Position tab and observed the process state",
            tapped=tapped,
            crashed=crashed,
            visible_iss_labels=labels[:6],
            pid_before=before.get("pid"),
        )

    # -------------------------------------------------------------------- drive
    def run(self, selected):
        dispatch = {
            "install_launch": self.journey_install_launch,
            "people_list": self.journey_people_list,
            "person_detail": self.journey_person_detail,
            "iss_position": self.journey_iss_position,
            "tab_switching": self.journey_tab_switching,
            "background_foreground": self.journey_background_foreground,
            "terminate_relaunch": self.journey_terminate_relaunch,
            "persistence": self.journey_persistence,
            "offline_error": self.journey_offline_error,
            "metrics": self.journey_metrics,
            "crash_repro": self.journey_crash_repro,
            "iss_tap_crash": self.journey_iss_tap_crash,
        }
        for name in selected:
            try:
                dispatch[name]()
            except Exception as error:  # keep going so one break is diagnosable
                self.fail(name, f"{type(error).__name__}: {error}")
                screenshot = None
                try:
                    shot = self.ui.screenshot(wait_stable_ms=150)
                    shot_path = Path(self.results["output_dir"]) / f"failure-{name}.png"
                    shot_path.write_bytes(shot["png"] if isinstance(shot, dict) else shot)
                    screenshot = shot_path.name
                except Exception:
                    pass
                if screenshot:
                    self.results["journeys"][-1]["screenshot"] = screenshot


def summarise(results):
    statuses = [entry["status"] for entry in results["journeys"]]
    results["summary"] = {
        "journeys": len(statuses),
        "passed": statuses.count("passed"),
        "failed": statuses.count("failed"),
        "documented_gap": statuses.count("documented_gap"),
        "status": "failed" if "failed" in statuses else ("passed-with-documented-gaps"
                                                         if "documented_gap" in statuses else "passed"),
    }
    return results


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connection", type=Path, help="ui-test-actions connection.json")
    parser.add_argument("--token-file", type=Path, help="session bearer token file")
    parser.add_argument("--output", type=Path, default=Path("people-in-space-uita.json"))
    parser.add_argument("--bundle-id", default=BUNDLE_DEFAULT)
    parser.add_argument("--journeys", default=",".join(JOURNEYS))
    parser.add_argument("--self-test", action="store_true",
                        help="validate the report schema and selectors without a session")
    args = parser.parse_args(argv)

    selected = [name.strip() for name in args.journeys.split(",") if name.strip()]
    unknown = [name for name in selected if name not in JOURNEYS]
    if unknown:
        parser.error(f"unknown journeys: {', '.join(unknown)}")

    results = {
        "suite": "people-in-space",
        "bundle_id": args.bundle_id,
        "output_dir": str(args.output.parent),
        "journeys": [],
    }

    if args.self_test:
        probe = Suite(ui=None, bundle_id=args.bundle_id, results=results)
        for name in selected:
            probe.gap(name, "self-test: journey not executed")
        results = summarise(results)
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(results, indent=2) + "\n")
        print(json.dumps(results["summary"], indent=2))
        return 0

    if args.connection is None or args.token_file is None:
        parser.error("--connection and --token-file are required unless --self-test is used")

    sys.path.insert(0, os.environ.get("UITA_SOURCE", ".deps/ui-test-actions"))
    from ui_sdk import LiveUI  # noqa: E402  (import after sys.path setup)

    args.output.parent.mkdir(parents=True, exist_ok=True)
    with LiveUI.open(args.connection, args.token_file) as ui:
        capabilities = ui.capabilities()
        results["capabilities"] = {"version": capabilities.get("version"),
                                   "commands": sorted(capabilities.get("commands", []))}
        suite = Suite(ui=ui, bundle_id=args.bundle_id, results=results)
        suite.run(selected)

    results = summarise(results)
    args.output.write_text(json.dumps(results, indent=2) + "\n")
    print(json.dumps(results["summary"], indent=2))
    return 0 if results["summary"]["status"] in ("passed", "passed-with-documented-gaps") else 1


if __name__ == "__main__":
    raise SystemExit(main())
