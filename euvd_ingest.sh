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
    read -rp "From date (YYYY-MM-DD, oldest boundary): " FROM_DATE
    read -rp "To date   (YYYY-MM-DD, most recent boundary): " TO_DATE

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

ingest_single_shot() {
    local endpoint="$1" label="$2"
    echo ""
    echo "Fetching ${label}..."
    echo "[]" > "$OUTPUT_FILE"

    local page=0 total_fetched=0

    while true; do
        local url="${BASE_URL}/${endpoint}?page=${page}&size=100"
        local response body status

        response=$(do_request "$url")
        body=$(echo "$response" | head -n -1)
        status=$(echo "$response" | tail -n 1)

        check_response "$body" "$status" "$url"

        local count
        count=$(echo "$body" | jq 'length')

        if [[ -z "$count" || "$count" == "null" || "$count" == "0" ]]; then
            echo "No more records found."
            break
        fi

        echo "Page $page: $count records."

        local tmp
        tmp=$(mktemp)
        jq -s '.[0] + .[1]' "$OUTPUT_FILE" <(echo "$body") \
            > "$tmp" && mv "$tmp" "$OUTPUT_FILE"

        total_fetched=$((total_fetched + count))
        page=$((page + 1))
        sleep 1
    done

    echo "Ingestion complete. $total_fetched total records written."
}
# ── Ingestion: vendor + date range ───────────────────────────────────────────
# Probes /search with text= once. If the API returns zero items it is treated
# as a broken endpoint and the script exits rather than writing an empty file.
ingest_vendor() {
    echo ""
    echo "Probing /search endpoint for '$VENDOR' ($FROM_DATE → $TO_DATE)..."

    local probe_query="text=${ENCODED_VENDOR}&fromDate=${FROM_DATE}&toDate=${TO_DATE}&page=0&size=5"
    local probe_url="${BASE_URL}/search?${probe_query}"
    local response body status

    response=$(do_request "$probe_url")
    body=$(echo "$response" | head -n -1)
    status=$(echo "$response" | tail -n 1)

    check_response "$body" "$status" "probe — $probe_url"

    local probe_count probe_total
    probe_count=$(echo "$body" | jq '.items | length')
    probe_total=$(echo "$body" | jq '.total')

    # Treat null/0 as a dead endpoint rather than "genuinely no results",
    # since all our prior attempts with valid vendors returned zero.
    if [[ -z "$probe_count" || "$probe_count" == "null" || "$probe_count" == "0" ]]; then
        echo "" >&2
        echo "──────────────────────────────────────────────────────────" >&2
        echo "  VENDOR SEARCH UNAVAILABLE" >&2
        echo "──────────────────────────────────────────────────────────" >&2
        echo "  The /search endpoint returned zero results for '$VENDOR'." >&2
        echo "  This is consistent with the EUVD API's vendor/text filter" >&2
        echo "  being non-functional or WAF-blocked on ENISA's side." >&2
        echo "" >&2
        echo "  No output file was written." >&2
        echo "" >&2
        echo "  Alternatives:" >&2
        echo "    • Use 'Latest 100' or 'Latest critical' modes instead." >&2
        echo "    • Check https://euvd.enisa.europa.eu/apidoc for API changes." >&2
        echo "──────────────────────────────────────────────────────────" >&2
        exit 1
    fi

    # Probe succeeded — proceed with full paginated ingestion
    echo "Probe OK. API reports $probe_total total records. Starting full ingestion..."
    echo "[]" > "$OUTPUT_FILE"

    local page=0 total_fetched=0

    while true; do
        local query="text=${ENCODED_VENDOR}&fromDate=${FROM_DATE}&toDate=${TO_DATE}&page=${page}&size=100"
        local url="${BASE_URL}/search?${query}"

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