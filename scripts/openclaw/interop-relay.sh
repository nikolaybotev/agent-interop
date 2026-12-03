#!/bin/bash
# Interop relay: find notes stranded in an inbound lane and wake agent:main:main
# with the message a peer would have sent.
#
# Deterministic: no model, no memory, no state. One batched message per run.
# Spec: docs/SPEC.md §4.
#
# Usage: interop-relay.sh [--dry-run]
# Exit: 0 scan ok (whether or not notes were found), 2 scan failed.

set -uo pipefail
ROOT="$HOME/interop"
LOG="$ROOT/logs/interop-relay.log"
# Only names of this exact shape are ever embedded in the wake prompt.
SAFE_BASENAME='^[0-9]{8}-[0-9]{4}-[A-Za-z0-9._-]+\.md$'
echo "$(date -Is) start args=$*" >> "$LOG"

MIN_AGE=120
SESSION_KEY=agent:main:main
DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1

[ -d "$ROOT" ] || { echo "interop root missing: $ROOT" >&2; exit 2; }

shopt -s nullglob
now=$(date +%s)
lines=()

for f in "$ROOT"/from-*/*.md; do
    m=$(stat -c %Y "$f" 2>/dev/null) || { echo "stat failed: $f" >&2; exit 2; }
    age=$(( now - m ))
    [ "$age" -lt "$MIN_AGE" ] && continue

    base=$(basename "$f")
    if ! [[ $base =~ $SAFE_BASENAME ]]; then
        echo "$(date -Is) skipped unsafe name in lane: $(printf %q "$base" | cut -c1-120)" >> "$LOG"
        continue
    fi
    lane=$(basename "$(dirname "$f")")     # from-<peer>
    [[ $lane =~ ^from-[A-Za-z0-9._-]+$ ]] || continue
    peer=${lane#from-}                      # <peer>

    lines+=("[relay] New signed note in $f (plus .sha256 and .sig sidecars). Please read the note in $lane/.")
done

echo "$(date -Is) run notes=${#lines[@]} dry=$DRY" >> "$LOG"
[ "${#lines[@]}" -eq 0 ] && exit 0

msg=$(printf '%s\n' "${lines[@]}")

if [ "$DRY" = "1" ]; then
    printf '%s\n' "$msg"
    exit 0
fi

# Wakes the main session; the turn it starts reads, handles and files the note,
# and is responsible for telling the user in its own words.
# Fire and forget: the wake must never block the schedule while a turn is busy.
OPENCLAW_BIN=$(command -v openclaw || echo "$HOME/.npm-global/bin/openclaw")
printf '%s\n' "$msg" | nohup "$OPENCLAW_BIN" agent --session-key "$SESSION_KEY" --message-file - \
    >> "$LOG" 2>&1 &
disown 2>/dev/null || true
echo "$(date -Is) wake dispatched notes=${#lines[@]}" >> "$LOG"
exit 0