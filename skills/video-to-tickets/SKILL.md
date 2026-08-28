---
name: video-to-tickets
description: Use when the user provides a client meeting video recording and wants to extract requirements, create a parent Linear ticket with description, and break it down into sub-issues. Triggers on meeting videos, screen recordings, client calls, or when user says "create tickets from video" or "watch this meeting".
argument-hint: <video-path> <linear-project-or-parent-issue> [--linear-key KEY]
---

# Video to Linear Tickets

Extract requirements from client meeting videos and create structured Linear tickets with sub-issues.

## Inputs

The user provides:
1. **Video file path** (mp4, mov, webm, etc.)
2. **Linear target** — either a project name, team identifier, or existing parent issue ID (e.g., `SFAI-1584`)
3. **Linear API key** — from user's `.env`, environment variable `LINEAR_API_KEY`, or passed as argument

## Workflow

```dot
digraph video_to_tickets {
  rankdir=TB;
  "Receive video + Linear target" -> "Extract screenshots (ffmpeg)";
  "Extract screenshots (ffmpeg)" -> "Extract audio (ffmpeg)";
  "Extract audio (ffmpeg)" -> "Transcribe (Whisper)";
  "Transcribe (Whisper)" -> "View key screenshots";
  "View key screenshots" -> "Map transcript to visual context";
  "Map transcript to visual context" -> "Identify features/requirements";
  "Identify features/requirements" -> "Create parent ticket in Linear";
  "Create parent ticket in Linear" -> "Create sub-issues in Linear";
  "Create sub-issues in Linear" -> "Present summary to user";
}
```

### Step 1: Video Processing

**Screenshots** — Extract one frame every 10 seconds:
```bash
mkdir -p /tmp/video-analysis/screenshots
ffmpeg -i "<VIDEO_PATH>" -vf "fps=1/10" -q:v 2 /tmp/video-analysis/screenshots/frame_%04d.jpg
```

**Audio extraction** — Convert to WAV for Whisper:
```bash
ffmpeg -i "<VIDEO_PATH>" -vn -acodec pcm_s16le -ar 16000 -ac 1 /tmp/video-analysis/audio.wav
```

Run both in parallel when possible.

### Step 2: Transcription

Use Whisper via `uvx` (no install needed):
```bash
uvx --from openai-whisper whisper /tmp/video-analysis/audio.wav \
  --model base --output_format json --output_dir /tmp/video-analysis/ --language en
```

If `uvx` unavailable, fall back to: `pip3 install --break-system-packages openai-whisper` then `whisper` CLI, or `brew install openai-whisper`.

The JSON output contains timestamped segments. Parse with:
```python
import json
with open('/tmp/video-analysis/audio.json') as f:
    data = json.load(f)
for seg in data['segments']:
    mins, secs = int(seg['start'] // 60), int(seg['start'] % 60)
    print(f"[{mins:02d}:{secs:02d}] {seg['text'].strip()}")
```

### Step 3: Visual Analysis

View screenshots at key intervals using the Read tool (it renders images). Sample strategy:
- Every 30th frame initially (5-min intervals) to find content boundaries
- Then fill in around transitions (screen share start, new screens, annotations)
- Focus on frames with UI, diagrams, annotations, or presenter markup

Map each visual to its transcript timestamp: `frame_NNNN.jpg` = timestamp `(NNNN - 1) * 10` seconds.

### Step 4: Requirement Extraction

Create a timestamp-mapped summary table:

| Timestamp | Visual | Discussion Topic |
|-----------|--------|-----------------|
| 5:00-7:00 | Dashboard chart | Feature request: stacked histogram |
| 11:00-16:00 | Annotated UI | Simulation/reroute workflow |

Group discussions into discrete features/work items.

### Step 5: Linear Ticket Creation

**Find team ID:**
```graphql
{ issue(id: "EXISTING-ID") { team { id } } }
# or
{ teams { nodes { id name } } }
```

**Create parent issue** (or update existing):
```graphql
mutation { issueCreate(input: {
  teamId: "TEAM_ID",
  title: "Feature title from meeting",
  description: "## Overview\n..."
}) { success issue { id identifier url } } }
```

**Create sub-issues** as children:
```graphql
mutation { issueCreate(input: {
  teamId: "TEAM_ID",
  parentId: "PARENT_ISSUE_ID",
  title: "Sub-feature title",
  description: "## Context\n...\n\n## From Meeting (MM:SS-MM:SS)\nDirect quotes..."
}) { success issue { id identifier url } } }
```

Include in each sub-issue description:
- Context section explaining the requirement
- Specific timestamp references from the meeting
- Key quotes from participants
- Files to modify (if applicable to a known codebase)

**API endpoint:** `POST https://api.linear.app/graphql` with `Authorization: <LINEAR_API_KEY>` header.

### Step 6: Summary

Present to user:
- Number of screenshots analyzed, transcript length
- Meeting participants (if identifiable from video/audio)
- Features identified with timestamp ranges
- Links to all created Linear issues

## Common Mistakes

| Mistake | Fix |
|---------|-----|
| Viewing every screenshot | Sample strategically — find content boundaries first, then fill in |
| Missing "No screen capture" segments | Many meeting recordings show this when no screen is shared — skip to find actual content |
| Creating too many sub-issues | Group related discussions into cohesive work items (3-6 sub-issues typical) |
| Vague ticket descriptions | Include direct quotes from transcript with timestamps |
| Forgetting to map visual to audio | Frame number to timestamp: `(frame_num - 1) * 10` seconds |
| Using small Whisper model for long videos | `base` model is good balance of speed/quality for meetings; use `small` if transcription quality is poor |
