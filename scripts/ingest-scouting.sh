#!/usr/bin/env bash
# ingest-scouting.sh — Process incoming scouting files (CSV and JSON)
# Normalizes raw scouting data and writes to data/scouting/{date}/
# Always exits 0 — errors are logged, not fatal

set -euo pipefail

INCOMING_DIR="data/incoming"
PROCESSED_DIR="data/incoming/processed"
ERRORS_DIR="data/errors"
SCOUTING_DIR="data/scouting"
TODAY=$(date +%Y-%m-%d)
TIMESTAMP=$(date +%Y%m%d_%H%M%S)

mkdir -p "$PROCESSED_DIR" "$ERRORS_DIR" "$SCOUTING_DIR/$TODAY"

processed_count=0
error_count=0

process_file() {
    local file="$1"
    local basename
    basename=$(basename "$file")
    local ext="${basename##*.}"

    echo "[ingest] Processing: $basename"

    if [[ "$ext" == "csv" ]]; then
        if python3 scripts/normalize_scouting.py csv < "$file" > /tmp/normalized_$$.json 2>>"$ERRORS_DIR/ingest-$TIMESTAMP.log"; then
            # Group normalized records by field_id
            jq -r '.[].field_id' /tmp/normalized_$$.json | sort -u | while read -r field_id; do
                jq --arg fid "$field_id" '[.[] | select(.field_id == $fid)]' /tmp/normalized_$$.json \
                    > "$SCOUTING_DIR/$TODAY/${field_id}.json"
                echo "[ingest] Wrote $SCOUTING_DIR/$TODAY/${field_id}.json"
            done
            rm -f /tmp/normalized_$$.json
        else
            echo "[ingest] ERROR parsing $basename — see $ERRORS_DIR/ingest-$TIMESTAMP.log" >&2
            echo "$(date -Iseconds) ERROR: Failed to parse CSV: $basename" >> "$ERRORS_DIR/ingest-$TIMESTAMP.log"
            error_count=$((error_count + 1))
            return
        fi

    elif [[ "$ext" == "json" ]]; then
        if python3 scripts/normalize_scouting.py json < "$file" > /tmp/normalized_$$.json 2>>"$ERRORS_DIR/ingest-$TIMESTAMP.log"; then
            jq -r '.[].field_id' /tmp/normalized_$$.json | sort -u | while read -r field_id; do
                jq --arg fid "$field_id" '[.[] | select(.field_id == $fid)]' /tmp/normalized_$$.json \
                    > "$SCOUTING_DIR/$TODAY/${field_id}.json"
                echo "[ingest] Wrote $SCOUTING_DIR/$TODAY/${field_id}.json"
            done
            rm -f /tmp/normalized_$$.json
        else
            echo "[ingest] ERROR parsing $basename — see $ERRORS_DIR/ingest-$TIMESTAMP.log" >&2
            echo "$(date -Iseconds) ERROR: Failed to parse JSON: $basename" >> "$ERRORS_DIR/ingest-$TIMESTAMP.log"
            error_count=$((error_count + 1))
            return
        fi
    else
        echo "[ingest] Skipping unsupported file type: $basename"
        return
    fi

    mv "$file" "$PROCESSED_DIR/"
    echo "[ingest] Moved $basename to processed/"
    processed_count=$((processed_count + 1))
}

# Process all CSV and JSON files in incoming/
shopt -s nullglob
files=("$INCOMING_DIR"/*.csv "$INCOMING_DIR"/*.json)

if [[ ${#files[@]} -eq 0 ]]; then
    echo "[ingest] No files found in $INCOMING_DIR — nothing to process"
    exit 0
fi

for file in "${files[@]}"; do
    process_file "$file" || true
done

echo ""
echo "[ingest] Summary: $processed_count files processed, $error_count errors"
echo "[ingest] Scouting data written to $SCOUTING_DIR/$TODAY/"

exit 0
