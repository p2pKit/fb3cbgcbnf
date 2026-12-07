"""Minimal UI Test Actions acceptance primitives for the Kira Manga qualification suite.

These mirror the semantics of the platform's own `qualification_uita.py` so the
`passed / failed / blocked / simulator-prerequisite-missing / verification-error`
vocabulary and `gate_summary` shape stay identical across campaign reports. Copied by
behaviour, not by import: this file has no dependency on the qualification repository.
"""

from __future__ import annotations

import json
from pathlib import Path


class Blocked(RuntimeError):
    """A documented precondition is missing; never counted as an application failure."""


def dump(path: Path, data) -> None:
    path = Path(path)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(data, indent=2, ensure_ascii=False, sort_keys=True) + "\n")
    temporary.replace(path)


def reply_result(reply, operation):
    if not reply.get("ok"):
        error = reply.get("error") or {}
        raise RuntimeError(
            f"ui-test-actions command failed: {operation} "
            f"({error.get('code') or 'unknown'})")
    return reply["result"]


def selector(query):
    if isinstance(query, dict):
        return {"visible": True, **query}
    if query.startswith("~"):
        return {"label_contains": query[1:], "visible": True}
    if query.startswith("#"):
        return {"accessibility_id": query[1:], "visible": True}
    return {"label": query, "visible": True}


def gate_summary(cases, *, strict_all_gates, physical_device=(), source_exclusions=()):
    """Same buckets and pass/fail rule as the platform acceptance summary."""
    result = {
        "passed_required_sim": [],
        "failed_required_sim": [],
        "physical_device_external": [],
        "source_inapplicable": [],
        "observed_regressions": [],
        "documented_gaps": [],
        "verification_errors": [],
        "blocked_checks": [],
    }
    for name, case in cases.items():
        status = case.get("status")
        if status in ("pass", "passed"):
            result["passed_required_sim"].append(name)
            continue
        if status == "physical-device-external" and name in physical_device:
            result["physical_device_external"].append(name)
            result["documented_gaps"].append(name)
            continue
        if status == "not-shipped-at-pinned-commit" and name in source_exclusions:
            result["source_inapplicable"].append(name)
            continue
        result["failed_required_sim"].append(name)
        if status == "simulator-prerequisite-missing":
            result["documented_gaps"].append(name)
        elif status in ("fail", "failed"):
            result["observed_regressions"].append(name)
        elif status == "blocked":
            result["blocked_checks"].append(name)
        else:
            result["verification_errors"].append(name)
    failed = (
        not result["passed_required_sim"]
        or result["observed_regressions"]
        or result["verification_errors"]
        or result["blocked_checks"]
        or (strict_all_gates and result["failed_required_sim"])
    )
    result["status"] = "failed" if failed else (
        "passed-with-documented-gaps" if result["documented_gaps"] else "passed"
    )
    result["strict_all_gates"] = strict_all_gates
    return result
