# Pest Management Pipeline — Build Plan

## Overview

Integrated pest management (IPM) pipeline — ingest field scouting reports (CSV/JSON),
identify pest species against a reference database, evaluate pest pressure against
economic thresholds, pull weather forecasts via fetch MCP for pest development models,
select optimal treatment strategies (cultural, biological, chemical), generate application
prescriptions with buffer zones and re-entry intervals, track treatment effectiveness
over time, and produce field-level IPM reports and seasonal summaries.

All operations use real, existing tools: `python3` via command phases for threshold
calculations, degree-day accumulation, and application rate math; `jq` for scouting
data extraction; filesystem MCP for all data persistence; fetch MCP for weather data
from Open-Meteo API (free, no key required); sequential-thinking MCP for complex
treatment selection reasoning; and GitHub MCP for emergency spray authorization issues.

---

## Agents (5)

| Agent | Model | Role |
|---|---|---|
| **scout-ingester** | claude-haiku-4-5 | Fast data ingest — validates incoming scouting report CSV/JSON, normalizes pest counts per unit area, flags incomplete surveys, writes to data store |
| **pest-identifier** | claude-sonnet-4-6 | Identifies pest species from scouting descriptions and count patterns — cross-references pest library, determines life stage, assesses population trajectory |
| **threshold-evaluator** | claude-sonnet-4-6 | Evaluates pest pressure against economic injury levels (EIL) and action thresholds — incorporates weather-driven pest development models (degree-days), determines intervention urgency |
| **treatment-selector** | claude-sonnet-4-6 | Selects IPM-appropriate treatment strategy — prioritizes cultural/biological controls, escalates to chemical only when thresholds exceeded, generates application prescriptions with rates, timing, buffer zones, and REI |
| **ipm-reporter** | claude-sonnet-4-6 | Produces field scouting summaries, treatment logs, effectiveness tracking, and seasonal IPM compliance reports |

### MCP Servers Used by Agents

- **filesystem** — all agents read/write JSON data files, reports, config, and prescriptions
- **fetch** (@modelcontextprotocol/server-fetch) — threshold-evaluator fetches weather data from Open-Meteo API for degree-day calculations and spray window assessment
- **github** (gh-cli-mcp) — treatment-selector creates GitHub issues for emergency spray authorizations; ipm-reporter files outbreak alerts
- **sequential-thinking** — threshold-evaluator uses for multi-factor threshold analysis; treatment-selector uses for complex treatment selection reasoning (resistance management, rotation planning)

---

## Workflows (3)

### 1. `scouting-check` (primary — scheduled daily at 7am during growing season)

Core IPM loop: ingest scouting data -> identify pests -> evaluate thresholds -> select treatment -> generate prescription.

**Phases:**

1. **ingest-scouting** (command)
   - Script: `scripts/ingest-scouting.sh`
   - Reads raw scouting files from `data/incoming/` (CSV or JSON)
   - For each file, runs `python3 scripts/normalize_scouting.py`:
     - Validates schema (field_id, scout_date, location_gps, pest_observed, count, unit_area, crop_stage, notes required)
     - Normalizes counts to per-square-meter basis
     - Calculates pest density per trap or per plant depending on sampling method
     - Flags incomplete surveys (< minimum sample points for field size)
     - Assigns confidence score per observation (high/medium/low based on sample size and method)
   - Writes normalized data to `data/scouting/{date}/{field_id}.json`
   - Moves processed files to `data/incoming/processed/`
   - Each entry: `{field_id, scout_date, location, observations: [{pest_name, count_per_m2, life_stage, sampling_method, confidence}], crop_stage, weather_conditions}`
   - Timeout: 120 seconds
   - Exit 0 always (parse errors logged to `data/errors/ingest-{timestamp}.log`)

