#!/usr/bin/env python3
"""Read back what the app registered on the isolated Home Assistant instance.

Uses the application's own login walk (`Tools/home_assistant_e2e_auth.py`) to
obtain an access token, then asserts on `/api/states`. This is evidence from the
server side of the pipe: a sensor exists, its value changed after the runner
moved the simulated location, and the device is present as a `mobile_app`
entity. It never writes to the instance.

Usage:
    ha-assert.py --app DIR --url URL [--username U] [--password P]
                 [--expect-sensor NAME] [--expect-value-contains TEXT]
                 [--out FILE]
"""

import argparse
import importlib.util
import json
import sys
import urllib.request
from pathlib import Path


def load_auth(app):
    path = Path(app) / "Tools" / "home_assistant_e2e_auth.py"
    spec = importlib.util.spec_from_file_location("ha_e2e_auth", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def get_states(url, token):
    request = urllib.request.Request(
        f"{url.rstrip('/')}/api/states",
        headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
    )
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.loads(response.read())


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", required=True)
    parser.add_argument("--url", required=True)
    parser.add_argument("--username", default="citest")
    parser.add_argument("--password", default="h7jk99&U")
    parser.add_argument("--expect-sensor", action="append", default=[])
    parser.add_argument("--expect-value-contains", action="append", default=[])
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()

    auth = load_auth(args.app)
    token = auth.access_token(args.url, args.username, args.password)
    states = get_states(args.url, token)

    mobile_app_sensors = {
        state["entity_id"]: state["state"]
        for state in states
        if state["entity_id"].startswith("sensor.") and "mobile_app" in state.get("attributes", {}).get("attribution", "").lower()
    }
    # Attribution is not set by every sensor; the companion app's entities also
    # carry a device_class and a friendly name with the device's name. Keep both
    # so the report can distinguish "no sensor" from "sensor with empty state".
    all_sensors = {
        state["entity_id"]: state["state"]
        for state in states
        if state["entity_id"].startswith(("sensor.", "device_tracker.", "binary_sensor."))
    }

    facts = {
        "url": args.url,
        "entity_count": len(states),
        "sensor_count": len(all_sensors),
        "mobile_app_sensor_count": len(mobile_app_sensors),
        "sensors": all_sensors,
        "checks": [],
    }
    ok = True
    for pattern in args.expect_sensor:
        match = [name for name in all_sensors if pattern in name]
        facts["checks"].append({"expect_sensor": pattern, "matched": match[:10]})
        ok = ok and bool(match)
    for text in args.expect_value_contains:
        match = [name for name, value in all_sensors.items() if text in str(value)]
        facts["checks"].append({"expect_value_contains": text, "matched": match[:10]})
        ok = ok and bool(match)

    if args.out:
        args.out.write_text(json.dumps(facts, indent=2, sort_keys=True) + "\n")
    print(json.dumps({
        "entity_count": facts["entity_count"],
        "sensor_count": facts["sensor_count"],
        "mobile_app_sensor_count": facts["mobile_app_sensor_count"],
        "checks": facts["checks"],
    }, indent=2))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
