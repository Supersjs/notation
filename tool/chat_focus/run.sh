#!/bin/bash
# Tests whether the assistant follows the conversation, with a real model and your own key. Only a made-up note is sent.
#   tool/chat_focus/run.sh               asks for the service, the model and the key
#   RUNS=3 tool/chat_focus/run.sh        every question three times
#   ONLY=web-named,edit-that tool/...    only these questions
#   tool/chat_focus/run.sh save-key      asks for the key once and keeps it in ~/.config/notation-test/key, which only you can read
#   tool/chat_focus/run.sh forget-key    deletes it again
# Without a saved key it is asked for each time and kept nowhere.
set -euo pipefail
usual=
cd "$(dirname "$0")/../.."
command -v flutter >/dev/null || export PATH="$HOME/flutter/bin:$PATH"

saved="$HOME/.config/notation-test/key"
case "${1:-}" in
  save-key)
    read -rsp "API key (nothing shows while you paste): " key || true; echo
    [ -n "$key" ] || { echo "No key was given."; exit 1; }
    mkdir -p "$(dirname "$saved")"; chmod 700 "$(dirname "$saved")"
    (umask 077; printf %s "$key" > "$saved"); chmod 600 "$saved"
    echo "Saved. From now on the key is not asked for."; exit ;;
  forget-key) rm -f "$saved"; echo "The saved key is deleted."; exit ;;
esac

if [ "${FOCUS_DRY:-}" != 1 ]; then
  if [ -z "${FOCUS_URL:-}" ]; then
    echo "Which service?  1) Groq  2) OpenRouter  3) OpenAI  4) Ollama (ollama.com)  5) another address"
    read -rp "> " s
    case "$s" in
      1) FOCUS_URL=https://api.groq.com/openai/v1; usual=openai/gpt-oss-120b ;;
      2) FOCUS_URL=https://openrouter.ai/api/v1 ;;
      3) FOCUS_URL=https://api.openai.com/v1 ;;
      4) FOCUS_URL=https://ollama.com/v1 ;;
      5) read -rp "Address, up to /v1: " FOCUS_URL ;;
      *) echo "Please answer 1, 2, 3, 4 or 5."; exit 1 ;;
    esac
  fi
  [ -n "${FOCUS_MODEL:-}" ] || read -rp "Model, exactly as in the app's settings${usual:+ (Enter: $usual)}: " FOCUS_MODEL
  FOCUS_MODEL="${FOCUS_MODEL:-${usual:-}}"
  # (Groq allows few words a minute on its free plan: one question at a time)
  case "$FOCUS_URL" in *groq*) export FOCUS_PARALLEL="${FOCUS_PARALLEL:-1}" ;; esac
  if [ -s "$saved" ]; then
    FOCUS_KEY=$(<"$saved"); echo "Using the key in $saved"
  else
    read -rsp "API key (nothing shows while you paste): " FOCUS_KEY; echo
  fi
  [ -n "$FOCUS_MODEL" ] && [ -n "$FOCUS_KEY" ] || { echo "A model and a key are needed."; exit 1; }
  export FOCUS_URL FOCUS_MODEL FOCUS_KEY
fi

out="$HOME/notation-chat-test"; mkdir -p "$out"
export FOCUS_OUT="$out/$(date +%Y%m%d-%H%M%S).json" FOCUS_RUNS="${RUNS:-1}" FOCUS_ONLY="${ONLY:-}"
code=0; flutter test --no-pub --reporter expanded tool/chat_focus/focus_test.dart || code=$?
[ -s "$FOCUS_OUT" ] && echo "Details (without the key): $FOCUS_OUT"
exit $code