2. **identify-pests** (agent: pest-identifier)
   - Reads latest scouting data from `data/scouting/`
   - Reads pest reference library from `config/pest-library.yaml`
   - For each observation:
     - Matches pest description to species in reference library
     - Determines life stage (egg/larva/nymph/pupa/adult) from description and size
     - Assesses population trajectory (increasing/stable/declining) from last 3 scouting reports
     - Identifies beneficial insects present (natural enemies) from scouting notes
   - Writes identified pest report to `data/pest-status/{date}.json`
   - Updates `data/field-status.json` with current per-field pest inventory
   - Decision contract: `{verdict: "no-pests" | "below-threshold" | "approaching-threshold" | "above-threshold" | "emergency", field_count, pest_species, reasoning}`

3. **evaluate-thresholds** (agent: threshold-evaluator)
   - Only runs when verdict is "approaching-threshold", "above-threshold", or "emergency"
   - Reads `data/field-status.json` and pest status history
   - Reads economic thresholds from `config/thresholds.yaml`
   - Fetches weather forecast via fetch MCP from Open-Meteo API:
     - 7-day temperature forecast for degree-day calculation
     - Precipitation forecast for spray window assessment
     - Wind speed forecast for drift risk evaluation
   - Runs `python3 scripts/degree_days.py` to calculate accumulated degree-days for pest development prediction
   - Uses sequential-thinking to evaluate:
     - Current pest density vs economic injury level (EIL)
     - Projected pest population growth using degree-day model
     - Natural enemy ratio (beneficial-to-pest ratio)
     - Crop growth stage vulnerability
     - Days until economic damage threshold crossed
   - Writes threshold analysis to `data/analysis/{field_id}-{date}.json`
   - Decision contract: `{verdict: "monitor" | "cultural-control" | "biological-control" | "chemical-treatment" | "emergency-spray", fields_affected, days_to_eil, reasoning}`

4. **select-treatment** (agent: treatment-selector)
   - Only runs when verdict is not "monitor"
   - Reads threshold analysis from `data/analysis/`
   - Reads treatment options from `config/treatments.yaml`
   - Reads application history from `data/treatments/history.json` (for resistance rotation)
   - Reads weather forecast (already fetched, cached in `data/weather/forecast.json`)
   - Uses sequential-thinking for treatment selection:
     - **Cultural controls** (crop rotation, trap crops, timing adjustments) — always considered first
     - **Biological controls** (beneficial insect releases, Bt, biopesticides) — preferred when feasible
     - **Chemical controls** — only when EIL exceeded and biologicals insufficient
     - **Resistance management**: checks IRAC/FRAC mode of action rotation, ensures no same-MOA consecutive applications
     - **Spray window**: identifies optimal application window from weather (no rain 4h, wind < 15mph, temp 60-85F)
   - Generates prescription: `{treatment_type, product, rate_per_acre, water_volume, application_method, buffer_zone_ft, rei_hours, phi_days, spray_window, notes}`
   - Writes prescription to `data/treatments/prescriptions/{field_id}-{date}.json`
   - Updates `data/treatments/history.json`
   - For emergency-spray: creates GitHub issue for authorization with full justification
   - Decision contract: `{verdict: "prescribed" | "defer" | "rework", treatment_type, reasoning}`

5. **generate-report** (agent: ipm-reporter)
   - Summarizes the scouting check results
   - Writes `output/scouting-summary-{date}.md`:
     - Field-by-field pest status
     - Threshold evaluations
     - Treatment decisions made
     - Upcoming re-scouting schedule
   - Updates `output/active-prescriptions.md` with any new prescriptions

**Routing:**
- `identify-pests` on verdict "no-pests" or "below-threshold" → skip to generate-report
- `identify-pests` on verdict "approaching-threshold" → evaluate-thresholds → select-treatment → generate-report
- `identify-pests` on verdict "above-threshold" or "emergency" → evaluate-thresholds → select-treatment → generate-report
- `evaluate-thresholds` on verdict "monitor" → skip select-treatment, go to generate-report
- `select-treatment` on verdict "rework" → re-run evaluate-thresholds with adjusted parameters
- `select-treatment` on verdict "defer" → generate-report (log deferral reason)
- Max rework attempts: 3

### 2. `effectiveness-review` (scheduled bi-weekly)

Tracks whether treatments are working and adjusts strategy.

**Phases:**

