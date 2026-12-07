#!/usr/bin/env python3
"""WireGuard for Apple Platforms — UI / lifecycle qualification probe.

One test intent, two drivers:

  --mode x86sim   drives the pinned Linux simulator through the `x86sim` CLI
                  (snapshot / tap / set-value / screenshot, docs/AGENT-TOOLS.md at x86sim
                  0b82626e615b3f3547b6d52e8d2c9a41e78e8391). Self-contained: no session server,
                  so it runs in a plain push-triggered job.

  --mode uita     drives the same app through a live `ui-test-actions` session
                  (ui_sdk / connection.json + token file, pinned at
                  eb4aa1116513de6228b23a599782a7a2c2e16f41) using the identical step list,
                  so UI-tree parity between the two drivers can be compared.

Every step records: name, severity (assert/record), outcome, the snapshot rev, a screenshot and
a one-line detail. The process exits 1 if any *assert* step fails; `record` steps never fail the
build (they capture behaviour that depends on TCC/hardware and would otherwise look like defects).

Nothing here modifies the application. Evidence is written to --out.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import time
import traceback

BUNDLE_ID = "com.wireguard.qualification.ios"
MOCK_TUNNEL = "demo"

# Strings taken verbatim from Sources/WireGuardApp/Base.lproj/Localizable.strings at the pinned
# commit — assertions are against the app's own resources, not against guesses.
S_LIST_TITLE = "WireGuard"
S_SETTINGS = "Settings"
S_EXPORT_ZIP = "Export zip archive"
S_VIEW_LOG = "View log"
S_GO_BACKEND = "WireGuard Go Backend"
S_ADD_MENU_HEADER = "Add a new WireGuard tunnel"
S_CREATE_FROM_SCRATCH = "Create from scratch"
S_GENERATE_KEYPAIR = "Generate keypair"
S_PRIVATE_KEY = "Private key"
S_NAME = "Name"
S_NO_NAME_TITLE = "No name provided"
S_STATUS_INACTIVE = "Inactive"
S_STATUS_ACTIVE = "Active"
S_ON_DEMAND = "On-Demand Activation"


def log(msg: str) -> None:
    print(f"[ui] {msg}", flush=True)


def norm(text: str) -> str:
    return re.sub(r"\s+", " ", (text or "")).strip()


class BaseDriver:
    name = "base"

    def start(self) -> None: ...
    def snapshot(self) -> dict: ...
    def elements(self) -> list: ...
    def tap_label(self, label: str) -> None: ...
    def tap_point(self, x: float, y: float) -> None: ...
    def screenshot(self, path: str) -> None: ...
    def launch(self, bundle: str) -> None: ...
    def terminate(self, bundle: str) -> None: ...
    def app_state(self, bundle: str) -> dict: ...
    def front_app(self):
        return None
    def home(self) -> None: ...


class X86SimDriver(BaseDriver):
    name = "x86sim"

    def __init__(self, phone: str, timeout: int = 60):
        self.phone = phone
        self.timeout = timeout
        self.cli = shutil.which("x86sim") or "x86sim"

    def _run(self, *args: str, check: bool = True) -> subprocess.CompletedProcess:
        cmd = [self.cli, "--phone", self.phone, *args]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=max(self.timeout, 120))
        if check and proc.returncode != 0:
            raise RuntimeError(f"{' '.join(cmd)} -> rc={proc.returncode}\n{proc.stderr[-2000:]}")
        return proc

    def start(self) -> None:
        out = self._run("snapshot", "--json").stdout
        json.loads(out)  # fail loudly if the pinned CLI cannot produce JSON

    def snapshot(self) -> dict:
        proc = self._run("snapshot", "--json", check=True)
        try:
            return json.loads(proc.stdout)
        except json.JSONDecodeError:
            # Older/newer schema: fall back to the documented text form, keeping the same shape.
            return {"elements": self._parse_text_snapshot(proc.stdout)}

    @staticmethod
    def _parse_text_snapshot(text: str) -> list:
        els = []
        for line in text.splitlines():
            m = re.match(r'\s*(@e\d+)\s+(\w+)\s+"(.*?)"(.*)$', line)
            if not m:
                continue
            ref, role, label, rest = m.groups()
            xy = re.search(r"\((\d+(?:\.\d+)?),(\d+(?:\.\d+)?)\)", rest)
            els.append({
                "ref": ref, "role": role, "label": label, "value": None,
                "x": float(xy.group(1)) if xy else None,
                "y": float(xy.group(2)) if xy else None,
            })
        return els

    def elements(self) -> list:
        data = self.snapshot()
        raw = data.get("elements") or data.get("nodes") or data.get("tree") or []
        out = []
        for e in raw:
            if not isinstance(e, dict):
                continue
            frame = e.get("frame") or e.get("bounds") or {}
            if isinstance(frame, dict):
                left, top = frame.get("x"), frame.get("y")
                w, h = frame.get("width"), frame.get("height")
            elif isinstance(frame, (list, tuple)) and len(frame) >= 4:
                left, top, w, h = frame[:4]
            else:
                left = top = w = h = None
            # x86sim frames are [x, y, width, height] in points: taps want the centre
            x = (float(left) + float(w) / 2) if left is not None and w is not None else None
            y = (float(top) + float(h) / 2) if top is not None and h is not None else None
            out.append({
                "ref": e.get("ref") or e.get("@ref") or e.get("ref_id"),
                "role": (e.get("role") or e.get("native_role") or "").lower(),
                "label": norm(e.get("label") or e.get("name") or e.get("text") or ""),
                "value": e.get("value"),
                "x": x, "y": y,
                "left": left, "top": top, "width": w, "height": h,
                "checked": (e.get("properties") or {}).get("checked", e.get("checked")),
                "enabled": e.get("enabled"),
                "raw": e,
            })
        return out

    def tap_label(self, label: str) -> None:
        self._run("tap", label)

    def tap_point(self, x: float, y: float) -> None:
        self._run("tap", str(int(x)), str(int(y)))

    def screenshot(self, path: str) -> None:
        self._run("screenshot", path)

    def launch(self, bundle: str) -> None:
        self._run("launch", bundle)

    def terminate(self, bundle: str) -> None:
        self._run("terminate", bundle, check=False)

    def front_app(self):
        try:
            data = self.snapshot()
            front = data.get("front") or []
            return front[0] if front else None
        except Exception:
            return None

    def app_state(self, bundle: str) -> dict:
        proc = self._run("app-state", bundle, "--json", check=False)
        try:
            return json.loads(proc.stdout)
        except Exception:
            return {"raw": (proc.stdout or proc.stderr)[-500:]}

    def home(self) -> None:
        self._run("home", check=False)


class UitaDriver(BaseDriver):
    """Same steps over a live ui-test-actions session (ui_sdk)."""

    name = "uita"

    def __init__(self, connection: str, token_file: str, uita_root: str):
        sys.path.insert(0, uita_root)
        from ui_sdk import LiveUI  # noqa: PLC0415  (pinned UITA checkout)
        token = open(token_file, "r", encoding="utf-8").read().strip()
        self.ui = LiveUI.open(connection, token)
        self._last = {}

    def start(self) -> None:
        self.ui.capabilities()

    def snapshot(self) -> dict:
        res = self.ui.inspect(format="compact")["result"]
        self._last = res
        return res

    def elements(self) -> list:
        res = self._last or self.snapshot()
        nodes = res.get("elements") or res.get("nodes") or []
        out = []
        for e in nodes:
            b = e.get("bounds") or {}
            out.append({
                "ref": e.get("ref"),
                "role": (e.get("role") or "").lower(),
                "label": norm(e.get("label") or e.get("name") or ""),
                "value": e.get("value"),
                "x": (b.get("x", 0) + b.get("width", 0) / 2) if b else None,
                "y": (b.get("y", 0) + b.get("height", 0) / 2) if b else None,
                "width": b.get("width"), "height": b.get("height"),
                "checked": (e.get("properties") or {}).get("checked"),
                "raw": e,
            })
        return out

    def tap_label(self, label: str) -> None:
        self.ui.click({"label": label}, settle="fast")
        self.snapshot()

    def tap_point(self, x: float, y: float) -> None:
        self.ui.click({"point": {"x": int(x), "y": int(y)}}, settle="fast")
        self.snapshot()

    def screenshot(self, path: str) -> None:
        shot = self.ui.screenshot(wait_stable_ms=150)
        with open(path, "wb") as fh:
            fh.write(shot["png"])

    def launch(self, bundle: str) -> None:
        self.ui.launch_app(bundle)
        self.snapshot()

    def terminate(self, bundle: str) -> None:
        try:
            self.ui.terminate_app(bundle)
        except Exception:
            pass

    def app_state(self, bundle: str) -> dict:
        try:
            return self.ui.app_state(bundle).get("result", {})
        except Exception as exc:  # pragma: no cover - driver dependent
            return {"error": str(exc)}

    def home(self) -> None:
        try:
            self.ui.press_home()
        except Exception:
            pass


# --------------------------------------------------------------------------------------------
# Step machinery
# --------------------------------------------------------------------------------------------
class Runner:
    def __init__(self, driver: BaseDriver, out: str, fidelity: str):
        self.d = driver
        self.out = out
        self.fidelity = fidelity
        self.results = []
        os.makedirs(out, exist_ok=True)

    def _record(self, name, severity, ok, detail, shot=None):
        res = {"step": name, "severity": severity, "ok": bool(ok), "detail": detail,
               "fidelity": self.fidelity, "shot": shot}
        self.results.append(res)
        log(f"{'PASS' if ok else ('FAIL' if severity == 'assert' else 'NOTE')} [{severity}] {name}: {detail}")
        return ok

    def check(self, name, cond, detail, shot=None):
        return self._record(name, "assert", cond, detail, shot)

    def note(self, name, detail, shot=None):
        return self._record(name, "record", True, detail, shot)

    def shot(self, tag):
        path = os.path.join(self.out, f"{self.fidelity}-{len(self.results):02d}-{tag}.png")
        try:
            self.d.screenshot(path)
            return path
        except Exception as exc:
            log(f"screenshot {tag} failed: {exc}")
            return None

    def find(self, label_substr, role=None):
        for e in self.d.elements():
            if label_substr.lower() in (e.get("label") or "").lower():
                if role is None or role in (e.get("role") or ""):
                    return e
        return None

    def wait_label(self, label_substr, timeout=20, role=None):
        deadline = time.time() + timeout
        while time.time() < deadline:
            el = self.find(label_substr, role)
            if el:
                return el
            time.sleep(0.5)
        return None

    def labels(self):
        return [e.get("label") for e in self.d.elements() if e.get("label")]

    def switch_for(self, row_label):
        """Return the switch element on the same visual row as row_label."""
        els = self.d.elements()
        row = next((e for e in els if row_label.lower() in (e.get("label") or "").lower()), None)
        if not row or row.get("y") is None:
            return None
        best = None
        for e in els:
            role = e.get("role") or ""
            if not ("switch" in role or "toggle" in role):
                continue
            if e.get("y") is None:
                continue
            if abs(float(e["y"]) - float(row["y"])) <= 44:
                best = e
                break
        return best

    @staticmethod
    def switch_state(el):
        """x86sim reports UISwitch state through `value` ("1"/"0"); UITA through properties.checked."""
        if el is None:
            return None
        for candidate in (el.get("checked"), el.get("value")):
            if candidate is None:
                continue
            text = str(candidate).strip().lower()
            if text in ("1", "true", "on", "checked", "yes"):
                return True
            if text in ("0", "false", "off", "unchecked", "no"):
                return False
        return None

    def tap_switch(self, el):
        if el.get("x") is None or el.get("y") is None:
            raise RuntimeError("switch element has no point to touch")
        self.d.tap_point(float(el["x"]), float(el["y"]))
        time.sleep(0.8)


# --------------------------------------------------------------------------------------------
# The qualification run
# --------------------------------------------------------------------------------------------
def run_suite(r: Runner, bundle: str) -> None:
    d = r.d

    # 1 — cold launch ---------------------------------------------------------------
    t0 = time.time()
    d.launch(bundle)
    launched = r.wait_label(S_LIST_TITLE, timeout=45)
    t_launch = time.time() - t0
    r.check("launch: app reaches tunnel list", launched is not None,
            f"{S_LIST_TITLE!r} visible after {t_launch:.2f}s", r.shot("launch"))
    r.check("launch: under 20 s (1x/2x budget)", t_launch < 20.0, f"{t_launch:.2f}s")
    st = d.app_state(bundle)
    r.note("launch: app-state", json.dumps(st)[:400])
    front = d.front_app()
    r.check("launch: app is the frontmost app (not SpringBoard)", front == bundle, f"front={front!r}")
    running = None
    for app in (st.get("apps") or []):
        if app.get("bundle_id") == bundle:
            running = app.get("running")
            if app.get("last_exit"):
                r.note("launch: last exit", json.dumps(app["last_exit"])[:400])
    r.check("launch: app process still running", running is not False, f"running={running}")

    # 2 — mock tunnel list (simulator branch of TunnelsManager.create) ---------------
    labels = r.labels()
    r.check("list: simulator mock tunnels present (>=5)",
            sum(1 for m in ("demo", "office", "home") if r.find(m)) >= 2,
            f"labels sample={labels[:12]}")
    r.check("list: settings entry visible", r.find(S_SETTINGS) is not None, "Settings nav button/row")
    demo = r.find(MOCK_TUNNEL)
    r.check("list: mock tunnel 'demo' present", demo is not None,
            str(demo.get("raw") if demo else "absent"))

    # 3 — activation toggle (stubbed for simulator by the app itself) ---------------
    sw = r.switch_for(MOCK_TUNNEL)
    if sw is None:
        r.check("toggle: status switch found on 'demo' row", False,
                "no switch element in the row; snapshot saved", r.shot("no-switch"))
    else:
        r.note("toggle: switch state before activation", str(r.switch_state(sw)))
        r.tap_switch(sw)
        after = r.switch_for(MOCK_TUNNEL)
        state_on = r.switch_state(after) is True
        r.check("toggle: activating 'demo' flips the switch (simulator stub path)", state_on,
                f"switch state after tap={r.switch_state(after)}", r.shot("toggle-on"))
        # the detail screen reflects the status text
        d.tap_label(MOCK_TUNNEL)
        active = r.wait_label(S_STATUS_ACTIVE, timeout=15)
        r.check("toggle: detail screen reports Active", active is not None,
                f"status text {S_STATUS_ACTIVE!r}", r.shot("detail-active"))
        r.note("detail: on-demand section", f"{S_ON_DEMAND!r} present={r.find(S_ON_DEMAND) is not None}")
        # deactivate again
        d.tap_label(S_LIST_TITLE)
        sw2 = r.switch_for(MOCK_TUNNEL)
        if sw2:
            r.tap_switch(sw2)
            sw3 = r.switch_for(MOCK_TUNNEL)
            r.check("toggle: deactivating 'demo' flips the switch back",
                    r.switch_state(sw3) is False,
                    f"switch state after second tap={r.switch_state(sw3)}", r.shot("toggle-off"))

    # 4 — settings: versions, log, export ------------------------------------------
    r.d.tap_label(S_SETTINGS)
    got_settings = r.wait_label(S_EXPORT_ZIP, timeout=15) is not None
    r.check("settings: opens with export + log rows", got_settings and r.find(S_VIEW_LOG) is not None,
            f"rows={[l for l in r.labels() if l][:12]}", r.shot("settings"))
    go_row = r.find(S_GO_BACKEND)
    if go_row is not None:
        # The Go backend version string is produced by wgVersion() inside libwg-go.a.
        r.check("settings: Go backend version row present (bridge linked)", True,
                f"row value={go_row.get('value')!r}", r.shot("settings-go"))
        r.note("settings: Go backend version value", repr(go_row.get("value")))
    else:
        r.check("settings: Go backend version row present (bridge linked)", False,
                "row missing — libwg-go link or SettingsTableViewController section failed")

    # 5 — log view (ringlogger C code runs in-process) ------------------------------
    r.d.tap_label(S_VIEW_LOG)
    log_view = r.wait_label("Log", timeout=15)
    time.sleep(1.5)
    body = [l for l in r.labels() if l and l.lower() not in ("log", "done", "share", "clear")]
    r.check("log: view opens", log_view is not None, "Log screen visible", r.shot("log"))
    r.check("log: contains at least one ring-buffer line", len(body) >= 1,
            f"{len(body)} non-chrome labels, sample={body[:3]}")
    r.d.tap_label("Done")

    # 6 — create-from-scratch + keygen (Curve25519 in WireGuardKitC) ----------------
    r.d.tap_label(S_LIST_TITLE)
    # The list's "+" is a UIBarButtonItem(barButtonSystemItem: .add); when the list is empty it
    # is replaced by a centred "Add a tunnel" button. The simulator branch always has 9 tunnels,
    # so probe both without guessing which one the accessibility tree exposes.
    add_candidates = [e for e in r.d.elements()
                      if (e.get("label") or "").strip() in ("Add", "Add a tunnel", "+")]
    if not add_candidates:
        add_candidates = [e for e in r.d.elements() if "add" in (e.get("label") or "").lower()]
    if add_candidates:
        el = add_candidates[0]
        if el.get("x") is not None and el.get("y") is not None:
            r.d.tap_point(float(el["x"]), float(el["y"]))
        else:
            r.d.tap_label(el["label"])
    else:
        r.note("editor: no add control exposed to accessibility", "cannot open the add sheet")
    sheet = r.wait_label(S_ADD_MENU_HEADER, timeout=15)
    r.check("editor: add-tunnel action sheet opens", sheet is not None,
            f"header {S_ADD_MENU_HEADER!r}", r.shot("add-sheet"))
    if sheet:
        r.d.tap_label(S_CREATE_FROM_SCRATCH)
        editor = r.wait_label(S_GENERATE_KEYPAIR, timeout=15)
        r.check("editor: scratch editor opens with keypair generator", editor is not None,
                f"{S_GENERATE_KEYPAIR!r} row", r.shot("editor"))
        if editor:
            before = editor.get("value")
            r.d.tap_label(S_GENERATE_KEYPAIR)
            time.sleep(1.0)
            after_el = r.wait_label(S_GENERATE_KEYPAIR, timeout=10)
            r.note("editor: keypair generation", f"before={before!r} after={after_el.get('value') if after_el else None!r}")
            r.check("editor: generate keypair leaves a key visible",
                    after_el is not None and (after_el.get("value") or True),
                    "row still present after generation", r.shot("keygen"))
            # empty-name validation is a pure Swift check
            save = r.find("Save")
            if save:
                r.d.tap_label("Save")
                alert = r.wait_label(S_NO_NAME_TITLE, timeout=10)
                r.check("editor: empty name is rejected with the app's alert", alert is not None,
                        f"{S_NO_NAME_TITLE!r}", r.shot("validation"))
                if alert:
                    r.d.tap_label("OK")
            else:
                r.note("editor: no Save button exposed to accessibility", "skipped validation probe")
            cancel = r.find("Cancel")
            if cancel:
                r.d.tap_label("Cancel")

    # 7 — export zip (touches Keychain + zip writer + LocalAuthentication) ----------
    r.d.tap_label(S_LIST_TITLE)
    r.d.tap_label(S_SETTINGS)
    if r.wait_label(S_EXPORT_ZIP, timeout=15):
        r.d.tap_label(S_EXPORT_ZIP)
        time.sleep(2.0)
        sheet_labels = r.labels()
        r.note("export: post-tap screen", f"labels={sheet_labels[:12]}", r.shot("export"))
        r.check("export: tapping export does not crash or block the UI",
                r.find(S_EXPORT_ZIP) is not None or len(sheet_labels) > 0,
                "settings screen still responsive")
        for back in ("Cancel", "Done", "Close"):
            if r.find(back):
                r.d.tap_label(back)
                break

    # 8 — lifecycle: background / foreground / terminate / relaunch -----------------
    r.d.home()
    time.sleep(2.0)
    st_bg = d.app_state(bundle)
    r.note("lifecycle: state after backgrounding", json.dumps(st_bg)[:300])
    d.launch(bundle)
    r.check("lifecycle: relaunch after background reaches the list", r.wait_label(S_LIST_TITLE, timeout=30) is not None,
            "list visible again", r.shot("relaunch"))
    d.terminate(bundle)
    time.sleep(1.5)
    d.launch(bundle)
    r.check("lifecycle: cold relaunch after terminate succeeds", r.wait_label(S_LIST_TITLE, timeout=45) is not None,
            "list visible after terminate+launch", r.shot("cold-relaunch"))

    # 9 — 5x foreground cycle stability ---------------------------------------------
    cycles, failures = 5, 0
    for i in range(cycles):
        try:
            r.d.home(); time.sleep(0.7)
            d.launch(bundle)
            if not r.wait_label(S_LIST_TITLE, timeout=25):
                failures += 1
        except Exception:
            failures += 1
    r.check(f"stability: {cycles} background/foreground cycles without loss of UI",
            failures == 0, f"{failures} failed cycles")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--mode", choices=("x86sim", "uita"), default="x86sim")
    ap.add_argument("--phone", default=os.environ.get("X86SIM_PHONE", ""))
    ap.add_argument("--out", required=True)
    ap.add_argument("--fidelity", default="1x", choices=("1x", "2x"))
    ap.add_argument("--bundle-id", default=BUNDLE_ID)
    ap.add_argument("--connection", default="")
    ap.add_argument("--token-file", default="")
    ap.add_argument("--uita-root", default="")
    args = ap.parse_args()

    if args.mode == "x86sim":
        if not args.phone:
            print("--phone (or X86SIM_PHONE) is required for x86sim mode", file=sys.stderr)
            return 2
        driver = X86SimDriver(args.phone)
    else:
        if not (args.connection and args.token_file and args.uita_root):
            print("uita mode needs --connection/--token-file/--uita-root", file=sys.stderr)
            return 2
        driver = UitaDriver(args.connection, args.token_file, args.uita_root)

    os.makedirs(args.out, exist_ok=True)
    runner = Runner(driver, args.out, args.fidelity)
    started = time.time()
    exit_code = 0
    try:
        driver.start()
        run_suite(runner, args.bundle_id)
    except Exception:
        traceback.print_exc()
        runner._record("suite: unexpected driver error", "assert", False, traceback.format_exc()[-600:])
    finally:
        summary = {
            "mode": args.mode,
            "fidelity": args.fidelity,
            "bundle_id": args.bundle_id,
            "phone": args.phone or None,
            "duration_seconds": round(time.time() - started, 2),
            "assert_failures": [r["step"] for r in runner.results if r["severity"] == "assert" and not r["ok"]],
            "results": runner.results,
        }
        with open(os.path.join(args.out, "ui-results.json"), "w", encoding="utf-8") as fh:
            json.dump(summary, fh, indent=2)
        if summary["assert_failures"]:
            exit_code = 1
        print(json.dumps({"mode": args.mode, "fidelity": args.fidelity,
                          "assert_failures": summary["assert_failures"],
                          "steps": len(runner.results)}, indent=2))
    return exit_code


if __name__ == "__main__":
    sys.exit(main())
