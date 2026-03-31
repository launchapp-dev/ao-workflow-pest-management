#!/usr/bin/env python3
"""
degree_days.py — Calculate accumulated degree-days from Open-Meteo weather forecast JSON.

Usage:
    python3 degree_days.py <base_temp_f> [start_date] < weather_forecast.json

Arguments:
    base_temp_f   Base temperature in Fahrenheit (developmental threshold for the pest)
    start_date    Optional ISO date (YYYY-MM-DD) to start accumulating from; defaults to first day in data

The input JSON is the Open-Meteo API response with daily temperature fields:
    temperature_unit must be fahrenheit
    Required fields: daily.time, daily.temperature_2m_max, daily.temperature_2m_min

Outputs JSON to stdout:
    {
      "base_temp_f": 55,
      "total_degree_days": 312.5,
      "days_computed": 7,
      "daily": [
        {"date": "2026-04-01", "tmax_f": 72.1, "tmin_f": 51.3, "degree_days": 11.7, "cumulative": 11.7},
        ...
      ]
    }

Degree-day calculation method: Simple averaging (avg temp - base temp)
For more accurate results, use sine-wave method with extreme temperature correction.
"""

import sys
import json
from datetime import date


def celsius_to_fahrenheit(c: float) -> float:
    return c * 9 / 5 + 32


def degree_days_simple(tmax_f: float, tmin_f: float, base_f: float) -> float:
    """Simple averaging method: DD = max(0, ((tmax + tmin) / 2) - base)"""
    avg = (tmax_f + tmin_f) / 2.0
    return max(0.0, avg - base_f)


def degree_days_sine(tmax_f: float, tmin_f: float, base_f: float) -> float:
    """Single sine-wave method with upper threshold correction (no upper threshold here).
    More accurate than simple average for temperatures near the base.
    """
    if tmax_f <= base_f:
        return 0.0
    if tmin_f >= base_f:
        return (tmax_f + tmin_f) / 2.0 - base_f

    # Partial day above threshold
    amplitude = (tmax_f - tmin_f) / 2.0
    if amplitude == 0:
        return 0.0
    theta = (base_f - (tmax_f + tmin_f) / 2.0) / amplitude
    theta = max(-1.0, min(1.0, theta))
    import math
    alpha = math.asin(theta)
    dd = (1 / (2 * math.pi)) * (
        ((tmax_f + tmin_f) / 2.0 - base_f) * (math.pi / 2.0 - alpha)
        + amplitude * math.cos(alpha)
    )
    return max(0.0, dd)


def main():
    if len(sys.argv) < 2:
        print("Usage: degree_days.py <base_temp_f> [start_date] < weather.json", file=sys.stderr)
        sys.exit(1)

    try:
        base_f = float(sys.argv[1])
    except ValueError:
        print(f"Error: base_temp_f must be a number, got '{sys.argv[1]}'", file=sys.stderr)
        sys.exit(1)

    start_date_str = sys.argv[2] if len(sys.argv) > 2 else None

    try:
        weather = json.load(sys.stdin)
    except json.JSONDecodeError as e:
        print(f"Error parsing weather JSON: {e}", file=sys.stderr)
        sys.exit(1)

    # Extract daily data from Open-Meteo response
    daily = weather.get("daily", {})
    times = daily.get("time", [])
    tmax_list = daily.get("temperature_2m_max", [])
    tmin_list = daily.get("temperature_2m_min", [])

    if not times or not tmax_list or not tmin_list:
        print("Error: weather JSON missing required daily.time/temperature_2m_max/temperature_2m_min", file=sys.stderr)
        sys.exit(1)

    # Convert celsius to fahrenheit if needed (Open-Meteo returns F when temperature_unit=fahrenheit)
    # Detect units: if all values < 50, assume Celsius and convert
    if all(t < 50 for t in tmax_list if t is not None):
        tmax_list = [celsius_to_fahrenheit(t) if t is not None else None for t in tmax_list]
        tmin_list = [celsius_to_fahrenheit(t) if t is not None else None for t in tmin_list]

    cumulative = 0.0
    daily_results = []

    for dt_str, tmax, tmin in zip(times, tmax_list, tmin_list):
        if tmax is None or tmin is None:
            continue

        if start_date_str and dt_str < start_date_str:
            continue

        dd = degree_days_sine(float(tmax), float(tmin), base_f)
        cumulative += dd
        daily_results.append({
            "date": dt_str,
            "tmax_f": round(float(tmax), 1),
            "tmin_f": round(float(tmin), 1),
            "degree_days": round(dd, 2),
            "cumulative": round(cumulative, 2),
        })

    result = {
        "base_temp_f": base_f,
        "total_degree_days": round(cumulative, 2),
        "days_computed": len(daily_results),
        "start_date": start_date_str or (times[0] if times else None),
        "daily": daily_results,
    }

    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
