#!/usr/bin/env bash
# Schedule a Recall.ai bot to join a meeting.
# Usage: schedule_bot.sh <meeting_url> [<join_at_iso>]
# If join_at is omitted, the bot joins immediately.
# Prints the bot_id on success.
set -euo pipefail

: "${RECALL_API_KEY:?set RECALL_API_KEY}"
RECALL_BASE_URL="${RECALL_BASE_URL:-https://us-west-2.recall.ai}"

meeting_url="${1:?usage: schedule_bot.sh <meeting_url> [<join_at_iso>]}"
join_at="${2:-}"

body=$(jq -n \
  --arg url "$meeting_url" \
  --arg join_at "$join_at" \
  '{
    meeting_url: $url,
    bot_name: "shruti",
    recording_config: { transcript: { provider: { meeting_captions: {} } } }
  }
  + (if $join_at == "" then {} else { join_at: $join_at } end)')

curl -sS -f -X POST "$RECALL_BASE_URL/api/v1/bot/" \
  -H "Authorization: Token $RECALL_API_KEY" \
  -H "Content-Type: application/json" \
  -d "$body" \
| jq -r '.id'
