#!/bin/bash

# 1. Define the search parameters
VENDOR="Canonical"
PAGE=0
SIZE=100
HAS_MORE=true

echo "Starting EUVD vulnerability ingestion for vendor: $VENDOR..."

# 2. Initiate the pagination loop
while [ "$HAS_MORE" = true ]; do
    
    # 3. Execute the API call
    RESPONSE=$(curl -s -X GET "https://euvdservices.enisa.europa.eu/api/lastvulnerabilities?vendor=$VENDOR&page=$PAGE&size=$SIZE")
    
    # 4. Parse the JSON to check if records exist
    RECORD_COUNT=$(echo "$RESPONSE" | jq 'length')
    
    # 5. Evaluate the loop condition
    # We check if it's empty (-z), if it's the string "null", or if it's "0"
    if [[ -z "$RECORD_COUNT" || "$RECORD_COUNT" == "null" || "$RECORD_COUNT" == "0" ]]; then
        echo "Ingestion complete. No more records found."
        HAS_MORE=false
    else
        echo "Successfully fetched $RECORD_COUNT records from Page $PAGE."
        
        # Save output (Appends to a JSON file)
        echo "$RESPONSE" >> euvd_vulnerabilities.json
        
        # Increment the page number to fetch the next batch
        ((PAGE++))
        
        # Polite throttling to avoid hitting API rate limits
        sleep 1
    fi
done
