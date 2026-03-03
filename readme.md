# EUVD API Ingest Tool

Bash script to fetch vulnerability data from the ENISA EUVD API.

The European Union Agency for Cybersecurity (ENISA) maintains the [European Union Vulnerability Database (EUVD)](https://euvd.enisa.europa.eu/homepage). It is a publicly accessible vulnerability database, aggregating data from CVE, GitHub Advisory, EPSS scores and national CSIRT advisories.

The documentation of its [API](https://euvd.enisa.europa.eu/apidoc) states that its endpoints `/api/lastvulnerabilities`, and `/api/criticalvulnerabilities` respond with a maximum of 8 records (in testing responses had 4 records only). Endpoint `/api/search` responds with a maximum of 100 records. 

This script paginates through API responses writing to a JSON file. Upon completion it formats the JSON pretty or compact, as specified by the user.

## Prerequisites

### System Requirements

- A Unix-like shell environment; Linux, MacOS or WSL2 on Windows.
- Bash 4.0 or later.

### Required Dependencies

- `curl`- to make HTTP requests to the EUVD API.
- `jq`- to parse and format the JSON output.
- `python3`- to url-encode the vendor search term.

### Assumed Knowledge

- Familiarity running scripts `chmod +x` and executing from a terminal.
- Understanding of JSON structure.
- Familiarity with ISO 8601 date format (YYYY-MM-DD).

### Network Requirements

- Outbound HTTPS access to `euvdservices.enisa.europa.eu` on port 443.
- No authentication required.
- Requests must not originate from a User-Agent string identifiable as a known HTTP client library (The script handles this automatically, worth noting for anyone adapting the code).

## Installation

Make sure you meet prerequisites and clone the repo:
```
git clone https://github.com/rainsua/euvd-ingest.git
cd euvd-ingest
chmod +x euvd_ingest.sh
```

## Usage

Invoke `./euvd_ingest.sh` from any Unix-like terminal. 

### Options

1) Latest 100 vulnerabilities
2) Latest critical vulnerabilities
3) Vendor search with date range

### Output format

1) Pretty (Outputs a human-readable JSON)
2) Compact (Outputs a minified JSON)

**To stop the response, kill the script by typing `Ctrl+C` in the Unix-like terminal. The JSON persists.**

### Vendor search with date range

From date (YYYY-MM-DD, oldest boundary):

To date   (YYYY-MM-DD, most recent boundary): 

## Known Limitations

### Programmatic User-Agent strings trigger 403

The Azure WAF in front of the API blocks recognizable HTTP client libraries like curl's UA and Python's requests library. This doesn't appear to be documented. The script solves this by sending a Firefox User-Agent string.

```mermaid
flowchart TD
    A[Script initialises] --> B[Set User-Agent to Firefox UA string]
    B --> C[Make API request]
    C --> D{Azure WAF inspects UA}
    D -- Recognisable client library --> E[WAF returns HTTP 403]
    D -- Browser-like UA --> F[Request reaches ENISA API]
    F --> G[API returns response]
    E --> H[Script exits with error]
```

### Response envelope differs between endpoints

`/api/lastvulnerabilities` and `/api/criticalvulnerabilities` return a bare JSON array. `/api/search` returns a wrapped object `{"items":[], "total":N}`. This is undocumented and requires separate handling in code. The diagrams below illustrate how each is handled.

```mermaid
flowchart TD
    A[Start ingestion] --> B[Single API call]
    B --> C{HTTP 200?}
    C -- No --> D[Exit with error]
    C -- Yes --> E[Write bare array to output file]
    E --> F[Apply pretty or compact formatting]
    F --> G[Write output file]
```
```mermaid
flowchart TD
    A[Call /api/search] --> B[API returns envelope object]
    B --> C{Parse response}
    C --> D[Extract .items array]
    C --> E[Extract .total count]
    D --> F[Append items to temp file]
    E --> G{More pages?\nfetched < total}
    G -- Yes --> H[Increment page counter]
    H --> I[Fetch next page]
    I --> B
    G -- No --> J[Merge all pages into single JSON array]
    J --> K[Apply pretty or compact formatting]
    K --> L[Write output file]
```

