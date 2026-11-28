# Voice Butler

A British butler voice for your coding agent. When Claude Code or OpenAI Codex
finishes a reply, a [Stop hook](https://code.claude.com/docs/en/hooks) speaks a
short summary of what it just did, with a butler-flavored closing line.

Speech is generated on your machine with
[mlx-audio](https://github.com/Blaizzy/mlx-audio). No audio, transcripts, or
prompts leave your Mac.

> "The changes have been applied. Shall I refine it further?"

## What it does

- **Spoken summaries on finish.** The hook reads the last assistant message,
  keeps the most informative sentences (100 words by default), strips markdown,
  and speaks the result.
- **Context-aware closers.** The closing line follows what happened: file
  created, file edited, error fixed, search results, or a generic "Will there be
  anything else?".
- **Two local voices.** Pocket TTS is the default (fast, voice `jean`). Set
  `CLAUDE_TTS_MODEL=kokoro` to switch to the British butler voice, Kokoro
  `bm_george`.
- **Works with Claude Code and Codex.** Claude Code calls it as a `Stop` hook.
  Codex calls it through `notify`.
- **Off until you turn it on.** Nothing plays unless `~/.claude/voice-enabled`
  exists.

## Requirements

- macOS on Apple Silicon. The hook calls `afplay` and
  `/opt/homebrew/bin/python3.11`, so Intel Macs and non-Homebrew Pythons need
  edits.
- Python 3.11 from Homebrew (`brew install python@3.11`) with
  [mlx-audio](https://github.com/Blaizzy/mlx-audio) installed against it:
  `python3.11 -m pip install mlx-audio`
- Claude Code for `/voice`, and optionally OpenAI Codex.

## Quick install (Claude Code)

```bash
git clone https://github.com/Sdefendre/voice-butler-skill.git
cd voice-butler-skill
./scripts/install.sh
```

The installer:

1. Copies `hooks/voice-hook.sh` to `~/.claude/hooks/voice-hook.sh` and makes it
   executable.
2. Copies `SKILL.md` to `~/.claude/skills/voice-butler/SKILL.md` so `/voice`
   works.
3. Merges a `Stop` hook into `~/.claude/settings.json`, keeping any hooks you
   already have and skipping the add if a voice hook is already present.
4. Checks whether `mlx-audio` imports from `/opt/homebrew/bin/python3.11`. It
   prints install instructions instead of running pip for you.

Then start a new Claude Code session and run `/voice`.

## Manual install (Claude Code)

```bash
mkdir -p ~/.claude/hooks ~/.claude/skills/voice-butler
cp hooks/voice-hook.sh ~/.claude/hooks/voice-hook.sh
chmod +x ~/.claude/hooks/voice-hook.sh
cp SKILL.md ~/.claude/skills/voice-butler/SKILL.md
```

Install the TTS engine:

```bash
python3.11 -m pip install mlx-audio
```

Add the hook to `~/.claude/settings.json`. If the file already has a `hooks`
object, add `Stop` as a sibling of the events already there instead of replacing
them:

```json
{
  "hooks": {
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "timeout": 120,
            "command": "$HOME/.claude/hooks/voice-hook.sh"
          }
        ]
      }
    ]
  }
}
```

`timeout` is in **seconds** (default 600). 120 seconds leaves room for TTS
generation plus playback. An absolute path such as
`/Users/you/.claude/hooks/voice-hook.sh` works too.

## OpenAI Codex

Codex calls a `notify` program with a JSON payload as its single argument. Add
this to your user-level `~/.codex/config.toml` (project-level `.codex/config.toml`
files ignore `notify`), substituting your home directory, because Codex does not
expand `~`:

```toml
notify = ["/Users/YOU/.claude/hooks/voice-hook.sh"]
```

The hook detects the Codex payload shape and reads `last-assistant-message` from
it. Voice still depends on `~/.claude/voice-enabled`, the same toggle used by
Claude Code.

## Usage

```text
/voice
```

That toggles voice notifications and reports the new state. The hook speaks only
when `~/.claude/voice-enabled` exists, so you can also control it by hand:

```bash
touch ~/.claude/voice-enabled    # enable
rm ~/.claude/voice-enabled       # disable
[ -f ~/.claude/voice-enabled ] && echo enabled || echo disabled
```

## How it works

1. Claude Code fires the `Stop` hook when the main agent finishes a reply and
   passes event JSON on stdin. Codex passes its payload as the first argument.
2. The hook exits immediately unless `~/.claude/voice-enabled` exists.
3. It extracts the last assistant message, from the Codex payload field or from
   the Claude Code transcript file.
4. It scores sentences, keeps the most informative ones up to the word limit,
   and appends a context-aware closer.
5. mlx-audio generates a WAV with the configured voice.
6. `afplay -r` plays it back at the playback speed.

There are two separate speed settings, and they apply to different stages.
`CLAUDE_KOKORO_SPEED` (default 1.3) is the generation speed passed to Kokoro.
`CLAUDE_PLAYBACK_SPEED` (default 1.5) is the `afplay` rate for the finished
audio.

## Configuration

All settings are environment variables read by the hook, so export them in your
shell profile (or wherever your agent inherits its environment).

| Variable | Default | Effect |
| --- | --- | --- |
| `CLAUDE_TTS_MODEL` | `pocket` | `pocket` for Pocket TTS, `kokoro` for the British butler voice |
| `CLAUDE_POCKET_VOICE` | `jean` | Pocket TTS voice |
| `CLAUDE_KOKORO_VOICE` | `bm_george` | Kokoro voice, for example `bf_emma`, `am_adam`, `af_bella` |
| `CLAUDE_KOKORO_SPEED` | `1.3` | Kokoro generation speed |
| `CLAUDE_PLAYBACK_SPEED` | `1.5` | `afplay` playback rate |
| `CLAUDE_SUMMARY_WORDS` | `100` | Maximum words in the spoken summary |

For the butler voice:

```bash
export CLAUDE_TTS_MODEL=kokoro
```

## Troubleshooting

- **Nothing speaks.** Check `~/.claude/voice-enabled` exists, confirm
  `/opt/homebrew/bin/python3.11 -c "import mlx_audio"` succeeds, and start a new
  agent session so the hook is loaded.
- **Want logs.** `touch ~/.claude/voice-debug` writes details to
  `/tmp/voice-hook.log`. Remove the file to stop logging.
- **`/voice` is missing.** `SKILL.md` must be at
  `~/.claude/skills/voice-butler/SKILL.md`. The installer copies it; a manual
  install has to do the same.
- **Hook runs but times out.** Raise `timeout` in `settings.json`. The value is
  seconds, not milliseconds.
- **Codex ignores the setting.** `notify` only works from
  `~/.codex/config.toml`, and it needs an absolute path.

## File structure

```text
voice-butler-skill/
├── README.md                     # This file
├── LICENSE                       # MIT
├── SKILL.md                      # /voice skill, copied to ~/.claude/skills/voice-butler/
├── hooks/
│   └── voice-hook.sh             # The hook the installer copies
├── scripts/
│   ├── install.sh                # Installer
│   └── generate-openers.py       # Optional, unused by the hook
└── voice-hook.sh                 # Legacy standalone variant, not used by the installer
```

`scripts/generate-openers.py` pre-renders a set of butler opener phrases into
`~/.claude/voice-cache`. The current hook does not play or concatenate them, so
running it is optional and changes nothing you will hear.

## License

MIT. See [LICENSE](LICENSE). Use it, fork it, change it.

## Credits

- [mlx-audio](https://github.com/Blaizzy/mlx-audio) for local TTS on Apple
  Silicon
- [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) for the `bm_george`
  butler voice
