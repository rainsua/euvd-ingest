#!/bin/bash

# ── Dependencies check ────────────────────────────────────────────────────────
for cmd in curl jq python3; do
    if ! command -v "$cmd" &>/dev/null; then
        echo "ERROR: required dependency '$cmd' is not installed. Aborting." >&2
        exit 1
    fi
done

BASE_URL="https://euvdservices.enisa.europa.eu/api"
USER_AGENT="Mozilla/5.0 (X11; Linux x86_64; rv:128.0) Gecko/20100101 Firefox/128.0"

# ── Prompt: query mode ────────────────────────────────────────────────────────
echo "Query mode:"
select MODE in \
    "Latest 100 vulnerabilities" \
    "Latest critical vulnerabilities" \
    "Vendor search with date range"; do
    case $REPLY in
        1) MODE="latest";   break ;;
        2) MODE="critical"; break ;;
        3) MODE="vendor";   break ;;
        *) echo "Invalid selection. Please enter 1, 2, or 3." ;;
    esac
done

# ── Mode-specific prompts ─────────────────────────────────────────────────────
VENDOR=""
FROM_DATE=""
TO_DATE=""
ENCODED_VENDOR=""

if [[ "$MODE" == "vendor" ]]; then
    echo ""
    read -rp "Vendor / search term (e.g. Canonical, Microsoft): " VENDOR
    if [[ -z "$VENDOR" ]]; then
        echo "ERROR: Vendor name cannot be empty." >&2
        exit 1
    fi

    ENCODED_VENDOR=$(python3 -c \
        "import urllib.parse, sys; print(urllib.parse.quote_plus(sys.argv[1]))" \
        "$VENDOR")

    echo ""
    read -rp "From date (YYYY-MM-DD): " FROM_DATE
    read -rp "To date   (YYYY-MM-DD): " TO_DATE

    date_re='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
    if [[ ! "$FROM_DATE" =~ $date_re || ! "$TO_DATE" =~ $date_re ]]; then
        echo "ERROR: Dates must be in YYYY-MM-DD format." >&2
        exit 1
    fi
fi

# ── Prompt: output format ─────────────────────────────────────────────────────
echo ""
echo "Output format:"
select FORMAT in "Pretty (human-readable)" "Compact (minified)"; do
    case $REPLY in
        1) FORMAT="pretty";  break ;;
        2) FORMAT="compact"; break ;;
        *) echo "Invalid selection. Please enter 1 or 2." ;;
    esac
done

# ── Derive output filename ────────────────────────────────────────────────────
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
case "$MODE" in
    latest)   OUTPUT_FILE="euvd_latest_${TIMESTAMP}.json" ;;
    critical) OUTPUT_FILE="euvd_critical_${TIMESTAMP}.json" ;;
    vendor)
        SAFE_VENDOR=$(echo "$VENDOR" | tr '[:upper:]' '[:lower:]' | tr ' ' '_')
        OUTPUT_FILE="euvd_${SAFE_VENDOR}_${TIMESTAMP}.json"
        ;;
esac

# ── Shared curl helper ────────────────────────────────────────────────────────
do_request() {
    local url="$1"
    curl -s -w "\n%{http_code}" \
        -H "Accept: application/json" \
        -H "User-Agent: ${USER_AGENT}" \
        "$url"
}

check_response() {
    local body="$1" status="$2" context="$3"
    if [[ "$status" -lt 200 || "$status" -ge 300 ]]; then
        echo "ERROR: HTTP $status — $context" >&2
        echo "Response body: $body" >&2
        exit 1
    fi
    if ! echo "$body" | jq empty 2>/dev/null; then
        echo "ERROR: Non-JSON response — $context" >&2
        echo "Response body: $body" >&2
        exit 1
    fi
}

# ── Ingestion: single-shot bare-array endpoints ───────────────────────────────
# Both /lastvulnerabilities and /criticalvulnerabilities return a bare JSON
# array with no pagination — one call gets everything they expose.
ingest_single_shot() {
    local endpoint="$1" label="$2"
    local url="${BASE_URL}/${endpoint}?size=100"

    echo ""
    echo "Fetching ${label}..."

    local response body status
    response=$(do_request "$url")
    body=$(echo "$response" | head -n -1)
    status=$(echo "$response" | tail -n 1)

    check_response "$body" "$status" "$url"

    local count
    count=$(echo "$body" | jq 'length')
    echo "Fetched $count records."

    echo "$body" > "$OUTPUT_FILE"
}

# ── Ingestion: paginated vendor+date search ───────────────────────────────────
# /search returns {"items":[], "total":N} and supports text=, fromDate=, toDate=
ingest_vendor() {
    echo ""
    echo "Searching for '$VENDOR'  $FROM_DATE → $TO_DATE..."
    echo "[]" > "$OUTPUT_FILE"

    local page=0 total_fetched=0

    while true; do
        local query="text=${ENCODED_VENDOR}&fromDate=${FROM_DATE}&toDate=${TO_DATE}&page=${page}&size=100"
        local url="${BASE_URL}/search?${query}"

        local response body status
        response=$(do_request "$url")
        body=$(echo "$response" | head -n -1)
        status=$(echo "$response" | tail -n 1)

        check_response "$body" "$status" "page $page — $url"

        local count total
        count=$(echo "$body" | jq '.items | length')
        total=$(echo "$body" | jq '.total')

        if [[ -z "$count" || "$count" == "null" || "$count" == "0" ]]; then
            echo "No more records found."
            break
        fi

        echo "Page $page: $count records (API total: $total)."

        local tmp
        tmp=$(mktemp)
        jq -s '.[0] + .[1]' "$OUTPUT_FILE" <(echo "$body" | jq '.items') \
            > "$tmp" && mv "$tmp" "$OUTPUT_FILE"

        total_fetched=$((total_fetched + count))
        page=$((page + 1))
        sleep 1
    done

    echo "Ingestion complete. $total_fetched records written."
}

# ── Dispatch ──────────────────────────────────────────────────────────────────
case "$MODE" in
    latest)   ingest_single_shot "lastvulnerabilities"     "latest 100 vulnerabilities" ;;
    critical) ingest_single_shot "criticalvulnerabilities" "latest critical vulnerabilities" ;;
    vendor)   ingest_vendor ;;
esac

# ── Post-ingestion formatting ─────────────────────────────────────────────────
TMP=$(mktemp)
if [[ "$FORMAT" == "pretty" ]]; then
    jq '.'    "$OUTPUT_FILE" > "$TMP" && mv "$TMP" "$OUTPUT_FILE"
else
    jq -c '.' "$OUTPUT_FILE" > "$TMP" && mv "$TMP" "$OUTPUT_FILE"
fi

FINAL_COUNT=$(jq 'length' "$OUTPUT_FILE")
echo ""
echo "Done. $FINAL_COUNT records written to '$OUTPUT_FILE' (${FORMAT})."