1. **collect-treatment-data** (command)
   - Script: `scripts/collect-effectiveness.sh`
   - Reads treatment history and post-treatment scouting data
   - For each treatment applied in the last 14 days:
     - Compares pre-treatment vs post-treatment pest counts
     - Calculates percent reduction per target pest
     - Flags treatments with < 50% efficacy
   - Writes `data/effectiveness/{date}.json`
   - Timeout: 120 seconds

2. **analyze-effectiveness** (agent: ipm-reporter)
   - Reads effectiveness data and treatment history
   - Evaluates:
     - Treatment success rate by product and pest species
     - Signs of resistance development (declining efficacy over time)
     - Natural enemy population recovery after chemical applications
     - Cost-effectiveness of biological vs chemical controls
   - Writes `output/reports/effectiveness-{date}.md`
   - Decision contract: `{verdict: "effective" | "declining" | "resistance-suspected", products_flagged, reasoning}`

3. **update-recommendations** (agent: treatment-selector)
   - Only runs when verdict is "declining" or "resistance-suspected"
   - Reviews mode-of-action rotation schedule
   - Updates `config/treatments.yaml` with adjusted recommendations
   - Creates GitHub issue if resistance confirmed for regional reporting

### 3. `seasonal-summary` (scheduled end of growing season — October 15)

Comprehensive IPM season report.

**Phases:**

1. **aggregate-season** (command)
   - Script: `scripts/aggregate-season.sh`
   - Reads all scouting, treatment, and effectiveness data for the season
   - Calculates:
     - Total pesticide applications by product class
     - Pesticide reduction vs conventional baseline
     - Treatment cost per acre
     - Crop loss prevented (estimated)
     - Beneficial insect population trends
   - Writes `data/summaries/season-{year}.json`
   - Timeout: 300 seconds

2. **generate-season-report** (agent: ipm-reporter)
   - Reads seasonal summary data
   - Produces `output/reports/season-{year}.md`:
     - **Executive summary**: IPM compliance score, total applications, cost savings
     - **Pest pressure timeline**: month-by-month pest activity by species
     - **Treatment log**: all interventions with type, product, outcome
     - **Resistance monitoring**: mode-of-action rotation compliance, efficacy trends
     - **Beneficial insect health**: natural enemy population over the season
     - **Economic analysis**: IPM cost vs conventional, crop protection ROI
     - **Next season recommendations**: cover crop suggestions, rotation adjustments, product changes

---

## Decision Contracts

### identify-pests verdict
```json
{
  "verdict": "no-pests | below-threshold | approaching-threshold | above-threshold | emergency",
  "field_count": 3,
  "pest_species": ["aphids", "corn-earworm"],
  "max_density_pct_of_eil": 85,
  "reasoning": "Aphid counts in field-3 at 82% of EIL with increasing trajectory over last 3 scouts"
}
```

### evaluate-thresholds verdict
```json
{
  "verdict": "monitor | cultural-control | biological-control | chemical-treatment | emergency-spray",
  "fields_affected": ["field-3", "field-7"],
  "days_to_eil": 4,
  "degree_days_accumulated": 1250,
  "spray_window": "2026-04-02 06:00-10:00",
  "reasoning": "Corn earworm at 90% EIL in field-3, degree-day model predicts next generation emergence in 5 days, window for Bt application tomorrow morning"
}
```

### select-treatment verdict
```json
{
  "verdict": "prescribed | defer | rework",
  "treatment_type": "biological-control",
  "product": "Bacillus thuringiensis var. kurstaki",
  "fields": ["field-3"],
  "reasoning": "Bt application optimal — pest in susceptible larval stage, beneficial population healthy, no rain forecast 48h"
}
```

### analyze-effectiveness verdict
```json
{
  "verdict": "effective | declining | resistance-suspected",
  "products_flagged": ["lambda-cyhalothrin"],
  "avg_efficacy_pct": 42,
  "reasoning": "Lambda-cyhalothrin efficacy dropped from 85% to 42% over 3 applications this season — possible Group 3A pyrethroid resistance in corn earworm population"
}
```

---

## Directory Layout

