## Why

A finished turn is announced as three rising notes, then a sentence such as
"Claude Code in murmly, on branch main.", then the message. The sentence is the
same words on every turn and takes a few seconds to hear before anything useful
is said. The person looking away from the terminal wants the message, not the
name of the tool, the folder and the branch.

## What Changes

**By default the announcement is the notes and the message.** The sentence naming
the agent, the project and the branch is no longer spoken.

**The sentence stays available.** Setting `MURMLY_ANNOUNCE_CONTEXT=1` speaks it
before the message, as before. The variable is read when the announcement is made,
like `MURMLY_ANNOUNCE_CHIME`, so the detached process that does the speaking sees
the same setting.

**The diagnostic log is unchanged.** Each line still names the agent, the project
and the branch, so a person reading it can tell which session spoke.

The notes, the voice note, the summary fallback and every reason to stay quiet are
untouched.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `agent-announcements`: a new requirement states that only the message follows
  the signal by default, that the session sentence is spoken only when turned on,
  and that the diagnostic record still names the agent, project and branch.

## Impact

| Area | Change |
| --- | --- |
| `hooks/murmly-announce.py` | The context frame is sent only when `MURMLY_ANNOUNCE_CONTEXT` is `1` and the sentence is not empty |
| `tests/test_announce_hook.py` | Unit tests of the frames sent, and end-to-end tests against a fake daemon for Claude Code and Copilot |
| `manual/announcements.md`, `setup.sh` | The description of what is heard, and the new variable |
