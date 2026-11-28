---
name: voice-butler
description: Toggle voice notifications with a British butler persona. Use /voice to enable or disable spoken summaries when Claude finishes responding. The same hook can be wired to OpenAI Codex through notify.
user-invocable: true
---

# Voice Butler - British Butler Voice Notifications

A voice delivers a concise spoken summary when Claude finishes responding,
creating a hands-free coding experience. Pocket TTS is the default engine. Set
`CLAUDE_TTS_MODEL=kokoro` for the British butler voice (`bm_george`).

## Instructions

When the user invokes `/voice`, toggle the voice notification feature:

1. Check the current state by looking for the file `~/.claude/voice-enabled`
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
- **Smart Summaries**: Scores sentences, strips markdown, limits the summary to 100 words by default
- **Adjustable Delivery**: Kokoro generates at 1.3x by default, playback runs through `afplay` at 1.5x

## Requirements

This skill needs the voice-butler Stop hook installed. From a clone of
https://github.com/Sdefendre/voice-butler-skill run:

```bash
./scripts/install.sh
```

Or install manually:
1. Copy `hooks/voice-hook.sh` to `~/.claude/hooks/` and make it executable
2. Install mlx-audio for the Homebrew Python 3.11:
   `/opt/homebrew/bin/python3.11 -m pip install mlx-audio`
3. Add the `Stop` hook to `~/.claude/settings.json` (see `README.md` for the
   current JSON)

## Use Cases

- **Multitasking**: Work on other tasks while Claude processes long requests
- **Accessibility**: Audio feedback for users who prefer spoken output
- **Long-running tasks**: Get notified when builds, tests, or complex operations complete
- **Hands-free workflow**: Ideal when you're away from the keyboard
