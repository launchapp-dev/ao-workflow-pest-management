# Pest Management Pipeline — Agent Context

This is an integrated pest management (IPM) workflow system. Agents should understand the
core IPM philosophy: **prevention first, biological controls second, chemical controls last**.

## IPM Hierarchy (ALWAYS follow this order)

1. **Cultural controls** — crop rotation, planting timing, trap crops, resistant varieties
2. **Biological controls** — beneficial insects, Bt (Bacillus thuringiensis), biopesticides
3. **Chemical controls** — only when EIL is exceeded AND biologicals are too slow/insufficient

Never recommend chemicals when biological options would work within the pest's economic window.

## Key Concepts

**Economic Injury Level (EIL)**: The pest density at which crop damage equals the cost of treatment.
**Action Threshold**: The density at which you MUST act to prevent reaching EIL (usually 50-75% of EIL).
**Degree-Days (DD)**: Accumulated heat units above a base temperature — used to predict pest development timing, not calendar dates.
**Mode of Action (MOA) group**: IRAC classification for insecticide resistance management. Never use the same MOA group more than 2 consecutive times.

## Data Locations

| Data | Location |
|---|---|
| Raw incoming scouting files | `data/incoming/` |
| Normalized scouting by date/field | `data/scouting/{date}/{field_id}.json` |
| Current field pest status | `data/field-status.json` |
| Pest identification reports | `data/pest-status/{date}.json` |
| Threshold analysis results | `data/analysis/{field_id}-{date}.json` |
| Cached weather forecast | `data/weather/forecast.json` |
| Treatment prescriptions | `data/treatments/prescriptions/{field_id}-{date}.json` |
| Treatment application history | `data/treatments/history.json` |
| Treatment effectiveness | `data/effectiveness/{date}.json` |
| Daily scouting summaries | `output/scouting-summary-{date}.md` |
| Active prescriptions | `output/active-prescriptions.md` |
| Season reports | `output/reports/season-{year}.md` |

## Config Files

| File | Contents |
|---|---|
| `config/fields.yaml` | Field definitions — acres, crop, GPS, rotation history |
| `config/pest-library.yaml` | Pest species reference — life stages, EIL, natural enemies |
| `config/thresholds.yaml` | Economic thresholds per pest-crop combination |
| `config/treatments.yaml` | Treatment options with rates, REI, PHI, MOA groups |
| `config/sampling-protocols.yaml` | Scouting methods, sample sizes, timing |
| `config/weather-stations.yaml` | Open-Meteo API coordinates and spray criteria |

## Weather API

Open-Meteo is free — no API key required. Use these coordinates for the farm:
- Latitude: 41.8781, Longitude: -87.6298, Timezone: America/Chicago

Sample API call:
```
https://api.open-meteo.com/v1/forecast?latitude=41.8781&longitude=-87.6298&daily=temperature_2m_max,temperature_2m_min,precipitation_sum,wind_speed_10m_max&temperature_unit=fahrenheit&timezone=America%2FChicago&forecast_days=7
```

## Degree-Day Calculator

```bash
# Calculate corn earworm degree-days (base 55F)
python3 scripts/degree_days.py 55 < data/weather/forecast.json

# With a specific start date
python3 scripts/degree_days.py 55 2026-04-01 < data/weather/forecast.json
```

## Emergency Spray Protocol

For pest densities >200% of EIL or rapid doubling events:
1. Create a GitHub issue titled: `EMERGENCY SPRAY AUTH - {field_id} - {date}`
2. Include: current density, EIL percentage, crop stage, projected damage, proposed treatment
3. Document that emergency spray was flagged in the treatment history

## Resistance Management Rules

- Check `config/treatments.yaml` resistance_management section before prescribing chemicals
- Track MOA groups in `data/treatments/history.json` — no same group more than 2x consecutive
- If a product's observed efficacy drops >30% from baseline, flag in the effectiveness report
- Known resistance issues are documented in `config/treatments.yaml` → resistance_management

## Spray Window Criteria (from config/weather-stations.yaml)

- Wind: max 15 mph, gusts max 20 mph
- Temperature: 50-90°F
- No rain within 4 hours post-application
- Avoid early morning and late evening (temperature inversion risk)
