#!/usr/bin/env bash
# Fetch a finished bot's transcript JSON.
# Usage: fetch_transcript.sh <bot_id>
# Errors out if the transcript isn't ready yet.
set -euo pipefail

: "${RECALL_API_KEY:?set RECALL_API_KEY}"
RECALL_BASE_URL="${RECALL_BASE_URL:-https://us-west-2.recall.ai}"

bot_id="${1:?usage: fetch_transcript.sh <bot_id>}"

bot=$(curl -sS -f "$RECALL_BASE_URL/api/v1/bot/$bot_id/" \
  -H "Authorization: Token $RECALL_API_KEY")

url=$(echo "$bot" | jq -r '.recordings[0].media_shortcuts.transcript.data.download_url // empty')

if [ -z "$url" ]; then
  status=$(echo "$bot" | jq -r '.status_changes[-1].code // "unknown"')
  echo "transcript not ready (last status: $status)" >&2
  exit 1
fi

curl -sS -f "$url"
