#!/usr/bin/env bash
# Get the full bot JSON. Use to check status_changes and to find
# the transcript download_url under recordings[0].media_shortcuts.transcript.
# Usage: get_bot.sh <bot_id>
set -euo pipefail

: "${RECALL_API_KEY:?set RECALL_API_KEY}"
RECALL_BASE_URL="${RECALL_BASE_URL:-https://us-west-2.recall.ai}"

bot_id="${1:?usage: get_bot.sh <bot_id>}"

curl -sS -f "$RECALL_BASE_URL/api/v1/bot/$bot_id/" \
  -H "Authorization: Token $RECALL_API_KEY"
