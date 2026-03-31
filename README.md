# Pest Management Pipeline

Integrated pest management (IPM) pipeline that ingests field scouting reports, identifies pest species against an economic threshold database, fetches weather data to drive degree-day development models, selects treatments following the IPM hierarchy (cultural → biological → chemical), and generates field-level prescriptions and compliance reports.

## Workflow Diagram

```
                    DAILY SCOUTING CHECK (7am, Apr–Oct)
                    ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
                              │
                    ┌─────────▼──────────┐
                    │  ingest-scouting   │  command: normalize CSV/JSON
                    │  (bash + python3)  │  → data/scouting/{date}/
                    └─────────┬──────────┘
                              │
                    ┌─────────▼──────────┐
                    │  identify-pests    │  agent: pest-identifier
                    │  (haiku for scan)  │  cross-ref pest library
                    └────┬──────────┬───┘
                         │          │
           no-pests /    │          │  approaching /
           below-threshold│         │  above / emergency
                         │          │
                         │   ┌──────▼──────────────┐
                         │   │ evaluate-thresholds  │  agent: threshold-evaluator
                         │   │ degree-day models    │  fetch: Open-Meteo weather
                         │   │ + weather forecast   │  sequential-thinking
                         │   └──┬───────────────────┘
                         │      │           │
                         │   monitor        │ action needed
                         │      │    ┌──────▼──────────────┐
                         │      │    │  select-treatment    │  agent: treatment-selector
                         │      │    │  IPM hierarchy:      │  cultural→bio→chemical
                         │      │    │  MOA rotation check  │  gh-cli-mcp (emergency)
                         │      │    └──┬────────┬──────────┘
                         │      │       │        │
                         │      │  defer /   rework → evaluate-thresholds
                         │      │  prescribed     (max 3 attempts)
                         │      │       │
                    ┌────▼──────▼───────▼────┐
                    │     generate-report     │  agent: ipm-reporter
                    │  scouting-summary.md    │  daily field status
                    │  active-prescriptions   │  re-scouting schedule
                    └─────────────────────────┘


          BI-WEEKLY EFFECTIVENESS REVIEW (every 2 weeks, Apr–Oct)
          ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
          collect-treatment-data → analyze-effectiveness → update-recommendations
                                        │ effective                │ declining /
                                        ↓                          │ resistance-suspected
                                   generate-report                 ↓
                                                         update config + GH issue


          END-OF-SEASON SUMMARY (Oct 15)
          ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
          aggregate-season → generate-season-report
```

## Quick Start

```bash
cd examples/pest-management

# Drop scouting data files (CSV or JSON) into data/incoming/
cp /path/to/scout-2026-04-15.csv data/incoming/

# Start the daemon — workflows run automatically on schedule
ao daemon start --autonomous

# Or run a workflow manually
ao workflow run scouting-check

# Watch live progress
ao daemon stream --pretty

# Check today's scouting summary
cat output/scouting-summary-$(date +%Y-%m-%d).md

# Check active prescriptions
cat output/active-prescriptions.md
```

## Agents

| Agent | Model | Role |
|---|---|---|
| **scout-ingester** | claude-haiku-4-5 | Fast ingest and normalization of scouting CSV/JSON files |
| **pest-identifier** | claude-sonnet-4-6 | Species ID, life stage determination, population trajectory assessment |
| **threshold-evaluator** | claude-sonnet-4-6 | Degree-day models, weather analysis, economic threshold evaluation |
| **treatment-selector** | claude-sonnet-4-6 | IPM hierarchy treatment selection, resistance management, prescriptions |
| **ipm-reporter** | claude-sonnet-4-6 | Scouting summaries, effectiveness reports, seasonal compliance docs |

## AO Features Demonstrated

