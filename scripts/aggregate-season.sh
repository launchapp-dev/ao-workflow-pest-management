#!/usr/bin/env bash
# aggregate-season.sh — Aggregate all season data for the end-of-season IPM report
# Reads scouting, treatment, and effectiveness data for the current season
# Writes data/summaries/season-{year}.json
# Timeout: 300 seconds

set -euo pipefail

YEAR=$(date +%Y)
SUMMARIES_DIR="data/summaries"
ERRORS_DIR="data/errors"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)

mkdir -p "$SUMMARIES_DIR" "$ERRORS_DIR"

echo "[aggregate] Aggregating season $YEAR data..."

python3 - <<'PYEOF'
import json
import os
import sys
from datetime import datetime, date
from collections import defaultdict

year = date.today().year
season_start = date(year, 4, 1)
season_end = date(year, 10, 31)

summary = {
    "season_year": year,
    "generated_date": date.today().isoformat(),
    "scouting": {
        "total_scouting_dates": 0,
        "total_field_observations": 0,
        "pest_detections": defaultdict(int),
        "monthly_pressure": defaultdict(lambda: defaultdict(list)),
    },
    "treatments": {
        "total_applications": 0,
        "by_type": defaultdict(int),
        "by_product": defaultdict(int),
        "by_moa_group": defaultdict(int),
        "total_cost_estimate": 0.0,
        "applications_list": [],
    },
    "effectiveness": {
        "total_evaluations": 0,
        "by_product": defaultdict(list),
        "resistance_flags": [],
    },
    "beneficials": {
        "total_observations": 0,
        "by_species": defaultdict(int),
    },
    "fields": [],
}

# --- Aggregate scouting data ---
scouting_dir = "data/scouting"
if os.path.isdir(scouting_dir):
    for date_dir in sorted(os.listdir(scouting_dir)):
        try:
            scout_date = date.fromisoformat(date_dir)
        except ValueError:
            continue
        if not (season_start <= scout_date <= season_end):
            continue

        summary["scouting"]["total_scouting_dates"] += 1
        month_key = scout_date.strftime("%Y-%m")

        date_path = os.path.join(scouting_dir, date_dir)
        for field_file in os.listdir(date_path):
            if not field_file.endswith(".json"):
                continue

            field_id = field_file.replace(".json", "")
            try:
                with open(os.path.join(date_path, field_file)) as f:
                    observations = json.load(f)
            except Exception:
                continue

            for obs in observations:
                if obs.get("is_beneficial", False):
                    species = obs.get("pest_name", "unknown")
                    summary["beneficials"]["total_observations"] += 1
                    summary["beneficials"]["by_species"][species] += 1
                else:
                    pest = obs.get("pest_name", "unknown")
                    count = obs.get("count_per_m2", 0)
                    summary["scouting"]["total_field_observations"] += 1
                    summary["scouting"]["pest_detections"][pest] += 1
                    summary["scouting"]["monthly_pressure"][month_key][pest].append(count)

# --- Aggregate treatment history ---
history_file = "data/treatments/history.json"
if os.path.isfile(history_file):
    try:
        with open(history_file) as f:
            history = json.load(f)
    except Exception:
        history = []

    for t in history:
        try:
            applied_date = date.fromisoformat(t.get("applied_date", ""))
        except ValueError:
            continue
        if not (season_start <= applied_date <= season_end):
            continue

        summary["treatments"]["total_applications"] += 1
        t_type = t.get("treatment_type", "unknown")
        product = t.get("product", "unknown")
        moa = t.get("moa_group", "unknown")
        cost = t.get("cost_per_acre", 0) * t.get("acres_treated", 0)

        summary["treatments"]["by_type"][t_type] += 1
        summary["treatments"]["by_product"][product] += 1
        summary["treatments"]["by_moa_group"][moa] += 1
        summary["treatments"]["total_cost_estimate"] += cost
        summary["treatments"]["applications_list"].append({
            "date": t.get("applied_date"),
            "field_id": t.get("field_id"),
            "pest_target": t.get("pest_target"),
            "product": product,
            "treatment_type": t_type,
            "moa_group": moa,
            "acres": t.get("acres_treated", 0),
            "cost": round(cost, 2),
        })

