#!/usr/bin/env python3
"""
normalize_scouting.py — Normalize raw scouting data to standard IPM format.

Usage:
    python3 normalize_scouting.py csv  < input.csv
    python3 normalize_scouting.py json < input.json

Outputs JSON array of normalized observation records to stdout.
Logs validation errors to stderr.
"""

import sys
import json
import csv
from datetime import datetime
from io import StringIO

REQUIRED_CSV = {"field_id", "scout_date", "pest_observed", "count", "unit_area_m2"}
REQUIRED_JSON_REPORT = {"field_id", "observations"}

BENEFICIALS_KEYWORDS = {
    "lacewing", "lady-beetle", "ladybug", "syrphid", "parasitic-wasp",
    "trichogramma", "ground-beetle", "braconid", "hover-fly", "beneficial"
}

MINIMUM_SAMPLE_POINTS = {
    "corn-earworm": 20,
    "soybean-aphid": 30,
    "european-corn-borer": 25,
    "western-corn-rootworm": 4,
}


def is_beneficial(pest_name: str) -> bool:
    name_lower = pest_name.lower()
    return any(kw in name_lower for kw in BENEFICIALS_KEYWORDS)


def confidence_score(count_per_m2: float, sampling_method: str, sample_size: int = 1) -> str:
    if sample_size >= 20:
        return "high"
    elif sample_size >= 5:
        return "medium"
    elif count_per_m2 > 0:
        return "medium"
    return "low"


def normalize_csv(data: str) -> list:
    records = []
    reader = csv.DictReader(StringIO(data))

    for i, row in enumerate(reader, 1):
        missing = REQUIRED_CSV - set(row.keys())
        if missing:
            print(f"Row {i}: missing fields {missing}", file=sys.stderr)
            continue

        try:
            count = float(row["count"])
            unit_area = float(row.get("unit_area_m2", 1) or 1)
            count_per_m2 = count / unit_area
        except (ValueError, ZeroDivisionError) as e:
            print(f"Row {i}: invalid count/unit_area — {e}", file=sys.stderr)
            continue

        pest_name = row["pest_observed"].strip()
        record = {
            "field_id": row["field_id"].strip(),
            "scout_date": row["scout_date"].strip(),
            "location": {
                "lat": float(row.get("location_lat", 0) or 0),
                "lon": float(row.get("location_lon", 0) or 0),
            },
            "pest_name": pest_name,
            "count_per_m2": round(count_per_m2, 4),
            "life_stage": row.get("life_stage", "unknown").strip(),
            "sampling_method": row.get("sampling_method", "unknown").strip(),
            "crop_stage": row.get("crop_stage", "unknown").strip(),
            "is_beneficial": is_beneficial(pest_name),
            "confidence": confidence_score(count_per_m2, row.get("sampling_method", "")),
            "notes": row.get("notes", "").strip(),
            "source": "csv",
        }
        records.append(record)

    return records


def normalize_json(data: str) -> list:
    records = []
    try:
        payload = json.loads(data)
    except json.JSONDecodeError as e:
        print(f"JSON parse error: {e}", file=sys.stderr)
        return []

    # Support both array of reports and single report wrapper
    reports = payload if isinstance(payload, list) else payload.get("reports", [payload])

    for report in reports:
        missing = REQUIRED_JSON_REPORT - set(report.keys())
        if missing:
            print(f"Report missing fields: {missing}", file=sys.stderr)
            continue

        field_id = report["field_id"]
        scout_date = report.get("date", report.get("scout_date", datetime.today().strftime("%Y-%m-%d")))
        crop_stage = report.get("crop_stage", "unknown")
        location = report.get("location", {"lat": 0, "lon": 0})

        for obs in report.get("observations", []):
            pest_name = obs.get("pest", obs.get("pest_name", "unknown"))
            count = float(obs.get("count", 0))
            unit_area = float(obs.get("unit_area_m2", 1) or 1)
            count_per_m2 = count / unit_area

            record = {
                "field_id": field_id,
                "scout_date": scout_date,
                "location": location,
                "pest_name": pest_name,
                "count_per_m2": round(count_per_m2, 4),
                "life_stage": obs.get("life_stage", "unknown"),
                "sampling_method": obs.get("method", obs.get("sampling_method", "unknown")),
                "crop_stage": obs.get("crop_stage", crop_stage),
                "is_beneficial": is_beneficial(pest_name),
                "confidence": confidence_score(count_per_m2, obs.get("method", "")),
                "notes": obs.get("notes", ""),
                "source": "json",
            }
            records.append(record)

    return records


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in ("csv", "json"):
        print("Usage: normalize_scouting.py [csv|json] < input_file", file=sys.stderr)
        sys.exit(1)

    fmt = sys.argv[1]
    raw = sys.stdin.read()

    if fmt == "csv":
        records = normalize_csv(raw)
    else:
        records = normalize_json(raw)

    print(json.dumps(records, indent=2))


if __name__ == "__main__":
    main()