```
config/
├── fields.yaml             # Field definitions — acres, crop, planting date, GPS bounds
├── pest-library.yaml       # Pest species reference — ID, life stages, EIL, natural enemies
├── thresholds.yaml         # Economic thresholds per pest-crop combination
├── treatments.yaml         # Treatment options — cultural, biological, chemical with MOA groups
├── sampling-protocols.yaml # Scouting methods per pest (traps, plant counts, sweep nets)
└── weather-stations.yaml   # GPS coordinates for weather API queries

scripts/
├── ingest-scouting.sh      # Reads incoming CSV/JSON, normalizes via Python
├── normalize_scouting.py   # Python script for count normalization and validation
├── degree_days.py          # Degree-day accumulation calculator (base temps per pest)
├── collect-effectiveness.sh # Collects pre/post treatment scouting comparisons
└── aggregate-season.sh     # Season-long data aggregation

data/
├── incoming/               # Drop zone for raw scouting files (CSV/JSON)
│   └── processed/          # Processed files moved here
├── scouting/{date}/{field_id}.json      # Normalized scouting observations
├── pest-status/{date}.json              # Identified pest species per field
├── field-status.json                    # Current per-field pest inventory
├── analysis/{field_id}-{date}.json      # Threshold analysis reports
├── weather/
│   └── forecast.json                    # Cached weather forecast
├── treatments/
│   ├── prescriptions/{field_id}-{date}.json  # Treatment prescriptions
│   └── history.json                     # All treatments applied with outcomes
├── effectiveness/{date}.json            # Treatment effectiveness evaluations
├── errors/                              # Ingest error logs
└── summaries/
    └── season-{year}.json               # Season-level aggregated data

output/
├── scouting-summary-{date}.md           # Daily scouting check summary
├── active-prescriptions.md              # Currently active treatment prescriptions
└── reports/
    ├── effectiveness-{date}.md          # Bi-weekly effectiveness reviews
    └── season-{year}.md                 # End-of-season IPM report
```

---

## Config Files

### config/fields.yaml
```yaml
fields:
  - id: field-1
    name: "North Corn 40"
    crop: corn
    variety: "Pioneer P1185AM"
    acres: 40
    planting_date: "2026-04-15"
    gps_center: { lat: 41.8781, lon: -87.6298 }
    soil_type: silt-loam
    irrigation: center-pivot
    rotation_history: ["soybean-2025", "corn-2024", "soybean-2023"]

  - id: field-2
    name: "South Soybean 60"
    crop: soybean
    variety: "Asgrow AG36X6"
    acres: 60
    planting_date: "2026-05-01"
    gps_center: { lat: 41.8721, lon: -87.6248 }
    soil_type: clay-loam
    irrigation: dryland
    rotation_history: ["corn-2025", "soybean-2024", "corn-2023"]

  - id: field-3
    name: "West Corn 35"
    crop: corn
    variety: "DeKalb DKC64-69"
    acres: 35
    planting_date: "2026-04-20"
    gps_center: { lat: 41.8801, lon: -87.6358 }
    soil_type: loam
    irrigation: dryland
    rotation_history: ["corn-2025", "wheat-2024", "soybean-2023"]
```

