"""Evaluate independent system measurements. No publishing or desktop changes."""
from pathlib import Path
from statistics import median
import argparse
import hashlib
import json
import math
import re

REVIEWS = ("ko_windows", "en_windows", "single", "side", "stacked", "fresh_setup", "existing_smooth",
           "cancel_setup", "crash_recovery", "remove_from_settings", "subsequent_user_changes",
           "no_admin_at_login", "offline_search", "search_after_rename", "recording_saved", "eight_hours")
METRICS = ("workflow_ms", "system_used_mib", "system_cpu_s")

def require(value, message):
    if not value:
        raise ValueError(message)

def positive(value):
    return type(value) in (int, float) and math.isfinite(value) and value > 0

def evaluate(data, sha):
    require(re.fullmatch("[0-9a-f]{64}", sha) and data.get("installer_sha256") == sha, "Wrong installer")
    for key in REVIEWS:
        require(data["review"].get(key) is True, "Missing review: " + key)
    seen = set()
    results = {}
    for group in "ABCD":
        rows = data["runs"][group]
        require(len(rows) >= 5, "Need five logins per group")
        for row in rows:
            key = row["login"]
            require(isinstance(key, str) and key.strip() and key not in seen, "Duplicate or missing login")
            seen.add(key)
            require(all(positive(row[m]) for m in METRICS), "Bad metric")
            require(type(row["errors"]) is int and row["errors"] == 0, "Workflow error")
            require(row["scenario"] == data["scenario"] and bool(data["scenario"]), "Different scenarios")
        results[group] = {m: median(row[m] for row in rows) for m in METRICS}
    for name, threshold in (("first_frame_ms", 50), ("input_ready_ms", 220)):
        samples = data[name]
        require(len(samples) >= 100 and all(positive(n) for n in samples), "Need 100 valid " + name)
        p95 = sorted(samples)[math.ceil(len(samples) * .95)-1]
        require(p95 <= threshold, "Slow p95 " + name)
        results[name+"_p95"] = p95
    require(type(data["focus_trials"]) is int and data["focus_trials"] >= 100, "Insufficient focus trials")
    for field in ("wrong_focus", "double_actions", "lost_windows", "lost_files"):
        require(type(data[field]) is int and data[field] == 0, "Nonzero " + field)
    a, d = results["A"], results["D"]
    require(d["workflow_ms"] <= .75*a["workflow_ms"], "Workflow reduction below 25%")
    require(a["system_used_mib"]-d["system_used_mib"] >= 200, "Memory saving below 200 MiB")
    require(d["system_cpu_s"] <= .85*a["system_cpu_s"], "System CPU reduction below 15%")
    return results

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("measurements", type=Path)
    parser.add_argument("installer", type=Path)
    args = parser.parse_args()
    try:
        with args.installer.open("rb") as f:
            sha = hashlib.file_digest(f, "sha256").hexdigest()
        data = json.loads(args.measurements.read_text(encoding="utf-8-sig"))
        print(json.dumps(evaluate(data, sha), indent=2))
    except (KeyError, ValueError, TypeError, OSError, OverflowError) as e:
        raise SystemExit("BLOCKED: " + str(e))
