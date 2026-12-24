#!/bin/bash
# Voice Butler Skill Installer
# Installs the Stop hook and the /voice skill for Claude Code.

set -euo pipefail

# mlx-audio is installed against this interpreter (Homebrew Python on Apple Silicon).
PYTHON="${VOICE_BUTLER_PYTHON:-/opt/homebrew/bin/python3.11}"

# Settings edits only need the standard library, so fall back to any python3.
CONFIG_PYTHON="$PYTHON"
if ! command -v "$CONFIG_PYTHON" >/dev/null 2>&1; then
    CONFIG_PYTHON="$(command -v python3 || true)"
fi
if [ -z "$CONFIG_PYTHON" ]; then
    echo "ERROR: no python3 found, so settings.json cannot be configured." >&2
    exit 1
fi

echo "Installing Voice Butler Skill..."
echo "================================"

# Get the script's directory (where the skill is located)
SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLAUDE_DIR="$HOME/.claude"
HOOKS_DIR="$CLAUDE_DIR/hooks"
SKILLS_DIR="$CLAUDE_DIR/skills/voice"
LEGACY_SKILLS_DIR="$CLAUDE_DIR/skills/voice-butler"
HOOK_PATH="$HOOKS_DIR/voice-hook.sh"

# Create directories
mkdir -p "$HOOKS_DIR"
mkdir -p "$SKILLS_DIR"

# Copy hook script
echo "Installing voice hook..."
cp "$SKILL_DIR/hooks/voice-hook.sh" "$HOOK_PATH"
chmod +x "$HOOK_PATH"

# Install the skill so /voice works (and clean up legacy /voice-butler dir if present)
echo "Installing /voice skill..."
cp "$SKILL_DIR/SKILL.md" "$SKILLS_DIR/SKILL.md"
if [ -d "$LEGACY_SKILLS_DIR" ]; then
    rm -rf "$LEGACY_SKILLS_DIR"
fi

# Check dependencies. This script does not install packages into your Python.
echo "Checking dependencies..."
if ! "$PYTHON" -c "import mlx_audio" 2>/dev/null; then
    echo "  WARNING: mlx-audio is not importable from $PYTHON"
    echo "  The hook will fall back to macOS 'say' until mlx-audio is installed."
    echo "  Install it in a virtualenv, then export VOICE_BUTLER_PYTHON:"
    echo "    $PYTHON -m venv ~/.venvs/voice-butler"
    echo "    ~/.venvs/voice-butler/bin/pip install mlx-audio"
    # shellcheck disable=SC2016
    echo '    export VOICE_BUTLER_PYTHON="$HOME/.venvs/voice-butler/bin/python"'
else
    echo "  mlx-audio is available in $PYTHON"
fi

# Configure the Claude Code Stop hook in settings.json
SETTINGS_FILE="$CLAUDE_DIR/settings.json"
echo "Configuring Claude Code hook..."

# shellcheck disable=SC2016
VOICE_BUTLER_SETTINGS="$SETTINGS_FILE" \
VOICE_BUTLER_HOOK_CMD='$HOME/.claude/hooks/voice-hook.sh' \
"$CONFIG_PYTHON" << 'PYCONFIG'
import json
import os
import sys
import tempfile

settings_file = os.environ["VOICE_BUTLER_SETTINGS"]
hook_cmd = os.environ["VOICE_BUTLER_HOOK_CMD"]
timeout_seconds = 120  # seconds, not milliseconds


def mentions_hook(value):
    return isinstance(value, str) and "voice-hook.sh" in value


def is_legacy_entry(entry):
    """Old shape: a bare {command, timeout} object or a plain string."""
    if isinstance(entry, str):
        return mentions_hook(entry)
    return isinstance(entry, dict) and "hooks" not in entry and mentions_hook(entry.get("command"))


def is_current_entry(entry):
    """Current shape: {type: "command", command: "..."} inside a matcher group."""
    return isinstance(entry, dict) and mentions_hook(entry.get("command"))


settings = {}
if os.path.exists(settings_file):
    try:
        with open(settings_file, encoding="utf-8") as f:
            settings = json.load(f)
    except json.JSONDecodeError as exc:
        print(f"  ERROR: {settings_file} is not valid JSON ({exc}).")
        print("  Left it untouched. Fix the file and run the installer again.")
        sys.exit(1)

if not isinstance(settings, dict):
    print(f"  ERROR: {settings_file} does not contain a JSON object. Left it untouched.")
    sys.exit(1)

hooks = settings.get("hooks")
if hooks is None:
    hooks = {}
elif not isinstance(hooks, dict):
    print("  ERROR: 'hooks' in settings.json is not an object. Left it untouched.")
    sys.exit(1)

found_current = False
found_legacy = False
cleaned = {}

for event, groups in list(hooks.items()):
    if not isinstance(groups, list):
        cleaned[event] = groups
        continue
    kept = []
    for group in groups:
        if is_legacy_entry(group):
            found_legacy = True
            continue
        if isinstance(group, dict) and isinstance(group.get("hooks"), list):
            inner = []
            for handler in group["hooks"]:
                if isinstance(handler, str) and mentions_hook(handler):
                    found_legacy = True
                    continue
                if is_current_entry(handler):
                    if event == "Stop":
                        found_current = True
                    elif event == "stop":
                        found_legacy = True
                        continue
                inner.append(handler)
            if inner:
                group = dict(group, hooks=inner)
            elif group["hooks"]:
                continue
        kept.append(group)
    if kept:
        cleaned[event] = kept

settings["hooks"] = cleaned
hooks = cleaned

changed = False
if found_legacy:
    print("  Removed an old-format voice-hook entry (lowercase 'stop' or a bare command object).")

if not found_current:
    hooks.setdefault("Stop", []).append(
        {"hooks": [{"type": "command", "timeout": timeout_seconds, "command": hook_cmd}]}
    )
    changed = True
    print("  Added the Stop hook to settings.json")
elif found_legacy:
    changed = True
    print("  Voice hook already configured; cleaned the old entry")

if not changed:
    print("  Voice hook already configured in settings.json")

if changed:
    directory = os.path.dirname(settings_file) or "."
    mode = os.stat(settings_file).st_mode & 0o777 if os.path.exists(settings_file) else None
    fd, tmp_path = tempfile.mkstemp(dir=directory, prefix=".settings-", suffix=".json")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(settings, f, indent=2)
            f.write("\n")
        if mode is not None:
            os.chmod(tmp_path, mode)
        os.replace(tmp_path, settings_file)
    except BaseException:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)
        raise
PYCONFIG

echo ""
echo "Installation complete!"
echo "======================"
echo ""
echo "Usage:"
echo "  /voice         - Toggle voice notifications on/off in Claude Code"
echo "  The hook speaks a summary when Claude finishes responding, once enabled."
echo ""
echo "To also use it with OpenAI Codex, add this line to ~/.codex/config.toml,"
echo "replacing /Users/YOU with your home directory (Codex does not expand ~):"
echo '  notify = ["/Users/YOU/.claude/hooks/voice-hook.sh"]'
echo ""
