#!/bin/bash
# interop-receive.sh — Ambassador-side gate for the peer's outbound lane (INTEROP_LANE, default to-ambassador).  Implemented and in use.
#
#   interop-receive.sh fetch        stage every note in the lane, run layer 1 then layer 2,
#                                   print accepted notes (verified bytes only), quarantine refused ones
#   interop-receive.sh file <name>  after the handler has acted on an ACCEPTED note: archive it on
#                                   the OpenClaw host (processed/<lane>/) and record the replay marker locally
#
# Exit: 0 all clear | 1 something was quarantined (announce it) | 2 fault: HALT and alert,
# never quarantine because of our own fault.  Pins/roster are the verifier defaults
# (/etc/interop/peers.json, /etc/interop/roster.json).
#
# Environment: INTEROP_HOST (required), INTEROP_PEER (default peer), INTEROP_LANE (default
# to-ambassador), INTEROP_SSH_KEY (default $HOME/.ssh/ambassador-interop_ed25519),
# INTEROP_SSH_USER (default interop-peer), INTEROP_STATE (default <script dir>/state).
#
# Self-test mode: INTEROP_SELFTEST=1 together with INTEROP_LOCAL_LANE (and optionally
# INTEROP_TEST_PINS / INTEROP_TEST_ROSTER) reads a local directory instead of the remote
# lane and skips the pin preflight. Without INTEROP_SELFTEST=1 those variables are ignored.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
STATE="${INTEROP_STATE:-$HERE/state}"
PEER="${INTEROP_PEER:-peer}"
REMOTE_ROOT='$HOME/interop'   # expanded by the remote shell
LANE_NAME="${INTEROP_LANE:-to-ambassador}"   # lane directory on the OpenClaw host that holds notes for us
[[ $LANE_NAME =~ ^[A-Za-z0-9._-]+$ ]] || { echo "INTEROP_LANE has unexpected characters: $LANE_NAME" >&2; exit 2; }
LANE="$REMOTE_ROOT/$LANE_NAME"
NAME_RE='^[A-Za-z0-9._-]+\.md$'
mkdir -p "$STATE"/{staging,accepted,processed/from-$PEER,quarantine/from-$PEER}

