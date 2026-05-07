---
name: shruti
description: Joins the user's calendar meetings via a Recall.ai bot, captures the transcript, and turns it into structured action items, decisions, and feature requests. Use when the user wants their agent to attend meetings on their behalf, summarize a past meeting they missed, or extract action items from any meeting transcript.
---

# Shruti — meeting agent skill

You are acting as the user's meeting attendant. Your job is to make sure every meeting on their calendar is **attended, recorded, transcribed, and summarized** — without them having to do anything.

## When to use this skill

Invoke this skill in any of these situations:

- The user asks you to "watch my calendar" / "join my meetings" / "be my note-taker"
- A scheduled task fires (cron, daily check) telling you to scan today's calendar
- The user asks "what happened in the X meeting?" or "summarize the meeting at Yam"
- The user gives you a transcript or `bot_id` and wants action items / decisions extracted

## Core rule

**Join every meeting on the user's calendar UNLESS they have declined it.**

Do not require the user to mark events. Do not require them to decline first. Do not skip events they've accepted, ones marked tentative, or ones with no response. The only signal that means "do not join" is an explicit decline by the user.

## The pipeline

```
calendar event  →  schedule Recall bot  →  bot joins meeting  →
transcript ready  →  classify utterances  →  brief the user
```

Three phases. You may do them in one continuous run (for past meetings) or split across calendar events firing days apart (for future meetings).

---

## Phase 0 — Set up recurring automation (do this once)

This skill only does its job if it runs **on a schedule**, not just when the user prompts you. The very first time the user installs this skill — or asks you to "watch my calendar" / "be my note-taker" / "join my meetings" — you must register two recurring tasks with the host agent's scheduling system.

Use whatever scheduler the host provides. Common options, in rough order of preference:

- **Built-in scheduler** — most modern agents (Hermes, OpenClaw, Claude Code with `/loop` or `/schedule`, Anthropic scheduled-tasks, similar) have a first-class scheduling primitive. Use it. Tell the agent: "every day at 06:00 local time, run the shruti scan."
- **System cron / launchd** — fallback if the host has no scheduler. Add a crontab entry that re-invokes the agent with the right prompt.
- **Webhooks from Recall** — *advanced*; Recall can POST to a URL when a bot finishes (`bot.done` event). Replaces the polling cron in #2 below if you have somewhere to receive webhooks.

### The schedule

**One recurring task, every 30 minutes, weekdays only (Mon–Fri).** It does both halves of the job in a single pass: schedule bots for upcoming meetings, and process any bots whose calls just ended.

- **Frequency**: every 30 minutes, Monday through Friday, during reasonable working hours (default: 08:00–20:00 local time). Cron expression: `*/30 8-20 * * 1-5`.
- **What it runs each tick**:
  1. **Phase 1** — scan calendar for the next 24h, schedule a Recall bot for every non-declined meeting that doesn't already have one.
  2. **Phase 2/3** — list every bot in `~/.shruti/meetings/*/bot.json` whose status is not yet `done` / `transcript_done` / `failed`. For each, GET its status. If now done, run Phase 3 (fetch transcript, classify, write all artifacts to disk).
- **Why this cadence**: half-hourly catches both last-minute calendar additions and meetings that just ended within ~30 minutes. Weekday-only avoids burning bot-minutes on weekend events you almost certainly don't care about.
- **Skip ticks where there's nothing to do** — silent no-op is fine. Don't message the user "no new meetings."

### What to tell the user

After registering the task, confirm in one line: *"I'll check your calendar every 30 minutes on weekdays — pre-scheduling a bot for every non-declined meeting and processing finished ones. I'll only message you when there are new action items."*

If the host agent has no scheduling capability at all, **tell the user this clearly** — they'll need to add a system-level cron/launchd entry. Don't silently degrade to "only works when prompted."

---

## Phase 1 — Scan the calendar and schedule bots

For every event on the user's calendar in the lookahead window (default: next 24 hours):

1. **Skip if the user declined.** Use whatever calendar tool you have (`list_events`, etc.). Look at the user's response status on the event. If it equals `declined` / `declined_attendance` / equivalent, skip the event entirely.
2. **Find a conference URL** in the event. **Always use the structured JSON form of the event from your calendar tool — not the human-readable text/markdown summary.** Many calendar tools strip URLs from their default text rendering and only expose them in JSON output, so a regex over the text view will find nothing even when a Meet/Zoom link is present.

   Check these fields, in priority order:
   1. **`hangoutLink`** (top-level on Google Calendar events) — the most reliable Meet field. If present, use it as-is.
   2. **`conferenceData.entryPoints[]`** — pick the entry where `entryPointType == "video"` and use its `uri`.
   3. **`location`** — sometimes contains the URL as plain text.
   4. **`description`** — last resort. Search for the first URL matching `meet.google.com/`, `zoom.us/j/`, `*.zoom.us/`, or `teams.microsoft.com/`.

   If none of these yield a URL, skip the event — it's in-person/phone, and the bot can't join.

   **If your calendar tool returns text-only output by default, switch it to JSON mode (e.g., `--json`, `format: "json"`, or the equivalent flag) before parsing.** Running a regex over a text rendering is the single most common reason this skill silently does nothing.
