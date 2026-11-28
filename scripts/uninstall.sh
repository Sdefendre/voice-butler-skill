#!/bin/bash
# Voice Butler Skill Uninstaller
# Removes the hook, /voice skill, state files, and settings.json entry.

set -euo pipefail

CONFIG_PYTHON="$(command -v python3 || true)"
if [ -z "$CONFIG_PYTHON" ]; then
    echo "ERROR: no python3 found, so settings.json cannot be updated." >&2
    exit 1
fi

CLAUDE_DIR="$HOME/.claude"
SETTINGS_FILE="$CLAUDE_DIR/settings.json"

echo "Uninstalling Voice Butler Skill..."
echo "=================================="

rm -f "$CLAUDE_DIR/hooks/voice-hook.sh" \
      "$CLAUDE_DIR/voice-enabled" \
      "$CLAUDE_DIR/voice-debug" \
      "$CLAUDE_DIR/voice-hook.pid" \
      "$CLAUDE_DIR/voice-hook.log"
rm -rf "$CLAUDE_DIR/skills/voice" "$CLAUDE_DIR/skills/voice-butler"

if [ -f "$SETTINGS_FILE" ]; then
    VOICE_BUTLER_SETTINGS="$SETTINGS_FILE" "$CONFIG_PYTHON" << 'PYCLEAN'
import json
import os
import sys
import tempfile

settings_file = os.environ["VOICE_BUTLER_SETTINGS"]


def mentions_hook(value):
    return isinstance(value, str) and "voice-hook.sh" in value


try:
    with open(settings_file, encoding="utf-8") as f:
        settings = json.load(f)
except json.JSONDecodeError as exc:
    print(f"  ERROR: {settings_file} is not valid JSON ({exc}). Left untouched.", file=sys.stderr)
    sys.exit(1)

if not isinstance(settings, dict) or not isinstance(settings.get("hooks"), dict):
    print("  No hooks object in settings.json.")
    sys.exit(0)

hooks = settings["hooks"]
removed = False
cleaned = {}

for event, groups in list(hooks.items()):
    if not isinstance(groups, list):
        cleaned[event] = groups
        continue
    kept_groups = []
    for group in groups:
        if isinstance(group, str) and mentions_hook(group):
            removed = True
            continue
        if isinstance(group, dict) and "hooks" not in group and mentions_hook(group.get("command")):
            removed = True
            continue
        if isinstance(group, dict) and isinstance(group.get("hooks"), list):
            kept_handlers = []
            for handler in group["hooks"]:
                if isinstance(handler, str) and mentions_hook(handler):
                    removed = True
                    continue
                if isinstance(handler, dict) and mentions_hook(handler.get("command")):
                    removed = True
                    continue
                kept_handlers.append(handler)
            if kept_handlers:
                kept_groups.append(dict(group, hooks=kept_handlers))
            elif group["hooks"]:
                removed = True
            else:
                kept_groups.append(group)
            continue
        kept_groups.append(group)
    if kept_groups:
        cleaned[event] = kept_groups

if not removed:
    print("  No voice-hook entry found in settings.json.")
    sys.exit(0)

if cleaned:
    settings["hooks"] = cleaned
else:
    settings.pop("hooks", None)

directory = os.path.dirname(settings_file) or "."
mode = os.stat(settings_file).st_mode & 0o777
fd, tmp_path = tempfile.mkstemp(dir=directory, prefix=".settings-", suffix=".json")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(settings, f, indent=2)
        f.write("\n")
    os.chmod(tmp_path, mode)
    os.replace(tmp_path, settings_file)
except BaseException:
    if os.path.exists(tmp_path):
        os.unlink(tmp_path)
    raise

print("  Removed voice-hook entry from settings.json.")
PYCLEAN
fi

echo ""
echo "Voice Butler Skill uninstalled."
echo "If you added 'notify' to ~/.codex/config.toml, remove that line manually."
