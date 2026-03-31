#!/usr/bin/env bash
# collect-effectiveness.sh — Compare pre/post treatment pest counts for effectiveness analysis
# Writes data/effectiveness/{date}.json with treatment efficacy calculations
# Always exits 0 — errors logged, not fatal

set -euo pipefail

TREATMENTS_FILE="data/treatments/history.json"
SCOUTING_DIR="data/scouting"
EFFECTIVENESS_DIR="data/effectiveness"
ERRORS_DIR="data/errors"
TODAY=$(date +%Y-%m-%d)
LOOKBACK_DAYS=14
TIMESTAMP=$(date +%Y%m%d_%H%M%S)

mkdir -p "$EFFECTIVENESS_DIR" "$ERRORS_DIR"

if [[ ! -f "$TREATMENTS_FILE" ]]; then
    echo "[effectiveness] No treatment history found at $TREATMENTS_FILE"
    echo "[]" > "$EFFECTIVENESS_DIR/$TODAY.json"
    exit 0
fi

python3 - <<'PYEOF'
import json
import os
import sys
from datetime import datetime, timedelta, date

today = date.today()
lookback_days = 14
cutoff = today - timedelta(days=lookback_days)

# Load treatment history
try:
    with open("data/treatments/history.json") as f:
        history = json.load(f)
except Exception as e:
    print(f"[effectiveness] Error reading treatment history: {e}", file=sys.stderr)
    history = []

results = []

for treatment in history:
    applied_date_str = treatment.get("applied_date", "")
    if not applied_date_str:
        continue

    try:
        applied_date = date.fromisoformat(applied_date_str)
    except ValueError:
        continue

    # Only look at treatments applied in the last N days that have had time for post-scout
    if applied_date < cutoff or applied_date > today - timedelta(days=3):
        continue

    field_id = treatment.get("field_id", "")
    pest_target = treatment.get("pest_target", "")
    product = treatment.get("product", "")
    expected_efficacy = treatment.get("expected_efficacy_pct", 80)

    # Find scouting data just before application (pre-treatment count)
    pre_count = None
    pre_date = None
    post_count = None
    post_date = None

    scouting_dir = "data/scouting"
    if not os.path.isdir(scouting_dir):
        continue

    # Scan all scouting dates for this field
    field_counts = []
    for date_dir in sorted(os.listdir(scouting_dir)):
        field_file = os.path.join(scouting_dir, date_dir, f"{field_id}.json")
        if not os.path.isfile(field_file):
            continue
        try:
            scout_date = date.fromisoformat(date_dir)
        except ValueError:
            continue

        try:
            with open(field_file) as f:
                observations = json.load(f)
        except Exception:
            continue

        # Find matching pest observations
        pest_obs = [
            o for o in observations
            if o.get("pest_name", "").lower() == pest_target.lower()
            and not o.get("is_beneficial", False)
        ]

        if pest_obs:
            avg_count = sum(o.get("count_per_m2", 0) for o in pest_obs) / len(pest_obs)
            field_counts.append((scout_date, avg_count))

    # Find closest pre-treatment scout (within 7 days before)
    for scout_date, count in sorted(field_counts):
        if applied_date - timedelta(days=7) <= scout_date < applied_date:
            if pre_date is None or scout_date > pre_date:
                pre_date = scout_date
                pre_count = count
        elif scout_date > applied_date:
            if post_date is None or scout_date < post_date:
                post_date = scout_date
                post_count = count

    if pre_count is None or post_count is None:
        status = "insufficient-data"
        efficacy_pct = None
    elif pre_count == 0:
        status = "no-pre-count"
        efficacy_pct = None
    else:
        reduction = max(0.0, pre_count - post_count)
        efficacy_pct = round((reduction / pre_count) * 100, 1)
        if efficacy_pct >= expected_efficacy * 0.8:
            status = "effective"
        elif efficacy_pct >= 50:
            status = "reduced-efficacy"
        else:
            status = "poor-efficacy"

    results.append({
        "field_id": field_id,
        "pest_target": pest_target,
        "product": product,
        "moa_group": treatment.get("moa_group", "unknown"),
        "treatment_type": treatment.get("treatment_type", "unknown"),
        "applied_date": applied_date_str,
        "pre_count_per_m2": pre_count,
        "pre_scout_date": pre_date.isoformat() if pre_date else None,
        "post_count_per_m2": post_count,
        "post_scout_date": post_date.isoformat() if post_date else None,
        "efficacy_pct": efficacy_pct,
        "expected_efficacy_pct": expected_efficacy,
        "status": status,
    })

out_file = f"data/effectiveness/{today.isoformat()}.json"
with open(out_file, "w") as f:
    json.dump(results, f, indent=2)

print(f"[effectiveness] Wrote {len(results)} treatment evaluations to {out_file}")
PYEOF

echo "[effectiveness] Collection complete"
exit 0