### config/pest-library.yaml
```yaml
pests:
  - id: corn-earworm
    scientific_name: "Helicoverpa zea"
    crops: [corn, soybean, tomato]
    life_stages: [egg, larva-1, larva-2, larva-3, larva-4, larva-5, pupa, adult]
    eil:
      corn: { value: 1, unit: "larvae per ear", crop_stage: "R1-R3" }
    action_threshold_pct: 75  # treat at 75% of EIL
    degree_day_base_f: 55
    degree_day_emergence: 1500
    natural_enemies: [trichogramma-wasp, lacewing, lady-beetle]
    scouting_method: "ear-tip inspection, pheromone traps"

  - id: soybean-aphid
    scientific_name: "Aphis glycines"
    crops: [soybean]
    life_stages: [nymph, wingless-adult, winged-adult]
    eil:
      soybean: { value: 674, unit: "aphids per plant", crop_stage: "R1-R5" }
    action_threshold_pct: 37  # 250 aphids/plant = action threshold
    degree_day_base_f: 48
    natural_enemies: [asian-lady-beetle, syrphid-fly, parasitic-wasp]
    scouting_method: "whole-plant counts, 30 plants per field"

  - id: european-corn-borer
    scientific_name: "Ostrinia nubilalis"
    crops: [corn]
    life_stages: [egg-mass, larva-1, larva-2, larva-3, larva-4, larva-5, pupa, adult]
    eil:
      corn: { value: 1, unit: "borer per plant", crop_stage: "V8-VT" }
    action_threshold_pct: 50
    degree_day_base_f: 50
    degree_day_emergence: 450
    natural_enemies: [trichogramma-wasp, lady-beetle]
    scouting_method: "whorl inspection, blacklight traps"

  - id: western-corn-rootworm
    scientific_name: "Diabrotica virgifera"
    crops: [corn]
    life_stages: [egg, larva-1, larva-2, larva-3, pupa, adult]
    eil:
      corn: { value: 2, unit: "beetles per plant (silk stage)", crop_stage: "VT-R2" }
    action_threshold_pct: 50
    degree_day_base_f: 52
    natural_enemies: [ground-beetle, entomopathogenic-nematode]
    scouting_method: "sticky traps, plant counts at silk stage"
```

### config/thresholds.yaml
```yaml
# Economic injury levels and action thresholds by pest-crop combination
thresholds:
  corn-earworm:
    corn:
      eil: 1.0          # larvae per ear
      action_threshold: 0.75
      sampling_min: 20   # minimum ears inspected
      recheck_days: 3

  soybean-aphid:
    soybean:
      eil: 674           # aphids per plant
      action_threshold: 250
      sampling_min: 30   # minimum plants counted
      recheck_days: 5
      natural_enemy_ratio_safe: 0.02  # if >2% beneficials:aphids, hold off

  european-corn-borer:
    corn:
      eil: 1.0           # borers per plant
      action_threshold: 0.5
      sampling_min: 25
      recheck_days: 4

  western-corn-rootworm:
    corn:
      eil: 2.0           # beetles per plant at silk
      action_threshold: 1.0
      sampling_min: 10
      recheck_days: 7

# Severity escalation
severity:
  monitor: "< 50% of action threshold"
  approaching: "50-99% of action threshold"
  above: "100-200% of action threshold"
  emergency: "> 200% of action threshold OR rapid population doubling in < 3 days"
```

### config/treatments.yaml
```yaml
treatments:
  cultural:
    - id: crop-rotation
      description: "Rotate away from corn to break rootworm cycle"
      target_pests: [western-corn-rootworm]
      timing: "pre-season planning"
      cost_per_acre: 0
      effectiveness_pct: 85

    - id: trap-crop
      description: "Plant early-maturing corn border rows to attract earworm oviposition"
      target_pests: [corn-earworm]
      timing: "planting"
      cost_per_acre: 5
      effectiveness_pct: 40

    - id: delayed-planting
      description: "Delay planting 2 weeks to avoid peak corn borer flight"
      target_pests: [european-corn-borer]
      timing: "planting"
      cost_per_acre: 0
      effectiveness_pct: 30

  biological:
    - id: trichogramma-release
      description: "Release Trichogramma wasps for egg parasitism"
      target_pests: [corn-earworm, european-corn-borer]
      rate: "100,000 wasps per acre"
      application_method: release-cards
      timing: "at egg-lay detection"
      cost_per_acre: 18
      effectiveness_pct: 60
      rei_hours: 0

    - id: bt-spray
      description: "Bacillus thuringiensis var. kurstaki spray"
      target_pests: [corn-earworm, european-corn-borer]
      rate: "1 lb per acre"
      water_volume_gal: 20
      application_method: foliar-spray
      timing: "early larval stages (L1-L2)"
      cost_per_acre: 12
      effectiveness_pct: 70
      rei_hours: 4
      phi_days: 0
      moa_group: "11A"

  chemical:
    - id: lambda-cyhalothrin
      description: "Synthetic pyrethroid — broad spectrum"
      target_pests: [corn-earworm, european-corn-borer, soybean-aphid]
      rate: "3.2 oz per acre"
      water_volume_gal: 15
      application_method: foliar-spray
      cost_per_acre: 8
      effectiveness_pct: 90
      rei_hours: 24
      phi_days: 21
      moa_group: "3A"
      buffer_zone_ft: 25
      wind_max_mph: 10
      notes: "Toxic to beneficials — use only when biologicals insufficient"

    - id: chlorantraniliprole
      description: "Diamide insecticide — reduced risk, beneficial-friendly"
      target_pests: [corn-earworm, european-corn-borer]
      rate: "5 oz per acre"
      water_volume_gal: 15
      application_method: foliar-spray
      cost_per_acre: 22
      effectiveness_pct: 85
      rei_hours: 4
      phi_days: 14
      moa_group: "28"
      buffer_zone_ft: 0
      wind_max_mph: 15
      notes: "Preferred chemical option — low impact on beneficials"

    - id: imidacloprid-seed
      description: "Neonicotinoid seed treatment"
      target_pests: [soybean-aphid, western-corn-rootworm]
      rate: "seed treatment"
      application_method: seed-treatment
      cost_per_acre: 15
      effectiveness_pct: 75
      rei_hours: 12
      phi_days: 0
      moa_group: "4A"
      notes: "Apply at planting only — pollinator restrictions apply"

# Resistance management rules
resistance_management:
  max_consecutive_same_moa: 2
  rotation_required: true
  track_efficacy_decline: true
  resistance_flag_threshold_pct: 50  # flag if efficacy drops below 50%
```