| Feature | Where Used |
|---|---|
| **Scheduled workflows** | Daily scouting (7am), bi-weekly effectiveness, Oct 15 seasonal summary |
| **Multi-agent pipeline** | 5 specialized agents across 3 workflows |
| **Decision contracts** | `identify-pests`, `evaluate-thresholds`, `select-treatment`, `analyze-effectiveness` |
| **Phase routing (non-linear)** | Skip to report on no-pests/below-threshold; skip select-treatment on monitor |
| **Rework loops** | `select-treatment` rework → `evaluate-thresholds` (max 3 attempts) |
| **Command phases** | bash + python3 for normalization, degree-day math, and aggregation |
| **Multiple models** | claude-haiku-4-5 for fast ingest; claude-sonnet-4-6 for analysis agents |
| **External API integration** | Open-Meteo weather API via fetch MCP (no key required) |
| **GitHub integration** | Emergency spray authorization issues via gh-cli-mcp |
| **Sequential-thinking MCP** | Multi-factor threshold analysis and treatment selection reasoning |

## Directory Structure

```
data/
├── incoming/               ← Drop scouting CSV/JSON files here
│   └── processed/          ← Processed files moved here automatically
├── scouting/{date}/        ← Normalized scouting data per field
├── pest-status/{date}.json ← Identified pest species report
├── field-status.json       ← Current per-field pest inventory
├── analysis/               ← Threshold evaluation reports
├── weather/forecast.json   ← Cached Open-Meteo forecast
├── treatments/
│   ├── prescriptions/      ← Treatment prescriptions per field
│   └── history.json        ← All applications with outcomes
├── effectiveness/          ← Pre/post treatment efficacy data
├── errors/                 ← Ingest error logs
└── summaries/              ← End-of-season aggregated data

output/
├── scouting-summary-{date}.md  ← Daily scouting check summaries
├── active-prescriptions.md     ← Currently active treatment prescriptions
└── reports/
    ├── effectiveness-{date}.md ← Bi-weekly effectiveness reviews
    └── season-{year}.md        ← End-of-season IPM compliance report

config/
├── fields.yaml             ← Field definitions (acres, crop, GPS)
├── pest-library.yaml       ← Pest species reference and EIL data
├── thresholds.yaml         ← Economic injury levels by pest-crop
├── treatments.yaml         ← Treatment options with MOA groups
├── sampling-protocols.yaml ← Scouting methods per pest
└── weather-stations.yaml   ← GPS coordinates for Open-Meteo API

scripts/
├── ingest-scouting.sh      ← Processes incoming scouting files
├── normalize_scouting.py   ← CSV/JSON normalization and validation
├── degree_days.py          ← Degree-day accumulation calculator
├── collect-effectiveness.sh← Pre/post treatment count comparison
└── aggregate-season.sh     ← Season-long data aggregation
```

## Scouting Data Format

**CSV** (`data/incoming/scout-YYYY-MM-DD.csv`):
```csv
field_id,scout_date,location_lat,location_lon,pest_observed,count,unit_area_m2,crop_stage,life_stage,sampling_method,notes
field-1,2026-04-01,41.8785,-87.6302,corn-earworm,3,1,R1,larva-2,ear-tip-inspection,moderate damage
```

**JSON** (`data/incoming/scout-YYYY-MM-DD.json`):
```json
{
  "date": "2026-04-01",
  "reports": [
    {
      "field_id": "field-1",
      "crop_stage": "R1",
      "observations": [
        {"pest": "corn-earworm", "count": 3, "unit_area_m2": 1, "life_stage": "larva-2"}
      ]
    }
  ]
}
```

## Requirements

| Requirement | Details |
|---|---|
| **API keys** | None — Open-Meteo weather API is free and keyless |
| **GitHub CLI** | `gh` must be authenticated (`gh auth login`) for emergency spray issues |
| **Python 3** | Required for normalization, degree-day, and aggregation scripts |
| **Node.js / npx** | Required for MCP servers (filesystem, fetch, gh-cli-mcp, sequential-thinking) |
| **AO daemon** | `ao daemon start --autonomous` |

## IPM Decision Flow

```
Pest detected
    ↓
Is density < 50% of action threshold?
    Yes → Monitor only (re-scout per protocol)
    No  →
        Is natural enemy ratio suppressing population?
            Yes → Withhold treatment, monitor more frequently
            No  →
                Is cultural control feasible?
                    Yes → Implement (crop rotation, trap crops, timing)
                Is biological control timing right?
                    Yes → Apply Bt or release Trichogramma wasps
                Has EIL been exceeded?
                    Yes → Targeted chemical application (check MOA rotation)
                Is density >200% of EIL?
                    Yes → EMERGENCY — GitHub issue for authorization
```