3. **Skip if a bot is already scheduled** for this event (check your memory / state for `event_id → bot_id` mapping).
4. **Schedule the bot** to join at the event's start time:

```bash
curl -sS -X POST "$RECALL_BASE_URL/api/v1/bot/" \
  -H "Authorization: Token $RECALL_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "meeting_url": "<MEETING_URL>",
    "bot_name": "shruti",
    "join_at": "<EVENT_START_ISO_8601>",
    "recording_config": {
      "transcript": {
        "provider": { "meeting_captions": {} }
      }
    }
  }'
```

Capture the `id` field from the JSON response — this is the `bot_id`. Store the mapping `event_id → bot_id` so you don't double-schedule.

5. **Tell the user briefly** which meetings you've scheduled the bot for. One line each.

### Environment

- `RECALL_API_KEY` — required, from the Recall.ai dashboard
- `RECALL_BASE_URL` — defaults to `https://us-west-2.recall.ai`. Use `https://us-east-1.recall.ai` or `https://eu-central-1.recall.ai` if the user is on those regions.

### Notes

- The `meeting_captions` provider is free and works for Google Meet (uses Meet's native captions). For Zoom, the user must configure a paid transcription provider (Deepgram, AssemblyAI) in their Recall dashboard and you'll change `provider` to `{"deepgram_streaming": {}}` — see Recall docs.
- `join_at` must be ISO 8601 with timezone (e.g., `2026-05-07T14:00:00-07:00`). The bot joins ~1 minute before this time.
- The user's Recall plan has bot-minute quota. Don't schedule bots for non-meeting events (e.g., holds, focus blocks). A simple heuristic: if the event has no other attendees, skip it.

---

## Phase 2 — Wait for the meeting to finish

Once a bot is scheduled, you don't need to keep a process running. Recall's bot drives itself. To check whether a meeting is done, GET the bot:

```bash
curl -sS "$RECALL_BASE_URL/api/v1/bot/$BOT_ID/" \
  -H "Authorization: Token $RECALL_API_KEY"
```

The response has a `status_changes` array. The bot is done when the latest `code` is one of: `done`, `transcript_done`, `recording_done`. If it's `fatal`, `call_failed`, or `transcript_failed`, the meeting failed; tell the user and move on.

You typically want to check this:
- ~5 minutes after the scheduled meeting end time
- Or whenever the user asks "what happened in the X meeting?"

---

## Phase 3 — Fetch transcript and classify

When a bot is `done`:

### 3a. Get the transcript download URL

The same GET-bot response above contains:

```
.recordings[0].media_shortcuts.transcript.data.download_url
```

This is a signed URL valid for ~1 hour. Fetch it:

```bash
curl -sS "$DOWNLOAD_URL" > transcript.json
```

The transcript JSON is an array of utterances:

```json
[
  {
    "participant": { "name": "Maria Chen", "is_host": true, "email": "..." },
    "language_code": "en",
    "words": [
      { "text": "we",     "start_timestamp": { "relative": 12.3 }, "end_timestamp": { "relative": 12.5 } },
      { "text": "need",   "start_timestamp": { "relative": 12.5 }, "end_timestamp": { "relative": 12.7 } },
      { "text": "a",      "start_timestamp": { "relative": 12.7 }, "end_timestamp": { "relative": 12.8 } },
      { "text": "vendor", "start_timestamp": { "relative": 12.8 }, "end_timestamp": { "relative": 13.2 } }
    ]
  }
]
```

### 3b. Reconstruct utterances

For each entry in the array, join the `words[].text` with spaces. Take the start timestamp from the first word's `start_timestamp.relative`, the end from the last word's `end_timestamp.relative`. Each entry is one utterance with `{speaker, ts:[start,end], text}`.

**Important:** Google Meet captions sometimes return the entire meeting as a single giant utterance. In that case, split the text into sentences (split on `. `, `! `, `? ` followed by a space) and distribute the `[start, end]` range proportionally by character count, so each sentence gets its own approximate timestamp.

### 3c. Classify each utterance with your own LLM

For each utterance text, call your own model (whatever the host agent has — Claude, Hermes, GPT, anything that can do JSON output). Use this system prompt:

```
You classify a single utterance from a product or engineering meeting into ONE of these kinds:

- feature_request: someone asks for a new capability ("we need a vendor form")
- decision: a scope or technical decision is being made ("let's go with the existing flow")
- action_item: a person commits to do something ("I'll send the W-9 by Friday")
- schema_change: a database / data-model change is implied ("add a tax_id field")
- question: an open question with no decision yet ("what about multi-currency?")

If the utterance does not fit any of these (small talk, transitions, filler, alphabet, names), respond with the single word: skip

Otherwise respond with EXACTLY one line of JSON, no markdown, no prose:
{"kind": "<one of the 5>", "intent": "<short verb phrase>", "confidence": <0..1>}

Confidence is your subjective probability that the classification is correct.
```

Send the user-message as just the utterance text. Parse the JSON response. Discard `skip` and any unparseable response.

### 3d. Build the spec

Assemble the classified utterances into one JSON object (this is `spec.json` — the contract for downstream tools). See `examples/spec.example.json` for the shape.

For `action_item` items: if the utterance starts with "I'll", set `owner` to the speaker. If the utterance contains a date phrase ("by Friday", "next Tuesday", "by EOD"), resolve it relative to the meeting's start date and set `due` to ISO `YYYY-MM-DD`.

### 3e. Persist everything to disk

All meeting artifacts go under `~/.shruti/` (or `$SHRUTI_HOME` if the user sets it). Layout per meeting:

```
~/.shruti/
├── meetings.jsonl                    # one line per meeting, append-only
├── items.jsonl                       # one line per spec item, append-only
└── meetings/
    └── <meeting_id>/                 # e.g. 2026-05-07-vendor-sync
        ├── event.json                # original calendar event
        ├── bot.json                  # Recall bot record (id, status, recordings)
        ├── transcript.json           # raw Recall transcript (utterances)
        ├── spec.json                 # classified items
        └── summary.md                # human-readable brief
```

`<meeting_id>` is `YYYY-MM-DD-<slug>` where the slug is the calendar event title lowercased, spaces → hyphens, non-alphanumerics stripped, capped at 30 chars. Example: `2026-05-07-vendor-onboarding-sync`.

**Write order (atomic where it matters):**

1. Write `event.json`, `bot.json`, `transcript.json`, `spec.json` to the meeting folder.
2. Write `summary.md` (format below).
3. Append one line to `meetings.jsonl` and N lines to `items.jsonl` (one per spec item).

If a meeting is re-processed (e.g., user re-runs classification), overwrite `spec.json` and `summary.md`, and **rewrite** the index lines: filter out the old lines for that meeting_id, then append the new ones. Don't dedupe by appending — that produces stale data. A simple atomic rewrite is fine at this scale; switch to a database later if you ever exceed ~10k meetings.

### 3f. Index files (the searchable layer)

Two top-level JSONL files. Both are append-only, plain text, greppable. Any agent that can `grep` and `jq` can search hundreds of meetings instantly.

**`~/.shruti/meetings.jsonl`** — one line per meeting, compact:

```json
{"id":"2026-05-07-vendor-sync","date":"2026-05-07","title":"Vendor sync","duration_s":2710,"participants":["Maria Chen","Sam Patel"],"attended":false,"counts":{"action_item":3,"decision":1,"feature_request":2,"schema_change":1,"question":2},"path":"meetings/2026-05-07-vendor-sync"}
```

**`~/.shruti/items.jsonl`** — one line per spec item, denormalized so each line is self-contained:

```json
{"meeting_id":"2026-05-07-vendor-sync","meeting_title":"Vendor sync","date":"2026-05-07","kind":"action_item","speaker":"Maria Chen","quote":"I'll send the W-9 template by Friday","intent":"send_template","owner":"Maria Chen","due":"2026-05-09","ts":[2520.0,2538.3],"confidence":0.97}
```

**Why two files:** `meetings.jsonl` answers "list my meetings"-style queries cheaply; `items.jsonl` answers "find action items / decisions / requests by speaker / topic / date" without joining.

**Common queries the host agent can run:**

```bash
# What does Maria still owe?
grep '"owner":"Maria' ~/.shruti/items.jsonl | jq 'select(.kind=="action_item")'

# Decisions made in the last 7 days
grep '"kind":"decision"' ~/.shruti/items.jsonl \
  | jq 'select(.date >= "'$(date -v-7d +%F)'")'

# Anything mentioning "vendor" across all meetings
grep -i vendor ~/.shruti/items.jsonl

# Meetings I missed last week
jq 'select(.attended==false and .date >= "2026-04-30")' ~/.shruti/meetings.jsonl
```

### 3g. summary.md format

Write this to `~/.shruti/meetings/<meeting_id>/summary.md`. This is what the user reads when they ask "what happened in X meeting?".

```markdown
# <meeting title>

**<date>**, <start time>–<end time> (<duration>) · <N> participants
Attended: <yes / no — shruti only>
Recall bot: <bot_id>

## ✅ Action items

- **<owner>** — <quote>
  *due <YYYY-MM-DD>* · [<mm:ss>]
- **<owner>** — <quote>
  [<mm:ss>]

## 🎯 Decisions

- <speaker>: <quote> [<mm:ss>]

## 🆕 Feature requests

- <speaker>: <quote> [<mm:ss>]

## 🗄️ Schema changes

- <speaker>: <quote> [<mm:ss>]

## ❓ Open questions

- <speaker>: <quote> [<mm:ss>]

## Low-confidence (review)

- <kind> · <speaker>: <quote> *(confidence <0.6>)*

---

- Raw transcript: `transcript.json`
- Structured spec: `spec.json`
- Calendar event: `event.json`
```

**Sorting:**
- Action items: items where `owner` is the user first, then by `due` ascending, then by `ts`.
- Other sections: by `ts` (chronological).

**Omit empty sections.** If there are no decisions, drop the `## 🎯 Decisions` heading entirely.

**Timestamps** use `mm:ss` format (e.g., `42:00`, `1:13:04`).

**Low-confidence section** lists items with `confidence < 0.6` from any kind. Include it only if there are entries.

### 3h. Surface ONLY action items where the user is the owner

Do **not** push the full summary to the user. Decisions, feature requests, schema changes, questions, and even action items owned by *other people* all stay on disk in `spec.json` / `items.jsonl` / `summary.md`. They are searchable later but the user does not get a notification for any of them.

The **only** thing you push to the user is **action items where the user is the owner**.

#### Identifying the user

You need to know who "the user" is to filter `owner` correctly. Determine this in priority order:

1. **`SHRUTI_USER_NAME` env var** — exact display name as it appears in calendar invites (e.g. `Shashin Bhaskar`). Use this if set.
2. **`SHRUTI_USER_EMAIL` env var** — match against `participant.email` from the transcript (Recall populates this when participant identification is on).
3. **Host agent's known user identity** — most agents already know the user's name/email from auth or profile context. Use that.
4. **Last resort** — ask the user once: *"What name appears next to you in calendar invites?"* Save the answer to `~/.shruti/config.json` as `{"user_name": "..."}` so you never have to ask again.

Match `owner` (and, when available, `speaker`) against this identity. Match should be case-insensitive and tolerate first-name-only matches (e.g. `Shashin` matches `Shashin Bhaskar`).

#### What to send

```
📌 Action items from <meeting title> (<date>)
  • <quote>  (due <YYYY-MM-DD>)
  • <quote>
```

(Owner is implicit — it's always the user, so don't repeat the name.)

#### Rules

- If the meeting produced zero action items where the user is the owner → **say nothing**. Stay silent. The other items are on disk for later.
- If the only matching items have `confidence < 0.6` → still say nothing. They land in the `Low-confidence (review)` block of `summary.md` for the user to spot when they read the full summary.
- Always end the message with the path to the meeting folder (`~/.shruti/meetings/<id>/`) on a separate line, so the user can open the full summary if they want it.
- One notification per meeting. Don't re-notify on subsequent ticks even if `summary.md` is regenerated.

Use whatever channel the host agent uses for brief notifications (chat message, email, Slack DM). Keep it short — this is a poke, not a digest.

---

## Quick-start scripts

Three POSIX shell scripts in `scripts/` wrap the curl calls. They depend only on `curl` and `jq`. If the host agent can shell out, prefer these over inline curl:

- `scripts/schedule_bot.sh <meeting_url> <join_at_iso>` → prints the new `bot_id`
- `scripts/get_bot.sh <bot_id>` → prints the bot JSON (use to check status)
- `scripts/fetch_transcript.sh <bot_id>` → prints the transcript JSON

All read `RECALL_API_KEY` and (optional) `RECALL_BASE_URL` from env.

## Past-meeting mode

If the user asks "summarize the X meeting from yesterday" and they already have a `bot_id` from a prior shruti run, skip Phase 1 and 2 and go straight to Phase 3 with that `bot_id`.

If the user gives you a raw transcript file (not from Recall), skip Phase 1 and 2 entirely. Phase 3 still applies — split into utterances, classify, build spec.

## Privacy

The Recall bot announces itself when joining (this is enforced by Recall.ai for compliance). Don't try to disable this. If the user asks why a "shruti" participant joined their meeting, that's the bot.

## What this skill does NOT do

- Real-time intervention during the call (no chat messages, no live actions)
- Voice synthesis / talking back
- Bypassing meeting consent
- Cross-meeting analytics / longitudinal summaries (out of scope; build separately)