### config/sampling-protocols.yaml
```yaml
protocols:
  corn-earworm:
    method: ear-tip-inspection
    sample_size: 20
    pattern: "5 locations x 4 consecutive plants"
    timing: "R1 silking through R3"
    frequency_days: 3
    record: "larvae count per ear, size class, feeding damage"

  soybean-aphid:
    method: whole-plant-count
    sample_size: 30
    pattern: "6 locations x 5 consecutive plants"
    timing: "V2 through R6"
    frequency_days: 5
    record: "total aphids per plant, winged vs wingless, natural enemy count"

  european-corn-borer:
    method: whorl-inspection
    sample_size: 25
    pattern: "5 locations x 5 consecutive plants"
    timing: "V8 through VT"
    frequency_days: 4
    record: "larvae per plant, shot-hole feeding, frass presence"

  western-corn-rootworm:
    method: sticky-trap
    sample_size: 4
    pattern: "1 trap per field quadrant"
    timing: "VT through R2 silk stage"
    frequency_days: 7
    record: "beetles per trap per day, sex ratio"
```

### config/weather-stations.yaml
```yaml
# Open-Meteo API coordinates — free, no API key required
# API: https://api.open-meteo.com/v1/forecast?latitude={lat}&longitude={lon}&daily=temperature_2m_max,temperature_2m_min,precipitation_sum,wind_speed_10m_max
stations:
  - id: farm-center
    lat: 41.8781
    lon: -87.6298
    fields: [field-1, field-2, field-3]
    timezone: "America/Chicago"
```

---

## Sample Data

### Incoming CSV (`data/incoming/scout-2026-04-01.csv`)
```csv
field_id,scout_date,location_lat,location_lon,pest_observed,count,unit_area_m2,crop_stage,life_stage,sampling_method,notes
field-1,2026-04-01,41.8785,-87.6302,corn-earworm,3,1,R1,larva-2,ear-tip,moderate feeding damage
field-1,2026-04-01,41.8778,-87.6295,corn-earworm,1,1,R1,larva-1,ear-tip,light damage
field-1,2026-04-01,41.8783,-87.6301,beneficial-lacewing,5,1,R1,adult,visual,active predation observed
field-2,2026-04-01,41.8725,-87.6252,soybean-aphid,180,1,R3,wingless-adult,whole-plant,clusters on underside of leaves
field-2,2026-04-01,41.8718,-87.6245,beneficial-lady-beetle,4,1,R3,adult,visual,feeding on aphid colonies
field-3,2026-04-01,41.8805,-87.6362,european-corn-borer,0,1,V10,none,whorl-inspection,no activity detected
```

