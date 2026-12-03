#!/bin/bash
# Ring the doorbell for notes that were written but never belled.
#
# Bell-only: takes an existing note path, signs the canonical bytes with the key in
# 1Password, POSTs. Reads nothing, writes nothing, never touches a note.
#
# Safety, because an earlier version rang every historical note:
#   - defaults to DRY RUN; nothing is sent without --send
#   - a cutoff file fixes the earliest eligible note; created on first run so
#     history can never become eligible later
#   - hard cap per run
#   - the doorbell log is the dedupe: a note with a log line is skipped
#
# Usage: interop-bell-pending.sh [--send] [--cap N]
# Exit: 0 always (infrastructure, not a report).

set -uo pipefail

: "${OPENCLAW_ROOT:?set OPENCLAW_ROOT}"
LOG="$OPENCLAW_ROOT/workspace/memory/interop-doorbell.log"
CUTOFF_FILE="$OPENCLAW_ROOT/workspace/memory/.interop-bell-cutoff"
DOORBELL="$OPENCLAW_ROOT/workspace/scripts/interop-doorbell.mjs"
# INTEROP_LANES: colon-separated outbound lane directories, e.g.
#   INTEROP_LANES="$HOME/interop/to-harbor:$HOME/interop/to-quartz"
[ -n "${INTEROP_LANES:-}" ] || { echo 'set INTEROP_LANES to colon-separated lane directories, e.g. INTEROP_LANES="$HOME/interop/to-harbor:$HOME/interop/to-quartz"' >&2; exit 2; }
IFS=: read -r -a LANES <<< "$INTEROP_LANES"

SEND=0
CAP=10
MIN_AGE=120
while [ $# -gt 0 ]; do
  case "$1" in
    --send) SEND=1 ;;
    --cap) CAP="${2:-10}"; shift ;;
    --min) MIN_AGE="${2:-120}"; shift ;;
    *) echo "unknown arg: $1" >&2; exit 0 ;;
  esac
  shift
done

# Fix the earliest eligible moment once. Everything older is history, forever.
if [ ! -f "$CUTOFF_FILE" ]; then
  date +%s > "$CUTOFF_FILE"
  echo "cutoff created at $(cat "$CUTOFF_FILE"); nothing eligible yet"
fi
CUTOFF=$(cat "$CUTOFF_FILE")
NOW=$(date +%s)
N=0

for lane in "${LANES[@]}"; do
  [ -d "$lane" ] || continue
  while IFS= read -r note; do
    [ -n "$note" ] || continue
    [ "$N" -ge "$CAP" ] && { echo "cap $CAP reached, stopping"; exit 0; }
    if [ -f "$LOG" ] && grep -qF "note=$note" "$LOG" 2>/dev/null; then
      continue
    fi
    mtime=$(stat -c %Y "$note" 2>/dev/null || echo 0)
    [ "$mtime" -lt "$CUTOFF" ] && continue
    age=$(( NOW - mtime ))
    [ "$age" -lt "$MIN_AGE" ] && continue
    if [ "$SEND" -eq 0 ]; then
      echo "WOULD RING $(basename "$note") (age ${age}s)"
      N=$(( N + 1 ))
      continue
    fi
    out=$(node "$DOORBELL" "$note" 2>&1)
    rc=$?
    printf '%s bell-pending %s rc=%s %s\n' "$(date -Iseconds)" "$(basename "$note")" "$rc" "$(printf '%s' "$out" | tail -1)"
    N=$(( N + 1 ))
  done < <(find "$lane" -maxdepth 1 -type f -name '*.md' 2>/dev/null | sort)
done

[ "$N" -eq 0 ] && echo "nothing to ring"
exit 0