# --- Aggregate effectiveness data ---
effectiveness_dir = "data/effectiveness"
if os.path.isdir(effectiveness_dir):
    for eff_file in sorted(os.listdir(effectiveness_dir)):
        if not eff_file.endswith(".json"):
            continue
        try:
            eff_date = date.fromisoformat(eff_file.replace(".json", ""))
        except ValueError:
            continue
        if not (season_start <= eff_date <= season_end):
            continue

        try:
            with open(os.path.join(effectiveness_dir, eff_file)) as f:
                evaluations = json.load(f)
        except Exception:
            continue

        for ev in evaluations:
            summary["effectiveness"]["total_evaluations"] += 1
            product = ev.get("product", "unknown")
            efficacy = ev.get("efficacy_pct")
            if efficacy is not None:
                summary["effectiveness"]["by_product"][product].append(efficacy)
            if ev.get("status") in ("poor-efficacy",) and efficacy is not None and efficacy < 50:
                summary["effectiveness"]["resistance_flags"].append({
                    "product": product,
                    "field_id": ev.get("field_id"),
                    "efficacy_pct": efficacy,
                    "date": eff_date.isoformat(),
                })

# --- Compute product average efficacies ---
product_efficacy = {}
for product, efficacies in summary["effectiveness"]["by_product"].items():
    if efficacies:
        product_efficacy[product] = {
            "avg_efficacy_pct": round(sum(efficacies) / len(efficacies), 1),
            "min_efficacy_pct": round(min(efficacies), 1),
            "applications_evaluated": len(efficacies),
        }

# --- Convert defaultdicts for JSON serialization ---
out = {
    "season_year": summary["season_year"],
    "generated_date": summary["generated_date"],
    "scouting": {
        "total_scouting_dates": summary["scouting"]["total_scouting_dates"],
        "total_field_observations": summary["scouting"]["total_field_observations"],
        "pest_detections": dict(summary["scouting"]["pest_detections"]),
        "monthly_pressure": {
            month: {
                pest: {"max": round(max(counts), 4), "avg": round(sum(counts)/len(counts), 4), "samples": len(counts)}
                for pest, counts in pests.items()
            }
            for month, pests in summary["scouting"]["monthly_pressure"].items()
        },
    },
    "treatments": {
        "total_applications": summary["treatments"]["total_applications"],
        "by_type": dict(summary["treatments"]["by_type"]),
        "by_product": dict(summary["treatments"]["by_product"]),
        "by_moa_group": dict(summary["treatments"]["by_moa_group"]),
        "total_cost_estimate_usd": round(summary["treatments"]["total_cost_estimate"], 2),
        "applications_list": summary["treatments"]["applications_list"],
    },
    "effectiveness": {
        "total_evaluations": summary["effectiveness"]["total_evaluations"],
        "by_product": product_efficacy,
        "resistance_flags": summary["effectiveness"]["resistance_flags"],
    },
    "beneficials": {
        "total_observations": summary["beneficials"]["total_observations"],
        "by_species": dict(summary["beneficials"]["by_species"]),
    },
}

out_path = f"data/summaries/season-{year}.json"
with open(out_path, "w") as f:
    json.dump(out, f, indent=2)

print(f"[aggregate] Season {year} summary written to {out_path}")
print(f"[aggregate] Scouting dates: {out['scouting']['total_scouting_dates']}")
print(f"[aggregate] Total treatments: {out['treatments']['total_applications']}")
print(f"[aggregate] Effectiveness evaluations: {out['effectiveness']['total_evaluations']}")
print(f"[aggregate] Resistance flags: {len(out['effectiveness']['resistance_flags'])}")
PYEOF

echo "[aggregate] Done"
exit 0
