#!/bin/bash
# Gets the AI tools OpenCam can use, and says what each one is. docs/AI.md has the whole list.
#   scripts/setup-ai.sh          shows what is missing, then asks before it gets anything
#   scripts/setup-ai.sh --check  only shows
#   scripts/setup-ai.sh --yes    doesn't ask
# Run it again at any time: what is already here is left alone.
set -euo pipefail

ASK=1 CHECK=0
for arg in "$@"; do
  case "$arg" in
    --check) CHECK=1 ;;
    --yes) ASK=0 ;;
    *) sed -n '2,6s/^# \{0,1\}//p' "$0"; exit 2 ;;
  esac
done

export PATH="$HOME/.local/bin:$HOME/.claude/local:/opt/homebrew/bin:/usr/local/bin:$PATH"
# Exact versions, because faster-whisper 1.2.1 can't open a file with the newest av.
PACKAGES=(faster-whisper==1.2.1 av==17.1.0 ctranslate2==4.8.0)
MODEL=small
WHISPER="$HOME/.footage/whisper"

[ "$(uname -s)" = Darwin ] || { echo "OpenCam is a Mac app, and so is this setup." >&2; exit 1; }

has() { command -v "$1" >/dev/null 2>&1; }

# The Python that has faster-whisper: ours, or a WhisperX one that was here before.
whisper_python() {
  local p
  for p in "$WHISPER/bin/python" "$HOME/.cache/whisperx-env/bin/python"; do
    if [ -x "$p" ] && "$p" -c 'import faster_whisper' >/dev/null 2>&1; then echo "$p"; return 0; fi
  done
  return 1
}

has_model() {
  local p
  p=$(whisper_python) || return 1
  "$p" -c "from faster_whisper import download_model; download_model('$MODEL', local_files_only=True)" >/dev/null 2>&1
}

signed_in() { claude auth status >/dev/null 2>&1; }

MISSING=()
line() { # name, 0 if it is here, what it is for, what it downloads
  if [ "$2" = 0 ]; then printf '  ok       %-18s %s\n' "$1" "$3"
  else printf '  missing  %-18s %s (%s)\n' "$1" "$3" "$4"; MISSING+=("$1"); fi
}
check() { if "$@" >/dev/null; then echo 0; else echo 1; fi; }

echo "The AI tools OpenCam can use on this Mac:"
echo
line "ffmpeg" "$(check has ffmpeg)" "takes the still pictures out of a clip" "from Homebrew"
line "uv" "$(check has uv)" "gets Python for Whisper" "from Homebrew"
line "faster-whisper" "$(check whisper_python)" "runs Whisper on your Mac" "about 190 MB"
line "Whisper $MODEL" "$(check has_model)" "writes down what is said in your footage" "about 480 MB"
line "Claude Code" "$(check has claude)" "Claude, with your own plan: titles, clean up, scripts" "from Homebrew"
echo
echo "Bark, which makes the transcripts of your takes, is downloaded by the app the first time it's used."
echo

if [ ${#MISSING[@]} -gt 0 ]; then
  if [ "$CHECK" = 1 ]; then echo "To get what is missing, run this again without --check."; exit 0; fi
  if [ "$ASK" = 1 ]; then
    read -r -p "Get what is missing? [y/N] " answer </dev/tty || answer=n
    case "$answer" in [yY]*) ;; *) echo "Nothing was changed."; exit 0 ;; esac
  fi
  if ! has brew && { ! has ffmpeg || ! has uv || ! has claude; }; then
    echo "Homebrew is needed first. Get it at https://brew.sh, then run this again." >&2
    exit 1
  fi
  has ffmpeg || brew install ffmpeg
  has uv || brew install uv
  if ! whisper_python >/dev/null; then
    uv venv --quiet --clear --python 3.12 "$WHISPER"
    uv pip install --quiet --python "$WHISPER/bin/python" "${PACKAGES[@]}"
  fi
  if ! has_model; then
    echo "Downloading Whisper $MODEL..."
    "$(whisper_python)" -c "from faster_whisper import download_model; download_model('$MODEL')"
    has_model || { echo "Whisper didn't download. Run this again." >&2; exit 1; }
  fi
  has claude || brew install --cask claude-code
  echo
fi

if has claude && ! signed_in; then
  echo "One thing left, and only you can do it: sign in to Claude. Run: claude auth login"
elif has claude; then
  echo "All set. Claude is signed in."
fi
