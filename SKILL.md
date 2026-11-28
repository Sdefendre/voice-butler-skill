---
name: voice
description: Toggle voice notifications with a British butler persona. Use /voice to enable or disable spoken summaries when Claude finishes responding. The same hook also works with OpenAI Codex and Gemini CLI.
user-invocable: true
---

# Voice Butler - British Butler Voice Notifications

A local voice delivers a short spoken summary when your coding agent finishes
responding. Pocket TTS is the default engine. Set `CLAUDE_TTS_MODEL=kokoro` for
the British butler voice (`bm_george`).

## Instructions

When the user invokes `/voice`, toggle the voice notification feature:

1. Check the current state by looking for `~/.claude/voice-enabled`
2. Toggle the state:
   - If the file exists, delete it (disable voice)
   - If the file doesn't exist, create it (enable voice)
3. Confirm the new status to the user

## Implementation

Use the Bash tool to:
- Check: `[ -f ~/.claude/voice-enabled ] && echo "enabled" || echo "disabled"`
- Enable: `touch ~/.claude/voice-enabled`
- Disable: `rm ~/.claude/voice-enabled`

After toggling, tell the user:
- **Enabled:** "Voice notifications enabled. You'll hear a summary when I finish responding."
- **Disabled:** "Voice notifications disabled."

## Features

- **Context-Aware Closers**: Adapts based on what was done (file created, edited, error fixed, search results)
- **Smart Summaries**: Strips code blocks and markdown, scores sentences, and enforces the word limit
- **Non-Blocking Playback**: Runs in the background so the CLI never stalls, and stops overlapping playback automatically
- **Automatic Fallback**: Falls back to macOS `say -v Daniel` if `mlx-audio` is unavailable

## Requirements

This skill needs the voice-butler Stop hook installed. From a clone of
https://github.com/Sdefendre/voice-butler-skill run:

```bash
./scripts/install.sh
```

Or install manually:
1. Copy `hooks/voice-hook.sh` to `~/.claude/hooks/` and make it executable
2. Copy `SKILL.md` to `~/.claude/skills/voice/SKILL.md`
3. Install `mlx-audio` in a virtualenv and point `VOICE_BUTLER_PYTHON` at its Python (or use `/opt/homebrew/bin/python3.11`)
4. Add the `Stop` hook to `~/.claude/settings.json` (see `README.md`)