### Incoming JSON (`data/incoming/scout-2026-04-01.json`)
```json
{
  "source": "field-scout-app",
  "scout_name": "J. Peterson",
  "date": "2026-04-01",
  "reports": [
    {
      "field_id": "field-1",
      "location": {"lat": 41.8785, "lon": -87.6302},
      "crop_stage": "R1",
      "observations": [
        {"pest": "corn-earworm", "count": 3, "unit_area_m2": 1, "life_stage": "larva-2", "method": "ear-tip", "notes": "moderate feeding damage"},
        {"pest": "beneficial-lacewing", "count": 5, "unit_area_m2": 1, "life_stage": "adult", "method": "visual", "notes": "active predation observed"}
      ]
    }
  ]
}
```

---

## Scripts

### scripts/normalize_scouting.py (key logic)
```python
"""Normalize scouting report data to standard format."""
import json, sys, csv
from datetime import datetime

# Reads CSV or JSON from stdin, validates, normalizes to per-m2 counts
# Outputs JSON array of normalized observations

REQUIRED_FIELDS_CSV = ["field_id", "scout_date", "pest_observed", "count", "unit_area_m2"]
REQUIRED_FIELDS_JSON = ["field_id", "observations"]

def normalize_csv(reader):
    records = []
    for row in reader:
        record = {
            "field_id": row["field_id"],
            "scout_date": row["scout_date"],
            "location": {"lat": float(row.get("location_lat", 0)), "lon": float(row.get("location_lon", 0))},
            "pest_name": row["pest_observed"],
            "count_per_m2": float(row["count"]) / float(row.get("unit_area_m2", 1)),
            "life_stage": row.get("life_stage", "unknown"),
            "sampling_method": row.get("sampling_method", "unknown"),
            "crop_stage": row.get("crop_stage", "unknown"),
            "confidence": "high" if float(row.get("unit_area_m2", 1)) >= 1 else "medium",
            "notes": row.get("notes", "")
        }
        records.append(record)
    return records

# ... JSON normalization similar
```

### scripts/degree_days.py (key logic)
```python
"""Calculate accumulated degree-days from weather data."""
import json, sys

def degree_days_single(tmax_f, tmin_f, base_f):
    """Simple sine-wave degree-day calculation."""
    avg = (tmax_f + tmin_f) / 2.0
    if avg <= base_f:
        return 0.0
    return avg - base_f

def accumulate(weather_data, base_temp_f, start_date):
    """Accumulate degree-days from start_date to present."""
    total = 0.0
    daily = []
    for day in weather_data:
        dd = degree_days_single(day["temp_max_f"], day["temp_min_f"], base_temp_f)
        total += dd
        daily.append({"date": day["date"], "dd": round(dd, 1), "cumulative": round(total, 1)})
    return {"total": round(total, 1), "daily": daily}

# Usage: reads weather JSON from stdin, base temp from argv
```

---

## MCP Server Declarations (for this example)

```yaml
mcp_servers:
  filesystem:
    command: npx
    args: ["-y", "@modelcontextprotocol/server-filesystem", "{{execution_cwd}}"]
  fetch:
    command: npx
    args: ["-y", "@modelcontextprotocol/server-fetch"]
  github:
    command: npx
    args: ["-y", "gh-cli-mcp"]
  sequential-thinking:
    command: npx
    args: ["-y", "@modelcontextprotocol/server-sequential-thinking"]
```

---

## Key Design Decisions

1. **Open-Meteo API** — free weather data, no API key required, perfect for degree-day calculations
2. **IPM hierarchy enforced** — cultural → biological → chemical, never skip straight to chemical
3. **Mode of action rotation** — prevents resistance development, tracked automatically
4. **Beneficial insect tracking** — natural enemy ratios factor into treatment decisions
5. **Degree-day models** — pest development prediction based on accumulated heat units, not calendar dates
6. **Economic thresholds** — treatments only applied when economically justified, not prophylactically
7. **Emergency spray authorization** — requires GitHub issue approval for unplanned chemical applications
