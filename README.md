# Voice Butler

A local text-to-speech Stop hook that reads a short spoken summary when your coding agent finishes.

A British butler voice for your coding agent. When Claude Code, OpenAI Codex, or
Gemini CLI finishes a reply, a [Stop hook](https://code.claude.com/docs/en/hooks)
speaks a short summary of what it just did, with a butler-flavored closing line.

Speech is generated locally on your Mac with
[mlx-audio](https://github.com/Blaizzy/mlx-audio) (falling back to macOS `say`
if `mlx-audio` isn't installed). No audio, transcripts, or prompts leave your
machine.

> "The changes have been applied. Shall I refine it further?"

## What it does

- **Spoken summaries on finish.** The hook reads the last assistant message,
  strips code blocks and markdown, keeps the most informative sentences (100
  words by default), and speaks the result in the background so your prompt
  never blocks.
- **No talking over itself.** If a new reply finishes while the previous summary
  is still playing, the hook stops the old playback first.
- **Context-aware closers.** The closing line follows what happened: file
  created, file edited, error fixed, search results, or a generic "Will there be
  anything else?".
- **Two local voices.** Pocket TTS is the default (fast, voice `jean`). Set
  `CLAUDE_TTS_MODEL=kokoro` to switch to the British butler voice, Kokoro
  `bm_george`.
- **Works with Claude Code, Codex, and Gemini CLI.** Claude Code calls it as a
  `Stop` hook, Codex calls it through `notify`, and Gemini CLI pipes
  `prompt_response` JSON to stdin.
- **Off until you turn it on.** Nothing plays unless `~/.claude/voice-enabled`
  exists.

## Requirements

- macOS on Apple Silicon (`afplay` and `mlx-audio`).
- Python 3.11+ with [mlx-audio](https://github.com/Blaizzy/mlx-audio) installed
  (a virtualenv works best; point `VOICE_BUTLER_PYTHON` at its `python`).
- Claude Code for `/voice`, and optionally OpenAI Codex or Gemini CLI.

## Quick install (Claude Code)

```bash
git clone https://github.com/Sdefendre/voice-butler-skill.git
cd voice-butler-skill
./scripts/install.sh
```

The installer:

1. Copies `hooks/voice-hook.sh` to `~/.claude/hooks/voice-hook.sh` and makes it
   executable.
2. Copies `SKILL.md` to `~/.claude/skills/voice/SKILL.md` so `/voice` works
   (and removes any old `~/.claude/skills/voice-butler` folder).
3. Merges a `Stop` hook into `~/.claude/settings.json`, keeping any hooks you
   already have and skipping the add if a voice hook is already present.
4. Checks whether `mlx-audio` imports from `$VOICE_BUTLER_PYTHON` (default
   `/opt/homebrew/bin/python3.11`). It prints virtualenv install instructions
   instead of running pip for you.

Then start a new Claude Code session and run `/voice`.

### Installing `mlx-audio` in a virtualenv (recommended)

Homebrew Python 3.11 enforces PEP 668 (`externally-managed-environment`), so a
dedicated virtualenv is the cleanest setup:

```bash
/opt/homebrew/bin/python3.11 -m venv ~/.venvs/voice-butler
~/.venvs/voice-butler/bin/pip install mlx-audio
```

Then add this to your `~/.zshrc`:

```bash
export VOICE_BUTLER_PYTHON="$HOME/.venvs/voice-butler/bin/python"
export CLAUDE_TTS_MODEL=kokoro   # optional: British butler voice
```

## Manual install (Claude Code)

```bash
mkdir -p ~/.claude/hooks ~/.claude/skills/voice
cp hooks/voice-hook.sh ~/.claude/hooks/voice-hook.sh
chmod +x ~/.claude/hooks/voice-hook.sh
cp SKILL.md ~/.claude/skills/voice/SKILL.md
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

To preview what the hook would speak without playing audio:

```bash
VOICE_BUTLER_DRY_RUN=1 ~/.claude/hooks/voice-hook.sh '{"last-assistant-message":"Fixed the login bug in auth.ts."}'
```

## Configuration

All settings are environment variables read by the hook, so export them in your
shell profile (or wherever your agent inherits its environment).

| Variable | Default | Effect |
| --- | --- | --- |
| `VOICE_BUTLER_PYTHON` | `/opt/homebrew/bin/python3.11` | Python interpreter with `mlx-audio` installed (falls back to `python3` in `PATH`) |
| `CLAUDE_TTS_MODEL` | `pocket` | `pocket` for Pocket TTS, `kokoro` for the British butler voice |
| `CLAUDE_POCKET_VOICE` | `jean` | Pocket TTS voice |
| `CLAUDE_KOKORO_VOICE` | `bm_george` | Kokoro voice, for example `bf_emma`, `am_adam`, `af_bella` |
| `CLAUDE_KOKORO_SPEED` | `1.3` | Kokoro generation speed |
| `CLAUDE_PLAYBACK_SPEED` | `1.0` (`kokoro`) / `1.5` (`pocket`) | `afplay` playback rate |
| `CLAUDE_SUMMARY_WORDS` | `100` | Maximum words in the spoken summary |
| `VOICE_BUTLER_DRY_RUN` | unset | Set to `1` to print the summary JSON without generating or playing audio |

## Uninstall

```bash
./scripts/uninstall.sh
```

This removes the hook script, `/voice` skill, state/log files, and the
`voice-hook.sh` entry from `~/.claude/settings.json` while keeping all other
hooks intact.

## Troubleshooting

- **Nothing speaks.** Check `~/.claude/voice-enabled` exists, confirm
  `"${VOICE_BUTLER_PYTHON:-/opt/homebrew/bin/python3.11}" -c "import mlx_audio"`
  succeeds, and start a new agent session so the hook is loaded.
- **Want logs.** `touch ~/.claude/voice-debug` writes details to
  `~/.claude/voice-hook.log`. Remove the file to stop logging.
- **`/voice` is missing.** `SKILL.md` must be at
  `~/.claude/skills/voice/SKILL.md`. The installer copies it; a manual install
  has to do the same.
- **Codex ignores the setting.** `notify` only works from
  `~/.codex/config.toml`, and it needs an absolute path.

## Development

```bash
python3 -m unittest discover -s tests -v   # unit and installer tests
shellcheck hooks/voice-hook.sh scripts/install.sh scripts/uninstall.sh
```

Run these checks from the repository root with Python 3 and ShellCheck installed. [CI](.github/workflows/ci.yml) runs both commands on pushes to `main` and on pull requests.

## File structure

```text
voice-butler-skill/
├── README.md
├── LICENSE
├── SKILL.md                      # /voice skill, copied to ~/.claude/skills/voice/
├── .github/workflows/ci.yml      # shellcheck plus unit tests
├── hooks/
│   └── voice-hook.sh             # Stop / notify hook for Claude Code, Codex, and Gemini CLI
├── scripts/
│   ├── install.sh                # Installer
│   └── uninstall.sh              # Uninstaller
└── tests/
    └── test_voice_butler.py      # Unit and installer tests
```

## Contributing

Issues and pull requests are welcome. Run the two checks in Development before
opening a PR, and keep changes to the hook, installer, and tests small enough to
review in one sitting.

## Credits

- [mlx-audio](https://github.com/Blaizzy/mlx-audio) for local TTS on Apple
  Silicon
- [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) for the `bm_george`
  butler voice

## License

[MIT](LICENSE) © Steve Defendre
