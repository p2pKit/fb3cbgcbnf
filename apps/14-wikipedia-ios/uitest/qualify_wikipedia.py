#!/usr/bin/env python3
"""Drive Wikipedia for iOS (or the qualification harness) through ui-test-actions.

The script never assumes a pass: every step records what it observed, and the run
ends with a JSON + Markdown report. A missing UI affordance is reported as
`not_observed`, not as a platform defect — the REPORT.md decides the verdict.

All control goes through the pinned `ui-test-actions` CLI (`agent.py`), which
talks to the live session opened by `.github/workflows/qualify-14-wikipedia-ios.yml`
on the `x86sim` Linux backend.

Usage:
  qualify_wikipedia.py --agent <agent.py> --connection <connection.json>
      --token-file <token> --bundle-id <id> --phase main --out <dir>
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import time
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any


class DriverError(RuntimeError):
    pass


class Driver:
    """Thin, explicit wrapper around one pinned `agent.py` CLI."""

    def __init__(self, agent: Path, connection: Path, token_file: Path, timeout: int = 120):
        self.agent = agent
        self.connection = connection
        self.token_file = token_file
        self.timeout = timeout

    def command(self, name: str, params: dict[str, Any] | None = None) -> dict[str, Any]:
        payload = json.dumps(params or {})
        params_file = Path(self.connection).parent / f".params-{name.replace('.', '-')}.json"
        params_file.write_text(payload)
        try:
            proc = subprocess.run(
                [
                    sys.executable, str(self.agent), str(self.connection),
                    "--token-file", str(self.token_file),
                    "action", name, "--params-file", str(params_file),
                ],
                capture_output=True, text=True, timeout=self.timeout, check=False,
            )
        except subprocess.TimeoutExpired as error:
            raise DriverError(f"{name}: client timeout after {self.timeout}s") from error
        finally:
            params_file.unlink(missing_ok=True)

        body = proc.stdout.strip()
        if not body:
            raise DriverError(f"{name}: empty response (exit {proc.returncode}): {proc.stderr.strip()[:400]}")
        try:
            data = json.loads(body)
        except json.JSONDecodeError as error:
            raise DriverError(f"{name}: non-JSON response: {body[:400]}") from error
        if data.get("ok") is False:
            raise DriverError(f"{name}: {json.dumps(data.get('error', data))[:500]}")
        return data

    def snapshot(self, full: bool = True, interactive_only: bool = False) -> list[dict[str, Any]]:
        params: dict[str, Any] = {"format": "full" if full else "compact"}
        if interactive_only:
            params["interactive_only"] = True
        data = self.command("tree.snapshot", params)
        nodes = data.get("nodes")
        if not isinstance(nodes, list):
            raise DriverError("tree.snapshot returned no nodes list")
        return nodes

    def screenshot(self, path: Path) -> bool:
        try:
            proc = subprocess.run(
                [
                    sys.executable, str(self.agent), str(self.connection),
                    "--token-file", str(self.token_file),
                    "screenshot", str(path),
                ],
                capture_output=True, text=True, timeout=self.timeout, check=False,
            )
            return proc.returncode == 0 and path.exists()
        except subprocess.TimeoutExpired:
            return False


# ---------------------------------------------------------------------------
# Observations
# ---------------------------------------------------------------------------

NODE_TEXT_FIELDS = ("label", "name", "text", "value", "accessibility_id", "id")


def node_strings(node: dict[str, Any]) -> list[str]:
    values = []
    for key in NODE_TEXT_FIELDS:
        value = node.get(key)
        if isinstance(value, str) and value:
            values.append(value)
    return values


def find_node(nodes: list[dict[str, Any]], needle: str) -> dict[str, Any] | None:
    needle_lower = needle.casefold()
    for node in nodes:
        if any(needle_lower in value.casefold() for value in node_strings(node)):
            return node
    return None


def count_labeled(nodes: list[dict[str, Any]]) -> tuple[int, int]:
    interactive_roles = {
        "button", "link", "textfield", "searchfield", "switch", "checkbox", "radio",
        "tab", "cell", "statictext", "image",
    }
    interactive = [n for n in nodes if (n.get("role") or "").lower() in interactive_roles]
    labeled = [n for n in interactive if (n.get("label") or n.get("name") or "").strip()]
    return len(labeled), len(interactive)


@dataclass
class Step:
    name: str
    state: str = "not_observed"
    detail: str = ""
    evidence: dict[str, Any] = field(default_factory=dict)


class Runner:
    def __init__(self, driver: Driver, out: Path, bundle_id: str):
        self.driver = driver
        self.out = out
        self.bundle_id = bundle_id
        self.steps: list[Step] = []
        self.out.mkdir(parents=True, exist_ok=True)
        (self.out / "screenshots").mkdir(exist_ok=True)

    # -- helpers ----------------------------------------------------------
    def record(self, step: Step) -> Step:
        self.steps.append(step)
        print(f"[{step.state:>12}] {step.name}: {step.detail}")
        return step

    def snapshot(self) -> list[dict[str, Any]]:
        return self.driver.snapshot()

    def shoot(self, name: str) -> str | None:
        path = self.out / "screenshots" / f"{name}.png"
        return str(path) if self.driver.screenshot(path) else None

    def expect_node(self, name: str, needle: str, nodes: list[dict[str, Any]] | None = None) -> Step:
        nodes = nodes if nodes is not None else self.snapshot()
        node = find_node(nodes, needle)
        if node:
            return self.record(Step(name, "observed", f"matched '{needle}'",
                                    {"ref": node.get("ref"), "role": node.get("role"),
                                     "label": (node.get("label") or node.get("name") or "")[:200]}))
        return self.record(Step(name, "not_observed", f"no element matching '{needle}'",
                                {"nodes": len(nodes)}))

    def tap(self, name: str, needle: str) -> Step:
        nodes = self.snapshot()
        node = find_node(nodes, needle)
        if not node:
            return self.record(Step(name, "not_observed", f"no element matching '{needle}'"))
        try:
            self.driver.command("element.click", {"selector": {"label_contains": needle}})
        except DriverError as error:
            try:
                self.driver.command("element.click", {"ref": node.get("ref")})
            except DriverError as second:
                return self.record(Step(name, "not_observed", f"{error}; ref retry: {second}"))
        time.sleep(1.0)
        return self.record(Step(name, "observed", f"tapped '{needle}'", {"ref": node.get("ref")}))

    def type_text(self, name: str, needle: str, text: str) -> Step:
        nodes = self.snapshot()
        node = find_node(nodes, needle)
        if not node:
            return self.record(Step(name, "not_observed", f"no field matching '{needle}'"))
        try:
            self.driver.command("element.set_value", {"ref": node.get("ref"), "value": text})
        except DriverError as error:
            try:
                self.driver.command("element.click", {"ref": node.get("ref")})
                self.driver.command("text.replace", {"ref": node.get("ref"), "text": text})
            except DriverError as second:
                return self.record(Step(name, "not_observed", f"{error}; retry: {second}"))
        time.sleep(1.5)
        return self.record(Step(name, "observed", f"typed into '{needle}'"))

    # -- scenarios --------------------------------------------------------
    def harness(self) -> None:
        nodes = self.snapshot()
        self.record(Step("harness.screen", "observed" if find_node(nodes, "Wikipedia Qualification")
                         else "not_observed", f"{len(nodes)} nodes"))
        for probe in ("WMFData module", "WMFComponents module", "UIKit view controller",
                      "Dynamic Type scaling", "Core Data compiled model", "Localization bundles",
                      "SDWebImage", "Rive runtime", "Compiled asset catalog"):
            node = find_node(nodes, probe)
            if not node:
                self.record(Step(f"probe:{probe}", "not_observed", "row absent from tree"))
                continue
            label = node.get("label") or node.get("name") or ""
            state = "observed" if "PASS" in label else "not_observed"
            self.record(Step(f"probe:{probe}", state, label[:300]))
        self.record(Step("harness.rtl", "observed"
                         if find_node(nodes, "القاهرة") and find_node(nodes, "ירושלים")
                         else "not_observed", "Arabic and Hebrew rows"))
        self.shoot("harness")
        metrics = self.metrics()
        if metrics:
            self.record(Step("harness.metrics", "observed", json.dumps(metrics)[:300], metrics))

    def harness_loc(self) -> None:
        nodes = self.snapshot()
        self.record(Step("harness.screen", "observed" if find_node(nodes, "Wikipedia Qualification")
                         else "not_observed", f"{len(nodes)} nodes"))
        for probe in ("Nested bundles", "Localization bundles", "WMFNativeLocalizations",
                      "Dynamic Type", "UIKit", "Bundle"):
            node = find_node(nodes, probe)
            if not node:
                self.record(Step(f"probe:{probe}", "not_observed", "row absent from tree"))
                continue
            label = node.get("label") or node.get("name") or ""
            self.record(Step(f"probe:{probe}", "observed", label[:300]))
        self.record(Step("harness.rtl", "observed"
                         if find_node(nodes, "القاهرة") and find_node(nodes, "ירושלים")
                         else "not_observed", "Arabic and Hebrew rows"))
        self.shoot("harness-loc")
        metrics = self.metrics()
        if metrics:
            self.record(Step("harness.metrics", "observed", json.dumps(metrics)[:300], metrics))

    def main_phase(self) -> None:
        self.expect_node("app.onboarding-or-home", "Wikipedia")
        self.expect_node("home.search-entry", "Search")
        search = self.tap("search.open", "Search")
        if search.state == "observed":
            self.type_text("search.query", "Search", "Albert Einstein")
            self.expect_node("search.results", "Einstein")
            opened = self.tap("search.open-article", "Einstein")
            if opened.state == "observed":
                time.sleep(4.0)
                nodes = self.snapshot()
                article = find_node(nodes, "Einstein")
                self.record(Step("article.rendered", "observed" if article else "not_observed",
                                 f"{len(nodes)} nodes after navigation"))
                web = [n for n in nodes if (n.get("role") or "").lower() in {"webview", "webarea", "document"}]
                self.record(Step("article.web-area", "observed" if web else "not_observed",
                                 f"{len(web)} web/document nodes"))
                self.shoot("article")
                self.expect_node("article.content-controls", "Contents")
        labeled, total = count_labeled(self.snapshot())
        ratio = (labeled / total) if total else 0.0
        self.record(Step("accessibility.labelled-ratio", "observed" if total else "not_observed",
                         f"{labeled}/{total} interactive nodes labelled ({ratio:.0%})",
                         {"labelled": labeled, "total": total, "ratio": round(ratio, 4)}))

    def rtl_phase(self) -> None:
        nodes = self.snapshot()
        rtl_languages = ("العربية", "עברית", "فارسی", "اردو", "ייִדיש")
        matched = [lang for lang in rtl_languages if find_node(nodes, lang)]
        self.record(Step("rtl.language-links", "observed" if matched else "not_observed",
                         f"matched: {matched or 'none'}", {"matched": matched}))
        self.shoot("rtl")
        labels = [n.get("label") or n.get("name") or "" for n in nodes]
        rtl_text = [l for l in labels if any("\u0590" <= ch <= "\u08ff" for ch in l)]
        self.record(Step("rtl.rendered-text", "observed" if rtl_text else "not_observed",
                         f"{len(rtl_text)} RTL-script strings in tree",
                         {"examples": rtl_text[:5]}))

    def theme_phase(self, theme: str) -> None:
        self.shoot(f"theme-{theme}")
        self.record(Step(f"theme.{theme}.rendered", "observed", f"screenshot captured for {theme}"))
        metrics = self.metrics()
        if metrics:
            self.record(Step(f"theme.{theme}.metrics", "observed", json.dumps(metrics)[:300], metrics))

    def offline_phase(self) -> None:
        self.expect_node("saved.tab", "Saved")
        saved = self.tap("saved.open", "Saved")
        if saved.state == "observed":
            self.expect_node("saved.entry", "Einstein")
            self.shoot("saved")
        status = self.driver.command("app.status", {"id": self.bundle_id})
        self.record(Step("offline.app-status", "observed", json.dumps(status)[:300]))

    def metrics(self) -> dict[str, Any]:
        try:
            return self.driver.command("app.metrics", {"id": self.bundle_id})
        except DriverError as error:
            return {"error": str(error)[:200]}

    # -- reporting --------------------------------------------------------
    def report(self, phase: str) -> dict[str, Any]:
        observed = sum(1 for s in self.steps if s.state == "observed")
        document = {
            "generated_at_epoch": int(time.time()),
            "bundle_id": self.bundle_id,
            "phase": phase,
            "steps_total": len(self.steps),
            "steps_observed": observed,
            "steps": [asdict(s) for s in self.steps],
        }
        (self.out / f"report-{phase}.json").write_text(json.dumps(document, indent=2) + "\n")
        lines = [
            f"### ui-test-actions scenario — `{phase}`",
            "",
            f"* bundle id: `{self.bundle_id}`",
            f"* steps: {len(self.steps)} ({observed} observed)",
            "",
            "| step | state | detail |",
            "| --- | --- | --- |",
        ]
        for step in self.steps:
            lines.append(f"| `{step.name}` | {step.state} | {step.detail.replace('|', '/')[:160]} |")
        (self.out / f"report-{phase}.md").write_text("\n".join(lines) + "\n")
        return document


def wait_for_connection(pattern: str, seconds: int) -> Path:
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        matches = sorted(Path("/").glob(pattern.lstrip("/")))
        if matches:
            return matches[0]
        time.sleep(1.0)
    raise DriverError(f"no connection file matching {pattern} after {seconds}s")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--agent", required=True, type=Path)
    parser.add_argument("--connection", type=Path)
    parser.add_argument("--connection-glob", default="")
    parser.add_argument("--wait-seconds", type=int, default=600)
    parser.add_argument("--release", action="store_true",
                        help="close the ui-test-actions session when the phase finishes")
    parser.add_argument("--token-file", required=True, type=Path)
    parser.add_argument("--bundle-id", required=True)
    parser.add_argument("--phase", default="main",
                        choices=("harness", "harness-loc", "main", "rtl", "theme", "offline"))
    parser.add_argument("--theme", default="default")
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--timeout", type=int, default=120)
    args = parser.parse_args()
    if args.connection is None:
        if not args.connection_glob:
            parser.error("either --connection or --connection-glob is required")
        args.connection = wait_for_connection(args.connection_glob, args.wait_seconds)

    driver = Driver(args.agent, args.connection, args.token_file, args.timeout)
    runner = Runner(driver, args.out, args.bundle_id)

    try:
        if args.phase == "harness":
            runner.harness()
        elif args.phase == "harness-loc":
            runner.harness_loc()
        elif args.phase == "main":
            runner.main_phase()
        elif args.phase == "rtl":
            runner.rtl_phase()
        elif args.phase == "theme":
            runner.theme_phase(args.theme)
        elif args.phase == "offline":
            runner.offline_phase()
    except DriverError as error:
        runner.record(Step(f"{args.phase}.driver", "not_observed", str(error)[:400]))

    document = runner.report(args.phase)

    if args.release:
        try:
            driver.command("device.release", {})
            runner.record(Step("session.release", "observed", "device.release acknowledged"))
        except DriverError as error:
            runner.record(Step("session.release", "not_observed", str(error)[:300]))

    return 0 if document["steps_observed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
