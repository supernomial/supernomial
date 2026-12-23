#!/bin/sh
# Supernomial plugin hook. Runs on this computer and sends nothing anywhere.
#   start  : session start. After any compaction, the after-compact note; otherwise the session start note.
#   prompt : each message. Local time and how full the chat is, and whether it has passed the handover line.
#   tool   : after each tool. The first time the chat passes the handover line, tell the agent once.
# prompt and tool speak only where Supernomial's agent works in this chat (its instructions were fetched, read from the
# transcript); elsewhere, and in cloud chats whose transcript is not on this machine, they stay silent.
# "Full" is measured against the size at which this chat is compacted, which differs by model (23 Dec 2026; it was 1M for
# every model, so on a smaller one the handover line never came). Sizes: Anthropic's help page on context windows.
LIMIT=60
DIR="${CLAUDE_PLUGIN_ROOT}/hooks"
IN=$(cat)
field() { printf '%s' "$IN" | tr ',{}' '\n\n\n' | sed -n "s/^ *\"$1\" *: *\"\([^\"]*\)\".*/\1/p" | head -n 1; }
TP=$(field transcript_path); SID=$(field session_id); SRC=$(field source)
MARK="${TMPDIR:-/tmp}/supernomial-handover-${SID:-none}"
ours() { [ -n "$TP" ] && [ -f "$TP" ] && grep -q 'get_instructions' "$TP"; }
num() { v=$(printf '%s' "$U" | sed -n "s/.*\"$1\":\([0-9]*\).*/\1/p"); echo "${v:-0}"; }
# the last answer of this chat itself: a team member's own answers, and the note that one has finished (it carries a "usage" too), are not it
last() { tail -n 400 "$TP" | grep '"usage":{[^}]*"input_tokens"' | grep -v '"isSidechain":true' | tail -n 1; }
window() {
  M=$(last | grep -o '"model" *: *"claude-[^"]*"' | tail -n 1 | sed 's/.*"\(claude-[^"]*\)"/\1/; s/\[.*//; s/-20[0-9]\{6\}$//')
  case "$M" in
    claude-opus-4-6|claude-sonnet-4-*|claude-haiku-4-*) W=200000 ;;
    claude-opus-*|claude-fable-*) W=1000000 ;;
    *) W=500000 ;; # Sonnet 5 and Haiku 5; a model we do not know: rather early than never
  esac
  # the platform names the model's own size after a tool; a smaller one than ours wins, and is kept for the next message
  S=$(printf '%s' "$IN" | tr ',{}' '\n\n\n' | sed -n 's/^ *"context_window_size" *: *\([0-9][0-9]*\).*/\1/p' | head -n 1)
  if [ -n "$S" ]; then printf '%s' "$S" > "$MARK-window"; elif [ -f "$MARK-window" ]; then S=$(cat "$MARK-window"); fi
  [ -n "$S" ] && [ "$S" -ge 100000 ] && [ "$S" -lt "$W" ] && W=$S
  # Claude Code in the terminal compacts near 400,000 unless the person chose another size for this model
  if [ "$CLAUDE_CODE_ENTRYPOINT" = "cli" ]; then
    A=$(sed -n "/\"$M\"/,/}/p" "$HOME/.claude/settings.json" 2>/dev/null | sed -n 's/.*"autoCompactWindow" *: *\([0-9][0-9]*\).*/\1/p' | head -n 1)
    A=${A:-400000}; [ "$A" -ge 100000 ] && [ "$A" -lt "$W" ] && W=$A
  fi
  echo "$W"
}
pct() {
  U=$(last | grep -o '"usage":{[^}]*"input_tokens"[^}]*}' | tail -n 1)
  [ -n "$U" ] || return 1
  WINDOW=$(window)
  echo $(( ( $(num input_tokens) + $(num cache_creation_input_tokens) + $(num cache_read_input_tokens) ) * 100 / WINDOW ))
}
case "$1" in
  start)
    # every compaction gets the note, ours or not: in a cloud chat the transcript is not on this machine (19 Nov),
    # so the note itself says it applies only where our agent was working
    if [ "$SRC" = "compact" ]; then cat "$DIR/after-compact.md"; else cat "$DIR/session-start.md"; fi ;;
  prompt)
    ours || exit 0
    P=$(pct) || P=""
    # no hold: Cowork holds a message silently, whatever the reason says (tested 5 Nov); the brief makes the agent say it
    printf 'Supernomial: local time %s.' "$(date '+%Y-%m-%d %H:%M %Z')"
    [ -n "$P" ] && printf ' This chat is %s%% full.' "$P"
    if [ -n "$P" ] && [ "$P" -ge "$LIMIT" ]; then : > "$MARK"; printf ' It has passed the handover line (%s%%).' "$LIMIT"; fi
    printf '\n' ;;
  tool)
    ours || exit 0
    [ -z "$(field agent_id)" ] || exit 0 # a tool of a team member: its size is not this chat's, and the note is for the main agent
    [ -f "$MARK" ] && exit 0
    P=$(pct) || exit 0
    if [ "$P" -ge "$LIMIT" ]; then
      : > "$MARK"
      printf 'Supernomial: this chat is %s%% full and has passed the handover line (%s%%).\n' "$P" "$LIMIT" >&2
      exit 2
    fi ;;
esac
exit 0
