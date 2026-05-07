# Setting up Recall.ai

The shruti skill needs a Recall.ai API key. Recall is the third-party service that provides the meeting bot — they handle joining Zoom/Meet/Teams, recording, and transcription.

## 1. Get the key

1. Sign up at https://www.recall.ai
2. Open the dashboard. Note the URL — your **region** is in the subdomain:
   - `us-west-2.recall.ai` (default)
   - `us-east-1.recall.ai`
   - `eu-central-1.recall.ai`
3. Go to **API Keys** in the dashboard, create a key, copy it.

## 2. Tell your agent

Set two environment variables wherever the agent runs:

```
RECALL_API_KEY=<your key>
RECALL_BASE_URL=https://us-west-2.recall.ai   # or your region
```

How you set these depends on your host agent:

- **Hermes**: add to your secrets store / agent config
- **OpenClaw**: add to the workspace `.env`
- **Claude Code**: add to `~/.claude/.env` or per-project `.env`

## 3. Transcription provider

The skill defaults to **`meeting_captions`**, which:
- Is **free** (uses Google Meet's built-in captions)
- Works for **Google Meet only**
- Can return the entire meeting as a single utterance — the skill handles this by sentence-splitting before classification

For **Zoom** or **Teams**, captions aren't always available, so you need a paid transcription provider:

1. In the Recall dashboard, go to **Transcription** and connect a provider (Deepgram is the most common; AssemblyAI also works).
2. Edit the body in `scripts/schedule_bot.sh` (or in `SKILL.md` Phase 1) to use:
   ```json
   "provider": { "deepgram_streaming": {} }
   ```
   instead of `meeting_captions`.

Recall bills you for bot-minutes; the transcription provider bills you per minute of audio. Check both before turning shruti loose on a heavy calendar.

## 4. Verify

```bash
export RECALL_API_KEY=...
export RECALL_BASE_URL=https://us-west-2.recall.ai
curl -sS "$RECALL_BASE_URL/api/v1/bot/" \
  -H "Authorization: Token $RECALL_API_KEY" | jq '.results | length'
```

Should print `0` (or however many bots you have). Anything else (especially `401`) means the key or region is wrong.