halt() { echo "HALT interop-receive: $1" >&2; exit 2; }
now_utc() { date -u +%Y-%m-%dT%H:%M:%SZ; }
# Untrusted text (verdicts carry peer-controlled strings): printable ASCII only, capped.
clean() { printf '%s' "$1" | LC_ALL=C tr -cd '[:print:]' | cut -c1-300; }
sha256_of() {   # hex digest of a local file, or "-" when it does not exist
  [ -e "$1" ] || { echo "-"; return 0; }
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

LOCAL_LANE=""; TEST_PINS=""; TEST_ROSTER=""
if [ "${INTEROP_SELFTEST:-}" = 1 ]; then
  echo "WARNING: INTEROP_SELFTEST=1 active; skipping SSH and /etc/interop pin preflight" >&2
  LOCAL_LANE="${INTEROP_LOCAL_LANE:?INTEROP_SELFTEST=1 needs INTEROP_LOCAL_LANE}"
  TEST_PINS="${INTEROP_TEST_PINS:-}"; TEST_ROSTER="${INTEROP_TEST_ROSTER:-}"
  SSH=(false)
else
  # Lane access: a dedicated, restricted account on the OpenClaw host. IdentitiesOnly, no agent.
  SSH_KEY="${INTEROP_SSH_KEY:-$HOME/.ssh/ambassador-interop_ed25519}"
  [ -f "$SSH_KEY" ] || halt "ssh key not found: $SSH_KEY (set INTEROP_SSH_KEY)"
  SSH=(ssh -i "$SSH_KEY" -o IdentitiesOnly=yes -o IdentityAgent=none -o BatchMode=yes -o ConnectTimeout=10 "${INTEROP_SSH_USER:-interop-peer}@${INTEROP_HOST:?set INTEROP_HOST to the OpenClaw host name}")
fi

# --- lane access: ssh to the OpenClaw host, or a local dir for the self-test ---------------------
lane_ls() {
  # List only *.md names. An empty lane is success (no names), not a listing failure.
  local listing
  if [ -n "$LOCAL_LANE" ]; then
    listing=$(cd "$LOCAL_LANE" && ls -1) || return 1
  else
    listing=$("${SSH[@]}" "cd $LANE && ls -1" < /dev/null) || return 1
  fi
  printf '%s\n' "$listing" | grep -v '^\.tmp-' | grep '\.md$' || true
}
lane_processed() {
  if [ -n "$LOCAL_LANE" ]; then ls -1 "$LOCAL_LANE/../processed-$LANE_NAME" 2>/dev/null || true
  else "${SSH[@]}" "ls -1 $REMOTE_ROOT/processed/$LANE_NAME 2>/dev/null || true" < /dev/null; fi
}
# lane_cat <name>: exit 0 = bytes on stdout, 3 = file absent, anything else = transport fault.
lane_cat() {
  if [ -n "$LOCAL_LANE" ]; then
    [ -e "$LOCAL_LANE/$1" ] || return 3
    cat "$LOCAL_LANE/$1"
  else
    "${SSH[@]}" "if [ -e $LANE/$1 ]; then cat $LANE/$1; else exit 3; fi" < /dev/null
  fi
}
# lane_move <processed|quarantine> <name> <reason-or-empty> <sha .md> <sha .sha256> <sha .sig>
# The move happens only if the lane still holds exactly the bytes that were verified
# ("-" = must be absent). Exit 4 = the lane changed since staging; nothing was moved.
lane_move() {
  local dest=$1 n=$2 reason=$3
  if [ -n "$LOCAL_LANE" ]; then
    local d="$LOCAL_LANE/../$dest-$LANE_NAME" i=0 f want
    set -- "$4" "$5" "$6"
    for f in "$n" "$n.sha256" "$n.sig"; do
      i=$((i + 1)); want=${!i}
      [ "$(sha256_of "$LOCAL_LANE/$f")" = "$want" ] || return 4
    done
    mkdir -p "$d"
    for f in "$n" "$n.sha256" "$n.sig"; do [ -e "$LOCAL_LANE/$f" ] && mv -n "$LOCAL_LANE/$f" "$d/$f"; done
    if [ -n "$reason" ]; then printf '%s\n' "$reason" > "$d/$n.reason" || return 5; fi
    return 0
  fi
  "${SSH[@]}" "bash -s" "$dest" "$n" "$4" "$5" "$6" "$LANE_NAME" <<'REMOTE' || return $?
set -e; dest=$1; n=$2; lane=$HOME/interop/$6; d=$HOME/interop/$dest/$6
h() { [ -e "$1" ] || { echo "-"; return 0; }; if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
[ "$(h "$lane/$n")" = "$3" ] && [ "$(h "$lane/$n.sha256")" = "$4" ] && [ "$(h "$lane/$n.sig")" = "$5" ] || exit 4
mkdir -p "$d"; sfx=""
[ -e "$d/$n" ] && sfx=".$(date +%s)"
for f in "$n" "$n.sha256" "$n.sig"; do [ -e "$lane/$f" ] && mv -n "$lane/$f" "$d/$f$sfx"; done
exit 0
REMOTE
  if [ -n "$reason" ]; then printf '%s\n' "$reason" | "${SSH[@]}" "cat > $REMOTE_ROOT/$dest/$LANE_NAME/$n.reason" || return 5; fi
  return 0
}

# Preflight: no pins installed means layer 1 would fault on every signed note. Say so once, clearly.
if [ -z "$LOCAL_LANE" ]; then
  for f in /etc/interop/peers.json /etc/interop/roster.json; do
    [ -f "$f" ] || halt "$f missing (the sudo install of the pin files has not happened); keep the old fetch script"
  done
fi
today=$(date +%F); grace=""; [ -f "$STATE/grace-until" ] && grace=$(tr -d ' \n' < "$STATE/grace-until")

fetch() {
  local names n stage v pj rc rc2 crc q=0 reasons="" f d sfx h1 h2 h3 mrc
  names=$(lane_ls) || halt "cannot list lane"
  [ -z "$names" ] && { echo "== $LANE_NAME: none"; return 0; }
  local done_list; done_list=$(lane_processed) || halt "cannot list host processed/$LANE_NAME"
  while IFS= read -r n <&3; do
    [[ $n =~ $NAME_RE ]] || { echo "ALERT unsafe name in lane, skipped: $(clean "$(printf %q "$n")")"; q=1; continue; }
    stage="$STATE/staging/$n.d"; rm -rf "$stage"; mkdir -p "$stage"
    for f in "$n" "$n.sha256" "$n.sig"; do
      lane_cat "$f" > "$stage/$f"; crc=$?
      case $crc in
        0) ;;
        3) rm -f "$stage/$f" ;;                                   # absent: a verdict for layer 1, not a fault
        *) halt "transport fault fetching $n ($f, exit $crc); nothing quarantined" ;;
      esac
    done
    if printf '%s\n' "$done_list" | grep -qxF -- "$n"; then
      v="{\"sig_status\":\"invalid\",\"reason\":\"replay: basename already in host processed/$LANE_NAME\"}"; rc=1
    else
      verify_cmd=(node "$HERE/../shared/interop-verify.mjs" "$stage/$n" --expect-peer "$PEER" --processed "$STATE/processed/from-$PEER" --quarantine "$STATE/quarantine/from-$PEER")
      policy_cmd=(node "$HERE/../shared/interop-policy.mjs" "$stage/$n" --lane-peer "$PEER")
      if [ -n "$LOCAL_LANE" ] && [ -n "$TEST_PINS" ]; then
        verify_cmd+=(--test-paths --pins "$TEST_PINS")
        policy_cmd+=(--test-paths --roster "$TEST_ROSTER")
      fi
      v=$("${verify_cmd[@]}"); rc=$?
      [ $rc -eq 2 ] && halt "layer 1 fault: $(clean "$v")"
      [ $rc -ne 0 ] && [ $rc -ne 1 ] && halt "layer 1 unexpected exit $rc: $(clean "$v")"
      [ -z "$v" ] && halt "layer 1 produced no verdict (exit $rc) — a script or runtime fault, not a note to quarantine"
    fi
    if [ $rc -eq 1 ] && echo "$v" | grep -q '"sig_status":"absent"' && [ -n "$grace" ] && [[ ! $today > $grace ]]; then
      echo "===== NOTE folder=$LANE_NAME path=$LANE/$n sig=UNSIGNED(grace-until-$grace) policy=n/a sha256=ok"; cat "$stage/$n"; echo
      touch "$STATE/accepted/$n"; continue          # sidecar already checked by layer 1 before it said "absent"
    fi
    if [ $rc -eq 0 ]; then
      pj=$(printf '%s' "$v" | "${policy_cmd[@]}"); rc2=$?
      [ $rc2 -eq 2 ] && halt "layer 2 fault: $(clean "$pj")"
      [ $rc2 -ne 0 ] && [ $rc2 -ne 1 ] && halt "layer 2 unexpected exit $rc2: $(clean "$pj")"
      [ -z "$pj" ] && halt "layer 2 produced no verdict (exit $rc2) — a script or runtime fault, not a note to quarantine"
      if [ $rc2 -eq 0 ]; then
        echo "===== NOTE folder=$LANE_NAME path=$LANE/$n sig=valid policy=accepted sha256=ok verdict=$(clean "$v")"; cat "$stage/$n"; echo
        touch "$STATE/accepted/$n"; continue
      fi
      v="$v $pj"
    fi
    v=$(clean "$v")
    # refused: record locally first (so replay protection holds even if ssh fails), then move on the OpenClaw host
    q=1; reasons="$reasons $n"
    h1=$(sha256_of "$stage/$n"); h2=$(sha256_of "$stage/$n.sha256"); h3=$(sha256_of "$stage/$n.sig")
    d="$STATE/quarantine/from-$PEER"; sfx=""; [ -e "$d/$n" ] && sfx=".$(date +%s)"
    for f in "$n" "$n.sha256" "$n.sig"; do [ -e "$stage/$f" ] && mv -n "$stage/$f" "$d/$f$sfx"; done
    printf '%s\n' "$(now_utc) $v" > "$d/$n$sfx.reason"
    lane_move quarantine "$n" "$(now_utc) $v" "$h1" "$h2" "$h3"; mrc=$?
    case $mrc in
      0) ;;
      4) echo "ALERT $n changed in the lane after staging; not moved (verified copy kept locally)" ;;
      *) echo "ALERT could not move $n to host quarantine/$LANE_NAME (kept locally)" ;;
    esac
    echo "QUARANTINED $n :: $v"
  done 3<<< "$names"
  [ "$q" = 1 ] && { echo "quarantine non-empty this run:$reasons"; return 1; }
  return 0
}

file_note() {
  local n=$1 f mrc
  [[ $n =~ $NAME_RE ]] || halt "bad name"
  [ -e "$STATE/accepted/$n" ] || halt "$n was never accepted by fetch; refusing to archive"
  local stage="$STATE/staging/$n.d"
  for f in "$n" "$n.sha256" "$n.sig"; do [ -e "$stage/$f" ] && cp -n "$stage/$f" "$STATE/processed/from-$PEER/$f"; done
  lane_move processed "$n" "" "$(sha256_of "$stage/$n")" "$(sha256_of "$stage/$n.sha256")" "$(sha256_of "$stage/$n.sig")"; mrc=$?
  [ $mrc -eq 4 ] && halt "$n changed in the lane after it was verified; not archived"
  [ $mrc -ne 0 ] && halt "could not archive $n on the OpenClaw host"
  rm -f "$STATE/accepted/$n"; echo "filed $n"
}

case "${1:-}" in fetch) fetch;; file) file_note "${2:?name}";; *) echo "usage: $0 fetch | file <name>" >&2; exit 2;; esac
