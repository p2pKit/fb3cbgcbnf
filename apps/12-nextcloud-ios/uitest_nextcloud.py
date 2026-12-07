#!/usr/bin/env python3
"""UITA-driven feature qualification for Nextcloud for iOS on x86sim.

The script connects to a live ui-test-actions session (started by
run-runtime.sh), drives the real app against an isolated Nextcloud server, and
writes JSON + screenshots + snapshots into the evidence directory.

It is deliberately explicit about what it could not exercise: every step is
recorded as passed / failed / skipped with the observed screen and error.
Nothing here patches or stubs the application.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

sys.path.insert(0, os.environ.get("UITA_DIR", ""))
try:
    from ui_sdk import LiveUI  # type: ignore
except Exception as error:  # pragma: no cover - only when UITA_DIR is absent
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
    def __init__(self, evidence: Path, ui):
        self.evidence = evidence
        self.ui = ui
        self.results: list[dict] = []
        self.counter = 0

    def shot(self, name: str) -> str | None:
        self.counter += 1
        path = self.evidence / f"{self.counter:02d}-{name}.png"
        try:
            image = self.ui.screenshot(wait_stable_ms=300, bind_snapshot=True)
            path.write_bytes(image["png"] if isinstance(image, dict) else image)
            return path.name
        except Exception:
            return None

    def snapshot(self, name: str) -> str | None:
        path = self.evidence / f"{self.counter:02d}-{name}.json"
        try:
            data = self.ui.inspect(format="compact", interactive_only=False, limit=400)
            path.write_text(json.dumps(data, indent=2), encoding="utf-8")
            return path.name
        except Exception:
            return None

    def step(self, name: str, function):
        started = time.monotonic()
        try:
            detail = function() or {}
            self.results.append(
                {
                    "step": name,
                    "status": "passed",
                    "seconds": round(time.monotonic() - started, 2),
                    "detail": detail,
                    "screenshot": self.shot(name),
                    "snapshot": self.snapshot(name),
                }
            )
            print(f"PASS {name}")
            return True
        except Exception as error:
            self.results.append(
                {
                    "step": name,
                    "status": "failed",
                    "seconds": round(time.monotonic() - started, 2),
                    "error": f"{type(error).__name__}: {error}",
                    "screenshot": self.shot(name),
                    "snapshot": self.snapshot(name),
                }
            )
            print(f"FAIL {name}: {type(error).__name__}: {error}")
            return False

    def skip(self, name: str, reason: str):
        self.results.append(
            {"step": name, "status": "skipped", "reason": reason, "screenshot": None}
        )
        print(f"SKIP {name}: {reason}")

    def write(self):
        (self.evidence / "uitest-results.json").write_text(
            json.dumps(
                {"bundle": BUNDLE, "server": SERVER, "results": self.results},
                indent=2,
            )
            + "\n",
            encoding="utf-8",
        )


def webdav(path: str, method: str = "PROPFIND", data: bytes | None = None) -> int:
    url = SERVER + REMOTE_ROOT + urllib.parse.quote(path)
    request = urllib.request.Request(url, method=method, data=data)
    import base64

    request.add_header(
        "Authorization", "Basic " + base64.b64encode(f"{USER}:{PASSWORD}".encode()).decode()
    )
    request.add_header("Depth", "1")
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return response.status
    except urllib.error.HTTPError as error:
        return error.code


def seed_server(evidence: Path):
    webdav("/QA-Qualification", "MKCOL")
    samples = {
        "hello.txt": b"Nextcloud iOS qualification\n",
        "document.pdf": (evidence / "document.pdf").read_bytes(),
        "preview.jpg": (evidence / "preview.jpg").read_bytes(),
        "clip.mp4": (evidence / "clip.mp4").read_bytes(),
    }
    for name, payload in samples.items():
        status = webdav(f"/QA-Qualification/{name}", "PUT", payload)
        print(f"seed {name}: HTTP {status}")


def wait_id(ui, identifier: str, timeout: int = 30):
    ui.wait({"accessibility_id": identifier}, timeout_ms=timeout * 1000)
    return ui.find({"accessibility_id": identifier})


def wait_label(ui, label: str, timeout: int = 30):
    ui.wait({"label": label}, timeout_ms=timeout * 1000)
    return ui.find({"label": label})


def click_label(ui, label: str, timeout: int = 30):
    ui.wait({"label": label}, timeout_ms=timeout * 1000)
    return ui.click({"label": label})


def launch_via_cli(x86sim: str, device: str, extra_args: list[str] | None = None):
    command = [x86sim, "--phone", device, "launch", BUNDLE]
    if extra_args:
        command.extend(extra_args)
    subprocess.run(command, check=True, capture_output=True, text=True)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--connection", required=True)
    parser.add_argument("--token-file", required=True)
    parser.add_argument("--evidence-dir", required=True)
    parser.add_argument("--x86sim", default=os.environ.get("X86SIM_BIN", "x86sim"))
    parser.add_argument("--device", default=os.environ.get("UI_TEST_DEVICE", "nc-qual"))
    parser.add_argument("--mode", default=os.environ.get("QUAL_MODE", "1x"))
    parser.add_argument("--server-stop-cmd", default="")
    parser.add_argument("--server-start-cmd", default="")
    args = parser.parse_args()

    evidence = Path(args.evidence_dir)
    evidence.mkdir(parents=True, exist_ok=True)

    if LiveUI is None:
        print(f"ui_sdk unavailable: {IMPORT_ERROR}")
        (evidence / "uitest-results.json").write_text(
            json.dumps({"error": f"ui_sdk unavailable: {IMPORT_ERROR}"}) + "\n"
        )
        return 2

    seeded = False
    try:
        seed_server(evidence)
        seeded = True
    except Exception as error:
        print(f"server seed failed: {error}")

    ui = LiveUI.open(args.connection, args.token_file)
    recorder = Recorder(evidence, ui)
    try:
        def login():
            # DEBUG mock-config path: the app creates an app password with the
            # credentials passed by the launch environment, no browser needed.
            for label in ("Continue", "Skip"):
                try:
                    if ui.find({"label": label}):
                        ui.click({"label": label}, settle="fast")
                except Exception:
                    pass
            try:
                ui.wait({"accessibility_id": "openSidebar"}, timeout_ms=120_000)
                return {"landed": "main"}
            except Exception:
                ui.wait({"accessibility_id": "accountSwitcher"}, timeout_ms=60_000)
                return {"landed": "accountSwitcher"}

        recorder.step("authentication/debug-app-password-login", login)

        def browse_files():
            subprocess.run(
                [args.x86sim, "--phone", args.device, "openurl", "nextcloud://openFiles"],
                check=True, capture_output=True, text=True,
            )
            wait_label(ui, "QA-Qualification", timeout=60)
            click_label(ui, "QA-Qualification")
            wait_label(ui, "hello.txt", timeout=60)
            for name in ("hello.txt", "document.pdf", "preview.jpg", "clip.mp4"):
                wait_label(ui, name, timeout=30)
            return {"folder": "QA-Qualification", "files": 4}

        recorder.step("file-management/browse-remote-folder", browse_files)

        def preview_text():
            click_label(ui, "hello.txt")
            wait_label(ui, "Done", timeout=60)
            detail = {"viewer": "QuickLook"}
            click_label(ui, "Done")
            return detail

        recorder.step("media-previews/text-quicklook", preview_text)

        def preview_pdf():
            click_label(ui, "document.pdf")
            wait_label(ui, "Done", timeout=60)
            detail = {"viewer": "PDFKit"}
            click_label(ui, "Done")
            return detail

        recorder.step("media-previews/pdf", preview_pdf)

        def preview_image():
            click_label(ui, "preview.jpg")
            wait_label(ui, "Done", timeout=60)
            detail = {"viewer": "image"}
            click_label(ui, "Done")
            return detail

        recorder.step("media-previews/image", preview_image)

        def preview_video():
            click_label(ui, "clip.mp4")
            wait_label(ui, "Done", timeout=90)
            detail = {"viewer": "AVPlayer/VLCKit"}
            click_label(ui, "Done")
            return detail

        recorder.step("media-previews/video", preview_video)

        def create_folder():
            # The toolbar "+" opens the create menu.
            for label in ("Add", "Create", "+"):
                try:
                    if ui.find({"label": label}):
                        ui.click({"label": label}, settle="fast")
                        break
                except Exception:
                    continue
            click_label(ui, "Create folder", timeout=30)
            field = ui.find({"role": "textfield"}) or ui.find({"role": "textField"})
            if not field:
                raise RuntimeError("no folder-name text field")
            ui.action("text.insert", {"text": "QA-UITA-Folder", "replace": True})
            for label in ("Create", "Save", "Done"):
                try:
                    if ui.find({"label": label}):
                        ui.click({"label": label})
                        break
                except Exception:
                    continue
            deadline = time.time() + 60
            while time.time() < deadline:
                if webdav("/QA-UITA-Folder", "PROPFIND") in (207, 200, 301):
                    return {"server": "created"}
                time.sleep(2)
            raise TimeoutError("folder did not appear on the server")

        recorder.step("file-management/create-folder", create_folder)

        def upload_via_document_picker():
            container = subprocess.run(
                [args.x86sim, "--phone", args.device, "get_app_container", BUNDLE, "data"],
                check=True, capture_output=True, text=True,
            ).stdout.strip().splitlines()[-1]
            documents = Path(container) / "Documents"
            documents.mkdir(parents=True, exist_ok=True)
            (documents / "uitest-upload.txt").write_text("uploaded by UITA\n")
            for label in ("Add", "Create", "+"):
                try:
                    if ui.find({"label": label}):
                        ui.click({"label": label}, settle="fast")
                        break
                except Exception:
                    continue
            click_label(ui, "Upload file", timeout=30)
            wait_label(ui, "uitest-upload.txt", timeout=60)
            click_label(ui, "uitest-upload.txt")
            deadline = time.time() + 90
            while time.time() < deadline:
                if webdav("/uitest-upload.txt", "PROPFIND") in (200, 207):
                    return {"server": "uploaded"}
                time.sleep(2)
            raise TimeoutError("uploaded file did not appear on the server")

        recorder.step("uploads/document-picker-upload", upload_via_document_picker)

        def offline_and_reopen():
            # Long-press the row to open the context menu, then choose offline.
            element = ui.find({"label": "hello.txt"})
            bounds = element.get("bounds") or {}
            if not bounds:
                raise RuntimeError("row bounds unavailable")
            x = bounds["x"] + bounds.get("width", 0) // 2
            y = bounds["y"] + bounds.get("height", 0) // 2
            ui.action("pointer.long_press", {"x": x, "y": y, "duration_ms": 900})
            click_label(ui, "Set as available offline", timeout=30)
            try:
                if ui.find({"label": "OK"}):
                    ui.click({"label": "OK"})
            except Exception:
                pass
            time.sleep(3)
            if args.server_stop_cmd:
                subprocess.run(args.server_stop_cmd, shell=True, check=True)
            subprocess.run(
                [args.x86sim, "--phone", args.device, "terminate", BUNDLE],
                check=False, capture_output=True,
            )
            launch_via_cli(args.x86sim, args.device)
            wait_id(ui, "openSidebar", 120)
            subprocess.run(
                [args.x86sim, "--phone", args.device, "openurl", "nextcloud://openOffline"],
                check=True, capture_output=True, text=True,
            )
            wait_label(ui, "hello.txt", timeout=60)
            click_label(ui, "hello.txt")
            wait_label(ui, "Done", timeout=60)
            click_label(ui, "Done")
            if args.server_start_cmd:
                subprocess.run(args.server_start_cmd, shell=True, check=True)
            return {"offline_preview": "opened"}

        recorder.step("offline-storage/download-and-preview-offline", offline_and_reopen)

        def file_provider():
            launched = subprocess.run(
                [args.x86sim, "--phone", args.device, "launch", "com.apple.DocumentsApp"],
                check=False, capture_output=True, text=True,
            )
            if launched.returncode != 0:
                subprocess.run(
                    [args.x86sim, "--phone", args.device, "openurl", "shareddocuments://"],
                    check=True, capture_output=True, text=True,
                )
            time.sleep(3)
            wait_label(ui, "Nextcloud", timeout=60)
            click_label(ui, "Nextcloud")
            wait_label(ui, "QA-Qualification", timeout=60)
            detail = {"files_app_location": "Nextcloud"}
            subprocess.run(
                [args.x86sim, "--phone", args.device, "launch", BUNDLE],
                check=False, capture_output=True,
            )
            return detail

        recorder.step("file-provider/files-app-browse", file_provider)

        def background_transfer():
            # Background URLSession progress is observable in the app transfer UI;
            # actual suspension is a system decision, recorded rather than forced.
            subprocess.run(
                [args.x86sim, "--phone", args.device, "openurl", "nextcloud://openFiles"],
                check=True, capture_output=True, text=True,
            )
            for label in ("Transfers", "Uploads"):
                try:
                    if ui.find({"label": label}):
                        ui.click({"label": label})
                        return {"transfer_screen": label}
                except Exception:
                    continue
            raise RuntimeError("transfers screen not reachable")

        recorder.step("background-transfers/transfers-screen", background_transfer)

        recorder.skip(
            "authentication/client-certificate-and-login-flow-v2",
            "requires a TLS test server and interactive Safari view; static source coverage only",
        )
        recorder.skip(
            "background-transfers/system-suspension",
            "requires forensics over a suspended process; out of scope for this session",
        )
        recorder.skip(
            "sync/conflict-resolution",
            "multi-client conflict setup is not part of this single-client run",
        )
    finally:
        recorder.write()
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
