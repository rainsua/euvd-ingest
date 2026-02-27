#!/bin/bash

VENDOR="Canonical"
PAGE=1
SIZE=100
HAS_MORE=true
OUTPUT_FILE="euvd_vulnerabilities.json"
ENCODED_VENDOR=$(python3 -c "import urllib.parse, sys; print(urllib.parse.quote(sys.argv[1]))" "$VENDOR")

echo "[]" > "$OUTPUT_FILE"
echo "Starting EUVD vulnerability ingestion for vendor: $VENDOR..."

while [ "$HAS_MORE" = true ]; do

    HTTP_RESPONSE=$(curl -s -w "\n%{http_code}" \
        "https://euvdservices.enisa.europa.eu/api/enisavulnerability?vendor=${ENCODED_VENDOR}&page=${PAGE}&size=${SIZE}")

    HTTP_BODY=$(echo "$HTTP_RESPONSE" | head -n -1)
    HTTP_STATUS=$(echo "$HTTP_RESPONSE" | tail -n 1)

    if [[ "$HTTP_STATUS" -lt 200 || "$HTTP_STATUS" -ge 300 ]]; then
        echo "ERROR: Received HTTP $HTTP_STATUS on page $PAGE. Aborting." >&2
        exit 1
    fi

    RECORD_COUNT=$(echo "$HTTP_BODY" | jq 'if type == "array" then length else 0 end' 2>/dev/null)

    if [[ -z "$RECORD_COUNT" || "$RECORD_COUNT" == "null" || "$RECORD_COUNT" == "0" ]]; then
        echo "Ingestion complete. No more records found."
        HAS_MORE=false
    else
        echo "Fetched $RECORD_COUNT records from page $PAGE."

        TMP=$(mktemp)
        jq -s '.[0] + .[1]' "$OUTPUT_FILE" <(echo "$HTTP_BODY") > "$TMP" && mv "$TMP" "$OUTPUT_FILE"

        ((PAGE++))
        sleep 1
    fi
done

# ── Post-ingestion formatting ─────────────────────────────────────────────────

echo ""
echo "Select output format:"
select FORMAT in "Pretty (human-readable)" "Compact (minified)"; do
    case $REPLY in
        1)
            TMP=$(mktemp)
            jq '.' "$OUTPUT_FILE" > "$TMP" && mv "$TMP" "$OUTPUT_FILE"
            echo "Output written as pretty JSON to $OUTPUT_FILE"
            break
            ;;
        2)
            TMP=$(mktemp)
            jq -c '.' "$OUTPUT_FILE" > "$TMP" && mv "$TMP" "$OUTPUT_FILE"
            echo "Output written as compact JSON to $OUTPUT_FILE"
            break
            ;;
        *)
            echo "Invalid selection. Please enter 1 or 2."
            ;;
    esac
done
