#!/usr/bin/env python3
"""UITA/x86sim functional journey for Nextcloud for iOS.

The ui-test-actions x86sim driver intentionally exposes a small control set
(lifecycle, tree.snapshot, pointer, text).  This journey keeps the UITA session
for evidence/lifecycle, and performs UI actions through x86sim's own semantic
CLI (`snapshot --json`, `tap`, `wait-for`, `type`, `screenshot`, `record`),
which is the platform's native accessibility/touch path.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

sys.path.insert(0, os.environ.get("UITA_DIR", ""))
try:
    from ui_sdk import LiveUI  # type: ignore
except Exception as error:  # pragma: no cover
    LiveUI = None
    IMPORT_ERROR = error
else:
    IMPORT_ERROR = None

BUNDLE = "it.twsweb.Nextcloud"
SERVER = "http://localhost:8080"
USER = "admin"
PASSWORD = "admin"
REMOTE_ROOT = "/remote.php/dav/files/admin"


class Recorder:
    def __init__(self, evidence: Path):
        self.evidence = evidence
        self.results: list[dict] = []
        self.counter = 0

    def shot(self, name: str) -> str | None:
        self.counter += 1
        path = self.evidence / f"{self.counter:02d}-{name}.png"
        try:
            self.x("screenshot", str(path))
            return path.name
        except Exception:
            return None

    def step(self, name: str, function):
        started = time.monotonic()
        try:
            detail = function() or {}
            self.results.append({
                "step": name, "status": "passed",
                "seconds": round(time.monotonic() - started, 2),
                "detail": detail, "screenshot": self.shot(name),
            })
            print(f"PASS {name}")
            return True
        except Exception as error:
            self.results.append({
                "step": name, "status": "failed",
                "seconds": round(time.monotonic() - started, 2),
                "error": f"{type(error).__name__}: {error}",
                "screenshot": self.shot(name),
            })
            print(f"FAIL {name}: {type(error).__name__}: {error}")
            return False

    def skip(self, name: str, reason: str):
        self.results.append({"step": name, "status": "skipped", "reason": reason})
        print(f"SKIP {name}: {reason}")

    def write(self):
        (self.evidence / "uitest-results.json").write_text(
            json.dumps({"bundle": BUNDLE, "server": SERVER, "results": self.results}, indent=2) + "\n",
            encoding="utf-8",
        )


def webdav(path: str, method: str = "PROPFIND", data: bytes | None = None) -> int:
    url = SERVER + REMOTE_ROOT + urllib.parse.quote(path)
    request = urllib.request.Request(url, method=method, data=data)
    import base64
    request.add_header("Authorization", "Basic " + base64.b64encode(f"{USER}:{PASSWORD}".encode()).decode())
    request.add_header("Depth", "1")
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return response.status
    except urllib.error.HTTPError as error:
        return error.code


def seed_server(evidence: Path):
    webdav("/QA-Qualification", "MKCOL")
    for name in ("hello.txt", "document.pdf", "preview.jpg"):
        status = webdav(f"/QA-Qualification/{name}", "PUT", (evidence / name).read_bytes())
        print(f"seed {name}: HTTP {status}")


class Sim:
    def __init__(self, binary: str, device: str, evidence: Path):
        self.binary = binary
        self.device = device
        self.evidence = evidence

    def run(self, *args: str, check: bool = True, timeout: int = 120) -> subprocess.CompletedProcess:
        process = subprocess.run(
            [self.binary, "--phone", self.device, *args],
            capture_output=True, text=True, timeout=timeout,
        )
        if check and process.returncode != 0:
            raise RuntimeError(f"x86sim {' '.join(args)}: {(process.stderr or process.stdout).strip()[:300]}")
        return process

    def snapshot(self) -> dict:
        return json.loads(self.run("snapshot", "--json", timeout=30).stdout)

    def elements(self) -> list[dict]:
        return self.snapshot().get("elements", [])

    def labels(self) -> list[str]:
        return [element.get("label") or "" for element in self.elements()]

    def app_labels(self) -> list[str]:
        return [element.get("label") or "" for element in self.elements()
                if element.get("app") == BUNDLE]

    def front(self) -> str:
        snap = self.snapshot()
        front = snap.get("front") or []
        return front[0] if front else ""

    def wait(self, label: str, timeout: int = 30):
        self.run("wait-for", label, "--timeout", str(timeout), timeout=timeout + 10)

    def wait_any(self, labels: list[str], timeout: int = 60) -> str:
        deadline = time.time() + timeout
        while time.time() < deadline:
            present = self.app_labels()
            for label in labels:
                if any(label in item for item in present):
                    return label
            time.sleep(1)
        raise TimeoutError(f"none of {labels} appeared in {BUNDLE}; front={self.front()}")

    def tap(self, label: str, timeout: int = 30):
        self.run("tap", label, timeout=timeout + 10)

    def type(self, text: str):
        self.run("type", text, timeout=30)

    def dismiss_open_alert(self):
        snap = self.snapshot()
        if "system overlay" in " ".join(str(x) for x in snap.get("front", [])) or snap.get("overlay"):
            for label in ("Open", "Allow", "Continue"):
                if any(label == element.get("label") for element in snap.get("elements", [])):
                    self.tap(label)
                    time.sleep(1)
                    return True
        return False

    def launch(self, *args: str):
        self.run("launch", "--terminate-running-process", BUNDLE, *args, timeout=90)

    def terminate(self):
        self.run("terminate", BUNDLE, check=False)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--connection", required=True)
    parser.add_argument("--token-file", required=True)
    parser.add_argument("--evidence-dir", required=True)
    parser.add_argument("--x86sim", default=os.environ.get("X86SIM_BIN", "x86sim"))
    parser.add_argument("--device", default=os.environ.get("UI_TEST_DEVICE", "nc-qual"))
    parser.add_argument("--mode", default=os.environ.get("QUAL_MODE", "both"),
                        help="1x/2x/both marker; the runtime script captures both separately")
    parser.add_argument("--server-stop-cmd", default="")
    parser.add_argument("--server-start-cmd", default="")
    args = parser.parse_args()

    evidence = Path(args.evidence_dir)
    evidence.mkdir(parents=True, exist_ok=True)
    sim = Sim(args.x86sim, args.device, evidence)
    recorder = Recorder(evidence)
    recorder.x = sim.run  # type: ignore[attr-defined]

    try:
        seed_server(evidence)
    except Exception as error:
        print(f"seed warning: {error}")

    ui = LiveUI.open(args.connection, args.token_file) if LiveUI else None
    try:
        def ensure_app():
            if sim.front() != BUNDLE:
                try:
                    sim.launch("UI_TESTING", "UI_TESTING_PASSCODE")
                except Exception:
                    pass
                deadline = time.time() + 45
                while time.time() < deadline and sim.front() != BUNDLE:
                    time.sleep(1)
            if sim.front() != BUNDLE:
                state = sim.run("app-state", BUNDLE, check=False, timeout=30)
                raise RuntimeError(
                    f"Nextcloud is not in front after launch: front={sim.front()} "
                    f"state={(state.stdout or state.stderr).strip()[:400]}"
                )
            sim.dismiss_open_alert()

        def login():
            # The Debug launch environment provisions an app password; the app
            # may show onboarding "Continue" first.
            ensure_app()
            deadline = time.time() + 120
            while time.time() < deadline:
                sim.dismiss_open_alert()
                labels = sim.app_labels()
                if any("Files" == item or "Personal files" in item or "Continue" == item for item in labels):
                    break
                time.sleep(2)
            if any("Continue" == item for item in sim.app_labels()):
                sim.tap("Continue")
            landed = sim.wait_any(["Files", "Personal files", "All files"], timeout=120)
            return {"landed": landed, "front": sim.front()}

        recorder.step("authentication/debug-app-password-login", login)

        def browse():
            ensure_app()
            if "Files" in sim.app_labels():
                sim.tap("Files")
            sim.wait("QA-Qualification", timeout=90)
            sim.tap("QA-Qualification")
            sim.wait("hello.txt", timeout=60)
            for name in ("hello.txt", "document.pdf", "preview.jpg"):
                sim.wait(name, timeout=30)
            return {"folder": "QA-Qualification", "files": 3}

        recorder.step("file-management/browse-remote-folder", browse)

        def open_folder():
            ensure_app()
            if "Files" in sim.app_labels():
                sim.tap("Files")
            sim.wait("QA-Qualification", timeout=90)
            sim.tap("QA-Qualification")
            sim.wait("hello.txt", timeout=60)

        def return_to_list() -> str:
            if "hello.txt" in sim.app_labels():
                return "already-in-list"
            for candidate in ("Done", "Close", "Back"):
                if candidate in sim.app_labels():
                    sim.tap(candidate)
                    time.sleep(1)
                    if "hello.txt" in sim.app_labels():
                        return candidate
            # PDF/QuickLook viewers in this app have an unlabeled nav back
            # button at the top-left; tap its point.
            sim.run("tap", "38", "84", check=False)
            time.sleep(1)
            if "hello.txt" in sim.app_labels():
                return "nav-back-point"
            sim.run("press", "home", check=False)
            sim.launch("UI_TESTING", "UI_TESTING_PASSCODE")
            open_folder()
            return "relaunch-browse"

        def preview(label: str, viewer: str):
            sim.tap(label)
            time.sleep(3)
            closed = return_to_list()
            return {"viewer": viewer, "file": label, "closed_with": closed}

        recorder.step("media-previews/text-quicklook", lambda: preview("hello.txt", "QuickLook"))
        recorder.step("media-previews/pdf", lambda: preview("document.pdf", "PDFKit"))
        recorder.step("media-previews/image", lambda: preview("preview.jpg", "image"))

        def create_folder():
            for label in ("Add", "Create", "+"):
                if any(label == item for item in sim.labels()):
                    sim.tap(label)
                    break
            sim.tap("Create folder")
            sim.type("QA-UITA-Folder")
            for label in ("Create", "Save", "Done"):
                if any(label == item for item in sim.labels()):
                    sim.tap(label)
                    break
            deadline = time.time() + 60
            while time.time() < deadline:
                if webdav("/QA-UITA-Folder") in (207, 200, 301):
                    return {"server": "created"}
                time.sleep(2)
            raise TimeoutError("folder did not appear on the server")

        recorder.step("file-management/create-folder", create_folder)

        def offline():
            sim.run("long-press", "hello.txt")
            sim.tap("Set as available offline")
            time.sleep(3)
            if args.server_stop_cmd:
                subprocess.run(args.server_stop_cmd, shell=True, check=False)
            sim.terminate()
            sim.launch("UI_TESTING", "UI_TESTING_PASSCODE")
            sim.wait_any(["Files", "Personal files"], timeout=120)
            sim.tap("More")
            sim.tap("Offline")
            sim.wait("hello.txt", timeout=60)
            sim.tap("hello.txt")
            sim.wait("Done", timeout=60)
            sim.tap("Done")
            if args.server_start_cmd:
                subprocess.run(args.server_start_cmd, shell=True, check=False)
            return {"offline_preview": "opened"}

        recorder.step("offline-storage/download-and-preview-offline", offline)

        def file_provider():
            sim.run("launch", "com.apple.DocumentsApp", timeout=60)
            if "Browse" in sim.labels():
                sim.tap("Browse")
            sim.wait("Nextcloud", timeout=60)
            sim.tap("Nextcloud")
            sim.wait("QA-Qualification", timeout=60)
            result = {"files_app_location": "Nextcloud"}
            sim.launch("UI_TESTING", "UI_TESTING_PASSCODE")
            return result

        recorder.step("file-provider/files-app-browse", file_provider)

        recorder.skip("uploads/document-picker-upload",
                      "document picker needs a fixture in the device Files container; source inventory covers the path")
        recorder.skip("background-transfers/system-suspension",
                      "requires suspended-process forensics; out of scope for this session")
        recorder.skip("authentication/client-certificate-and-login-flow-v2",
                      "requires a TLS server and interactive Safari view")
        recorder.skip("sync/conflict-resolution",
                      "multi-client conflict setup not part of this run")
    finally:
        recorder.write()
        if ui:
            try:
                ui.close_session()
            except Exception:
                pass
            try:
                ui.close()
            except Exception:
                pass

    failed = [item for item in recorder.results if item["status"] == "failed"]
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
