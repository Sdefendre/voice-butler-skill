#!/bin/bash
# Voice notification hook for Claude Code, OpenAI Codex, and Gemini CLI
# Configurable TTS: Pocket TTS (fast) or Kokoro (British butler voice)
# Set CLAUDE_TTS_MODEL=kokoro for the British butler voice

set -u

[ ! -f "$HOME/.claude/voice-enabled" ] && exit 0

PYTHON="${VOICE_BUTLER_PYTHON:-/opt/homebrew/bin/python3.11}"
if [ ! -x "$PYTHON" ] && ! command -v "$PYTHON" >/dev/null 2>&1; then
    PYTHON="$(command -v python3 || true)"
fi
[ -z "$PYTHON" ] && exit 0

TMPFILE=$(mktemp)

# Handle input from either command arg (Codex) or stdin (Claude Code / Gemini CLI)
if [ -n "${1:-}" ] && [ "$1" != "-" ]; then
    printf '%s\n' "$1" > "$TMPFILE"
else
    cat > "$TMPFILE"
fi

run_voice_worker() {
    local input_file="$1"

    "$PYTHON" - "$input_file" << 'PY'
import datetime
import json
import os
import random
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import traceback

TTS_MODEL = os.environ.get("CLAUDE_TTS_MODEL", "pocket").lower()
POCKET_VOICE = os.environ.get("CLAUDE_POCKET_VOICE", "jean")
KOKORO_VOICE = os.environ.get("CLAUDE_KOKORO_VOICE", "bm_george")
KOKORO_SPEED = float(os.environ.get("CLAUDE_KOKORO_SPEED", "1.3"))
# Kokoro already speeds up generation via CLAUDE_KOKORO_SPEED, so default playback
# speed to 1.0 for kokoro and 1.5 for pocket unless explicitly overridden.
DEFAULT_PLAYBACK_SPEED = "1.0" if TTS_MODEL == "kokoro" else "1.5"
PLAYBACK_SPEED = float(os.environ.get("CLAUDE_PLAYBACK_SPEED", DEFAULT_PLAYBACK_SPEED))
MAX_SUMMARY_WORDS = int(os.environ.get("CLAUDE_SUMMARY_WORDS", "100"))
DRY_RUN = os.environ.get("VOICE_BUTLER_DRY_RUN", "").lower() in ("1", "true", "yes")

CLAUDE_DIR = os.path.expanduser("~/.claude")
DEBUG = os.path.exists(os.path.join(CLAUDE_DIR, "voice-debug"))
LOG_FILE = os.path.join(CLAUDE_DIR, "voice-hook.log")
PID_FILE = os.path.join(CLAUDE_DIR, "voice-hook.pid")


def debug(msg):
    if DEBUG:
        os.makedirs(CLAUDE_DIR, exist_ok=True)
        with open(LOG_FILE, "a", encoding="utf-8") as f:
            f.write(f"[{datetime.datetime.now().isoformat()}] {msg}\n")


BUTLER_CLOSERS = {
    "default": [
        "Will there be anything else?",
        "Shall I attend to anything further?",
        "Is there anything more you require?",
        "At your service should you need more.",
        "Do let me know if you need anything else.",
        "I remain at your disposal.",
        "Anything else I can assist with?",
    ],
    "file_created": [
        "The file awaits your review.",
        "You'll find it ready for you.",
        "Shall I make any adjustments?",
        "Do review it at your leisure.",
    ],
    "file_edited": [
        "The changes have been applied.",
        "Shall I refine it further?",
        "Do let me know if it needs adjustment.",
    ],
    "error_fixed": [
        "The issue has been resolved.",
        "That should sort things out.",
        "Shall I run any tests to confirm?",
    ],
    "search": [
        "Shall I dig deeper?",
        "Would you like more details on any of these?",
        "I can investigate further if needed.",
    ],
}


def get_closer(text):
    text_lower = text.lower() if text else ""
    if any(w in text_lower for w in ["created", "wrote", "written", "new file"]):
        return random.choice(BUTLER_CLOSERS["file_created"])
    if any(w in text_lower for w in ["edited", "updated", "modified", "changed"]):
        return random.choice(BUTLER_CLOSERS["file_edited"])
    if any(w in text_lower for w in ["fixed", "resolved", "corrected", "error", "bug"]):
        return random.choice(BUTLER_CLOSERS["error_fixed"])
    if any(w in text_lower for w in ["found", "search", "results", "matches", "located"]):
        return random.choice(BUTLER_CLOSERS["search"])
    return random.choice(BUTLER_CLOSERS["default"])


def strip_inline_markdown(text):
    for pat, rep in [
        (r"`([^`]+)`", r"\1"),
        (r"\[([^\]]+)\]\([^)]+\)", r"\1"),
        (r"\*\*([^*]+)\*\*", r"\1"),
        (r"__([^_]+)__", r"\1"),
        (r"\*([^*]+)\*", r"\1"),
        (r"_([^_]+)_", r"\1"),
        (r"^#+\s+", ""),
    ]:
        text = re.sub(pat, rep, text, flags=re.MULTILINE)
    return text


def truncate_words(text, max_words):
    words = text.split()
    if len(words) <= max_words:
        return text
    truncated = " ".join(words[:max_words]).rstrip(",;:")
    if truncated and truncated[-1] not in ".!?":
        truncated += "."
    return truncated


def summarize(text, max_words=None):
    """Build a concise spoken summary within max_words."""
    if max_words is None:
        max_words = MAX_SUMMARY_WORDS

    if not text or len(text.strip()) < 10:
        return "Done."

    # Remove fenced code blocks before any list or sentence parsing
    text = re.sub(r"```[\s\S]*?```", "", text)

    # Skip redundant tool-related preamble text
    skip_patterns = [
        r"Let me (?:read|check|look at|search|run|examine|inspect|review).*?\.",
        r"I'll (?:read|check|look at|search|run|examine|inspect|review).*?\.",
        r"Reading (?:the )?file.*?\.",
        r"Searching (?:for|the).*?\.",
        r"Looking at.*?\.",
        r"Let me (?:first )?(?:understand|see|find).*?\.",
        r"I can see (?:that )?.*?\.",
        r"Based on (?:the|my).*?\.",
    ]
    for pat in skip_patterns:
        text = re.sub(pat, "", text, flags=re.IGNORECASE)

    # Strip inline markdown before list or sentence extraction
    text = strip_inline_markdown(text)

    # Handle bullet or numbered lists cleanly while enforcing max_words
    for block_pat, item_pat in [
        (r"(.*?:)?\s*\n?((?:^\s*[-*•]\s+.+\n?)+)", r"^\s*[-*•]\s+(.+?)$"),
        (r"(.*?:)?\s*\n?((?:^\s*\d+[.)]\s+.+\n?)+)", r"^\s*\d+[.)]\s+(.+?)$"),
    ]:
        match = re.search(block_pat, text, re.MULTILINE)
        if not match:
            continue
        prefix = (match.group(1) or "").strip()
        items = re.findall(item_pat, match.group(2), re.MULTILINE)
        items = [re.sub(r"\s+", " ", item).strip().rstrip(".") for item in items if item.strip()]
        if not items:
            continue

        selected = []
        word_budget = max_words - (len(prefix.split()) if prefix and len(prefix.split()) <= 4 else 0)
        used_words = 0
        for item in items:
            item_words = len(item.split())
            if selected and used_words + item_words > word_budget:
                break
            selected.append(item)
            used_words += item_words

        if len(selected) == 1:
            list_summary = selected[0]
        elif len(selected) == 2:
            list_summary = f"{selected[0]} and {selected[1]}"
        else:
            list_summary = ", ".join(selected[:-1]) + f", and {selected[-1]}"

        if prefix and len(prefix.split()) <= 4:
            result = f"{prefix} {list_summary}."
        else:
            result = list_summary[0].upper() + list_summary[1:] + "."
        return truncate_words(result, max_words)

    text = re.sub(r"^[-*•]\s+", "", text, flags=re.MULTILINE)
    text = re.sub(r"\n+", " ", text)
    text = re.sub(r"\s+", " ", text).strip()
    if not text:
        return "Task completed."

    sentences = re.split(r"(?<=[.!?])\s+", text)
    sentences = [s.strip() for s in sentences if s.strip() and len(s) > 5]
    if not sentences:
        return "Task completed."

    action_patterns = [
        r"\b(created|wrote|generated|added|implemented)\b",
        r"\b(edited|updated|modified|changed|refactored)\b",
        r"\b(fixed|resolved|corrected|repaired)\b",
        r"\b(deleted|removed|cleared)\b",
        r"\b(found|located|discovered|identified)\b",
        r"\b(installed|configured|set up)\b",
        r"\b(tested|verified|confirmed|validated)\b",
        r"\b(moved|renamed|copied)\b",
        r"\b(pushed|committed|deployed|merged)\b",
        r"\b(completed|finished|done)\b",
    ]

    def score_sentence(sent):
        sent_lower = sent.lower()
        score = 0
        for i, pattern in enumerate(action_patterns):
            if re.search(pattern, sent_lower):
                score += (len(action_patterns) - i) * 10
        if re.search(r"[\w/]+\.\w+", sent):
            score += 5
        if sent.endswith("?") or "would you like" in sent_lower or "let me know" in sent_lower:
            score -= 20
        return score

    scored = [(score_sentence(s), i, s) for i, s in enumerate(sentences)]
    scored.sort(key=lambda x: (-x[0], x[1]))

    summary_sentences = []
    word_count = 0
    for score, idx, sent in scored:
        if score < 0:
            continue
        sent_words = len(sent.split())
        if word_count + sent_words <= max_words:
            summary_sentences.append((idx, sent))
            word_count += sent_words
        if word_count >= max_words * 0.8:
            break

    if not summary_sentences:
        summary_sentences = [(0, sentences[0])]

    summary_sentences.sort(key=lambda x: x[0])
    summary = " ".join(s for _, s in summary_sentences)
    summary = truncate_words(summary, max_words)

    if summary and summary[-1] not in ".!?":
        summary += "."

    return summary


def detect_platform(data):
    """Detect if input is from Codex, Gemini CLI, or Claude Code."""
    if "last-assistant-message" in data or "last_assistant_message" in data:
        return "codex"
    if data.get("type") == "agent-turn-complete":
        return "codex"
    if "prompt_response" in data:
        return "gemini"
    if data.get("transcript_path"):
        return "claude"
    return "unknown"


def get_assistant_message(data):
    """Extract assistant message from Claude Code, Codex, or Gemini CLI format."""
    if "last-assistant-message" in data:
        return data["last-assistant-message"]
    if "last_assistant_message" in data:
        return data["last_assistant_message"]
    if data.get("type") == "agent-turn-complete":
        return data.get("last-assistant-message", "") or data.get("last_assistant_message", "")
    if data.get("prompt_response"):
        return data["prompt_response"]

    tp = data.get("transcript_path", "")
    if tp and os.path.exists(tp):
        last_message_texts = []
        with open(tp, encoding="utf-8") as f:
            for line in f:
                try:
                    e = json.loads(line.strip())
                    if e.get("type") == "assistant":
                        entry_texts = []
                        for b in e.get("message", {}).get("content", []):
                            if isinstance(b, dict) and b.get("type") == "text" and b.get("text", "").strip():
                                entry_texts.append(b["text"].strip())
                        if entry_texts:
                            last_message_texts = entry_texts
                except Exception:
                    pass
        if last_message_texts:
            result = " ".join(last_message_texts)
            debug(f"Extracted message: {result[:200]}...")
            return result

    debug("No assistant message found")
    return None


def stop_previous_playback():
    if not os.path.exists(PID_FILE):
        return
    try:
        with open(PID_FILE, encoding="utf-8") as f:
            old_pid = int(f.read().strip())
        if old_pid != os.getpid():
            os.kill(old_pid, signal.SIGTERM)
    except (ValueError, ProcessLookupError, PermissionError, OSError):
        pass


def play_command(cmd):
    stop_previous_playback()
    os.makedirs(CLAUDE_DIR, exist_ok=True)
    proc = subprocess.Popen(cmd)
    try:
        with open(PID_FILE, "w", encoding="utf-8") as f:
            f.write(str(proc.pid))
        proc.wait()
    finally:
        try:
            if os.path.exists(PID_FILE):
                with open(PID_FILE, encoding="utf-8") as f:
                    if f.read().strip() == str(proc.pid):
                        os.unlink(PID_FILE)
        except OSError:
            pass


def speak_fallback(text):
    if shutil.which("say"):
        play_command(["say", "-v", "Daniel", text])


def generate_tts(text, output_prefix):
    """Generate TTS audio using the active Python interpreter."""
    if TTS_MODEL == "kokoro":
        debug(f"Using Kokoro ({KOKORO_VOICE})")
        return subprocess.run(
            [
                sys.executable,
                "-m",
                "mlx_audio.tts.generate",
                "--model",
                "mlx-community/Kokoro-82M-bf16",
                "--text",
                text,
                "--voice",
                KOKORO_VOICE,
                "--lang_code",
                "b",
                "--speed",
                str(KOKORO_SPEED),
                "--file_prefix",
                output_prefix,
            ],
            capture_output=True,
            text=True,
        )
    debug(f"Using Pocket TTS ({POCKET_VOICE})")
    return subprocess.run(
        [
            sys.executable,
            "-m",
            "mlx_audio.tts.generate",
            "--model",
            "mlx-community/pocket-tts",
            "--text",
            text,
            "--voice",
            POCKET_VOICE,
            "--file_prefix",
            output_prefix,
        ],
        capture_output=True,
        text=True,
    )


try:
    input_file = sys.argv[1]
    debug(f"Starting voice hook with input: {input_file}")

    with open(input_file, encoding="utf-8") as f:
        data = json.load(f)

    platform = detect_platform(data)
    debug(f"Detected platform: {platform}")

    last = get_assistant_message(data)
    if last:
        summary = summarize(last)
        closer = get_closer(last)
        summary_text = f"{summary} {closer}"
        debug(f"Summary: {summary}")
        debug(f"Closer: {closer}")
    else:
        summary = ""
        closer = get_closer("")
        summary_text = closer
        debug(f"No message, using fallback: {summary_text}")

    if DRY_RUN:
        print(
            json.dumps(
                {
                    "platform": platform,
                    "model": TTS_MODEL,
                    "playback_speed": PLAYBACK_SPEED,
                    "python": sys.executable,
                    "summary": summary,
                    "closer": closer,
                    "spoken": summary_text,
                }
            )
        )
        sys.exit(0)

    tmp_dir = tempfile.mkdtemp()
    try:
        summary_prefix = os.path.join(tmp_dir, "summary")
        result = generate_tts(summary_text, summary_prefix)
        summary_file = f"{summary_prefix}_000.wav"

        if result.returncode == 0 and os.path.exists(summary_file) and shutil.which("afplay"):
            debug(f"Playing audio at {PLAYBACK_SPEED}x")
            play_command(["afplay", "-r", str(PLAYBACK_SPEED), summary_file])
        else:
            debug(f"TTS failed (rc={result.returncode}): {result.stderr}")
            speak_fallback(summary_text)
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)

except Exception as e:
    debug(f"Exception: {type(e).__name__}: {e}")
    debug(traceback.format_exc())
    if not DRY_RUN:
        speak_fallback("Task complete, sir.")
PY
}

# Run synchronously in dry-run or explicit sync mode; otherwise detach so the CLI never blocks.
if [ -n "${VOICE_BUTLER_DRY_RUN:-}" ] || [ -n "${VOICE_BUTLER_SYNC:-}" ]; then
    trap 'rm -f "$TMPFILE"' EXIT
    run_voice_worker "$TMPFILE"
else
    (
        trap 'rm -f "$TMPFILE"' EXIT
        run_voice_worker "$TMPFILE"
    ) >/dev/null 2>&1 &
fi

exit 0
