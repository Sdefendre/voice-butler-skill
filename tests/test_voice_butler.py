import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
HOOK_PATH = REPO_ROOT / "hooks" / "voice-hook.sh"
INSTALL_PATH = REPO_ROOT / "scripts" / "install.sh"
UNINSTALL_PATH = REPO_ROOT / "scripts" / "uninstall.sh"


class VoiceHookTests(unittest.TestCase):
    def setUp(self):
        self.tmp_home = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp_home.name)
        (self.home / ".claude").mkdir(parents=True, exist_ok=True)
        (self.home / ".claude" / "voice-enabled").touch()

    def tearDown(self):
        self.tmp_home.cleanup()

    def run_hook(self, payload, *, as_arg=False, extra_env=None):
        env = os.environ.copy()
        env["HOME"] = str(self.home)
        env["VOICE_BUTLER_PYTHON"] = sys.executable
        env["VOICE_BUTLER_DRY_RUN"] = "1"
        env.pop("CLAUDE_TTS_MODEL", None)
        env.pop("CLAUDE_PLAYBACK_SPEED", None)
        env.pop("CLAUDE_SUMMARY_WORDS", None)
        if extra_env:
            env.update(extra_env)

        raw = json.dumps(payload)
        if as_arg:
            proc = subprocess.run(
                ["bash", str(HOOK_PATH), raw],
                env=env,
                capture_output=True,
                text=True,
                check=True,
            )
        else:
            proc = subprocess.run(
                ["bash", str(HOOK_PATH)],
                input=raw,
                env=env,
                capture_output=True,
                text=True,
                check=True,
            )
        return json.loads(proc.stdout) if proc.stdout.strip() else None

    def test_exits_quietly_when_disabled(self):
        (self.home / ".claude" / "voice-enabled").unlink()
        result = self.run_hook({"last-assistant-message": "Fixed auth.ts."}, as_arg=True)
        self.assertIsNone(result)

    def test_respects_voice_butler_python_and_codex_payload(self):
        result = self.run_hook(
            {"last-assistant-message": "Fixed the login timeout bug in src/auth.ts."},
            as_arg=True,
        )
        self.assertEqual(result["platform"], "codex")
        self.assertEqual(Path(result["python"]).resolve(), Path(sys.executable).resolve())
        self.assertIn("Fixed the login timeout bug in src/auth.ts.", result["summary"])

    def test_detects_gemini_payload(self):
        result = self.run_hook({"prompt_response": "Created a new migration file in db/001.sql."})
        self.assertEqual(result["platform"], "gemini")
        self.assertIn("Created a new migration file in db/001.sql.", result["summary"])

    def test_detects_claude_transcript_jsonl(self):
        transcript = self.home / "transcript.jsonl"
        entries = [
            {"type": "user", "message": {"content": "Fix it"}},
            {
                "type": "assistant",
                "message": {
                    "content": [
                        {"type": "text", "text": "Updated hooks/voice-hook.sh and ran the tests."}
                    ]
                },
            },
        ]
        transcript.write_text("\n".join(json.dumps(e) for e in entries) + "\n", encoding="utf-8")
        result = self.run_hook({"transcript_path": str(transcript)})
        self.assertEqual(result["platform"], "claude")
        self.assertIn("Updated hooks/voice-hook.sh", result["summary"])

    def test_claude_transcript_ignores_trailing_tool_use_only_assistant_entry(self):
        transcript = self.home / "transcript_tool.jsonl"
        entries = [
            {"type": "user", "message": {"content": "Fix it"}},
            {
                "type": "assistant",
                "message": {
                    "content": [
                        {"type": "text", "text": "Fixed the auth timeout in server.py."}
                    ]
                },
            },
            {
                "type": "assistant",
                "message": {
                    "content": [
                        {"type": "tool_use", "name": "Bash", "input": {"command": "pytest"}}
                    ]
                },
            },
        ]
        transcript.write_text("\n".join(json.dumps(e) for e in entries) + "\n", encoding="utf-8")
        result = self.run_hook({"transcript_path": str(transcript)})
        self.assertEqual(result["platform"], "claude")
        self.assertIn("Fixed the auth timeout in server.py.", result["summary"])

    def test_bullet_list_strips_markdown_and_enforces_word_limit(self):
        msg = (
            "Here is what changed:\n"
            "```python\n- not a real bullet\n```\n"
            "- Updated **`hooks/voice-hook.sh`** with [docs](https://example.com) and lots of extra words\n"
            "- Added `scripts/uninstall.sh` for clean removal of all installed files and settings\n"
            "- Added a third very long bullet item that should exceed a tiny word budget easily\n"
        )
        result = self.run_hook(
            {"last-assistant-message": msg},
            as_arg=True,
            extra_env={"CLAUDE_SUMMARY_WORDS": "15"},
        )
        summary = result["summary"]
        self.assertNotIn("**", summary)
        self.assertNotIn("`", summary)
        self.assertNotIn("https://example.com", summary)
        self.assertNotIn("not a real bullet", summary)
        self.assertLessEqual(len(summary.split()), 15)

    def test_kokoro_defaults_playback_speed_to_1x(self):
        result = self.run_hook(
            {"last-assistant-message": "Completed the refactor."},
            as_arg=True,
            extra_env={"CLAUDE_TTS_MODEL": "kokoro"},
        )
        self.assertEqual(result["model"], "kokoro")
        self.assertEqual(result["playback_speed"], 1.0)

    def test_pocket_defaults_playback_speed_to_1_5x(self):
        result = self.run_hook(
            {"last-assistant-message": "Completed the refactor."},
            as_arg=True,
        )
        self.assertEqual(result["model"], "pocket")
        self.assertEqual(result["playback_speed"], 1.5)

    def test_cleans_up_temp_input_file_without_stderr(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            env = os.environ.copy()
            env["HOME"] = str(self.home)
            env["TMPDIR"] = tmp_dir
            env["VOICE_BUTLER_PYTHON"] = sys.executable
            env["VOICE_BUTLER_DRY_RUN"] = "1"
            proc = subprocess.run(
                ["bash", str(HOOK_PATH), json.dumps({"last-assistant-message": "Fixed cleanup."})],
                env=env,
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertEqual(proc.stderr, "")
            self.assertEqual(list(Path(tmp_dir).iterdir()), [])


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.tmp_home = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp_home.name)

    def tearDown(self):
        self.tmp_home.cleanup()

    def env(self):
        env = os.environ.copy()
        env["HOME"] = str(self.home)
        env["VOICE_BUTLER_PYTHON"] = sys.executable
        return env

    def test_install_idempotent_and_uninstall_preserves_other_hooks(self):
        claude_dir = self.home / ".claude"
        claude_dir.mkdir(parents=True, exist_ok=True)
        # Seed legacy skill dir + an existing unrelated hook + a legacy voice hook
        (claude_dir / "skills" / "voice-butler").mkdir(parents=True, exist_ok=True)
        (claude_dir / "skills" / "voice-butler" / "SKILL.md").write_text("old", encoding="utf-8")
        settings_path = claude_dir / "settings.json"
        settings_path.write_text(
            json.dumps(
                {
                    "hooks": {
                        "Stop": [
                            {"hooks": [{"type": "command", "command": "echo keep-me"}]},
                            {"command": "~/.claude/hooks/voice-hook.sh", "timeout": 120},
                        ]
                    }
                }
            ),
            encoding="utf-8",
        )

        subprocess.run(["bash", str(INSTALL_PATH)], env=self.env(), check=True, capture_output=True)
        # Re-run to verify idempotency
        subprocess.run(["bash", str(INSTALL_PATH)], env=self.env(), check=True, capture_output=True)

        self.assertTrue((claude_dir / "hooks" / "voice-hook.sh").is_file())
        self.assertTrue((claude_dir / "skills" / "voice" / "SKILL.md").is_file())
        self.assertFalse((claude_dir / "skills" / "voice-butler").exists())

        settings = json.loads(settings_path.read_text(encoding="utf-8"))
        stop_groups = settings["hooks"]["Stop"]
        self.assertEqual(len(stop_groups), 2)
        commands = [h["command"] for g in stop_groups for h in g["hooks"]]
        self.assertEqual(commands, ["echo keep-me", "$HOME/.claude/hooks/voice-hook.sh"])

        # Uninstall should remove only the voice hook and leave 'echo keep-me' untouched
        subprocess.run(["bash", str(UNINSTALL_PATH)], env=self.env(), check=True, capture_output=True)

        self.assertFalse((claude_dir / "hooks" / "voice-hook.sh").exists())
        self.assertFalse((claude_dir / "skills" / "voice").exists())
        settings_after = json.loads(settings_path.read_text(encoding="utf-8"))
        commands_after = [h["command"] for g in settings_after["hooks"]["Stop"] for h in g["hooks"]]
        self.assertEqual(commands_after, ["echo keep-me"])

    def test_install_migrates_lowercase_stop_and_drops_empty_legacy_groups(self):
        claude_dir = self.home / ".claude"
        claude_dir.mkdir(parents=True, exist_ok=True)
        settings_path = claude_dir / "settings.json"
        settings_path.write_text(
            json.dumps(
                {
                    "hooks": {
                        "stop": [
                            {
                                "hooks": [
                                    {"type": "command", "command": "$HOME/.claude/hooks/voice-hook.sh"}
                                ]
                            }
                        ],
                        "Stop": [{"hooks": ["$HOME/.claude/hooks/voice-hook.sh"]}],
                    }
                }
            ),
            encoding="utf-8",
        )

        subprocess.run(["bash", str(INSTALL_PATH)], env=self.env(), check=True, capture_output=True)

        settings = json.loads(settings_path.read_text(encoding="utf-8"))
        self.assertNotIn("stop", settings["hooks"])
        self.assertEqual(len(settings["hooks"]["Stop"]), 1)
        self.assertEqual(
            settings["hooks"]["Stop"][0]["hooks"],
            [{"type": "command", "timeout": 120, "command": "$HOME/.claude/hooks/voice-hook.sh"}],
        )


if __name__ == "__main__":
    unittest.main()
