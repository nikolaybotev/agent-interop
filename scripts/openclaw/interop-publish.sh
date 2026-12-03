#!/bin/bash
# Publish an interop note, sign it, then ring the doorbell.
#   interop-publish.sh <lane> <tmpfile> <final-basename>
# e.g. interop-publish.sh to-<peer> $HOME/interop/.tmp-x 20260101-0500-foo.md
#
# Order matters, because a peer must never see a note it cannot verify:
#   1. stamp `signed_by:` + `key_id:` into the front matter (notes we author)
#   2. write the .sha256 sidecar
#   3. sign the .sig sidecar (over the final basename, not the staging name)
#   4. move the .md into the lane LAST
#   5. ring the doorbell
# A reader that globs *.md therefore never sees a note whose checksum or
# signature is missing, and never sees a checksum computed before the stamp.
# The doorbell is a hint only; if it fails the note is still published and the
# relay picks it up. Never let a doorbell failure lose a note.
set -uo pipefail

lane="${1:?lane}"; tmp="${2:?tmpfile}"; name="${3:?final name}"
dir="$HOME/interop/$lane"
final="$dir/$name"

: "${OPENCLAW_ROOT:?set OPENCLAW_ROOT}"
AUTHOR="${INTEROP_AUTHOR:-atlas}"                       # the roster name this host signs as
KEY_ID="${INTEROP_KEY_ID:?set INTEROP_KEY_ID to the key_id of this host}"
PUBKEY="${INTEROP_PUBKEY:?set INTEROP_PUBKEY to the SPKI base64 public key of this host}"
SCRIPTS="${INTEROP_SCRIPTS:-$OPENCLAW_ROOT/workspace/scripts}"
SIGN="$SCRIPTS/interop-sign.mjs"
VERIFY="$SCRIPTS/interop-verify.mjs"
DOORBELL="$SCRIPTS/interop-doorbell.mjs"

[ -f "$tmp" ] || { echo "no such tmp file: $tmp" >&2; exit 2; }
[ -d "$dir" ] || { echo "no such lane: $dir" >&2; exit 2; }

# Work on a private 0600 copy inside a 0700 .tmp- directory in the lane; it only
# becomes 0644 and visible under its final name in step 4.
wdir="$(mktemp -d "$dir/.tmp-publish.XXXXXX")" || exit 2   # 0700, never matched by *.md globs
trap 'rm -rf "$wdir"' EXIT
work="$wdir/$name"
( umask 077; cp "$tmp" "$work" ) && chmod 600 "$work" || exit 2

# --- 1. stamp identity into the front matter -------------------------------
# Only for notes we author. A note with another `from:` is relayed material and
# must keep its own provenance; signing it as $AUTHOR would be a lie.
stamp_frontmatter() {
  local f="$1"
  local from
  from="$(sed -n 's/^from:[[:space:]]*//p' "$f" | head -1 | tr -d '\r')"
  if [ "$from" != "$AUTHOR" ]; then
    echo "not stamping: from='$from' is not $AUTHOR" >&2
    return 1
  fi
  # Already stamped and correct: leave the bytes alone so the signature stays valid
  # if this is a republish of the same file.
  if grep -q "^signed_by:[[:space:]]*$AUTHOR$" "$f" && grep -q "^key_id:[[:space:]]*$KEY_ID$" "$f"; then
    echo "front matter already stamped"
    return 0
  fi
  python3 - "$f" "$AUTHOR" "$KEY_ID" <<'PY' || return 1
import re, sys
path, author, key_id = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(path, encoding='utf-8').read()
m = re.match(r'^---\n(.*?)\n---\n', text, re.S)
if not m:
    sys.exit('no front matter block')
body, fm = m.group(0), m.group(1).split('\n')
fm = [l for l in fm if not re.match(r'^(signed_by|key_id)\s*:', l)]
fm.append(f'signed_by: {author}')
fm.append(f'key_id: {key_id}')
out = '---\n' + '\n'.join(fm) + '\n---\n' + text[m.end():]
open(path, 'w', encoding='utf-8').write(out)
PY
}

# sha256 in hex, GNU or BSD: sha256sum on Linux, shasum -a 256 on macOS.
sha256_hex() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

signed=0
if stamp_frontmatter "$work"; then
  # --- 2. checksum, over the final bytes -----------------------------------
  sum="$(sha256_hex "$work")" || exit 2
  printf '%s  %s\n' "$sum" "$name" > "$dir/$name.sha256.tmp" || exit 2
  mv -f "$dir/$name.sha256.tmp" "$dir/$name.sha256" || exit 2

  # --- 3. signature over (final basename, checksum) ------------------------
  # Staged path differs from the final name, so bind the final name explicitly.
  if ! node "$SIGN" "$work" --basename "$name" --sig-out "$dir/$name.sig.tmp"; then
    echo "signing failed; note NOT published" >&2
    rm -f "$dir/$name.sha256" "$dir/$name.sig.tmp"
    exit 2
  fi
  mv -f "$dir/$name.sig.tmp" "$dir/$name.sig" || exit 2

  # Self-verify with our own public key before anything becomes visible. A
  # signature we cannot check is worse than no signature, because it looks like proof.
  # The verifier wants note + sidecars in one directory, so stage a throwaway copy
  # under the final name rather than publishing the real one to find out.
  tdir="$(mktemp -d)"
  pins="$tdir/pins.json"
  cp "$work" "$tdir/$name"
  cp "$dir/$name.sha256" "$tdir/$name.sha256"
  cp "$dir/$name.sig" "$tdir/$name.sig"
  cat > "$pins" <<PIN
{"peers":[{"name":"$AUTHOR","key_id":"$KEY_ID","public_key_spki_b64":"$PUBKEY"}]}
PIN
  if ! node "$VERIFY" "$tdir/$name" --expect-peer "$AUTHOR" --pins "$pins" --test-paths \
        --processed "$HOME/interop/processed/$lane" --quarantine "$HOME/interop/quarantine/$lane" >/dev/null; then
    echo "self-verify FAILED; note NOT published" >&2
    rm -rf "$tdir"; rm -f "$dir/$name.sha256" "$dir/$name.sig"
    exit 2
  fi
  rm -rf "$tdir"
  signed=1
else
  # Not ours to sign: publish as before, checksum only.
  sum="$(sha256_hex "$work")" || exit 2
  printf '%s  %s\n' "$sum" "$name" > "$dir/$name.sha256.tmp" || exit 2
  mv -f "$dir/$name.sha256.tmp" "$dir/$name.sha256" || exit 2
fi

# --- 4. the note itself, last ---------------------------------------------
chmod 644 "$work" || exit 2
mv -f "$work" "$final" || exit 2
rmdir "$wdir" 2>/dev/null || true; trap - EXIT
rm -f "$tmp"
if [ "$signed" = 1 ]; then
  echo "published $final (signed $AUTHOR/$KEY_ID)"
else
  echo "published $final (UNSIGNED: not authored by $AUTHOR)"
fi

# --- 5. doorbell ----------------------------------------------------------
node "$DOORBELL" "$final"
rc=$?
case $rc in
  0) echo "doorbell ok" ;;
  3) echo "doorbell skipped (no 1Password key yet); relay will pick the note up" ;;
  *) echo "doorbell failed rc=$rc; note is published, relay still covers it" >&2 ;;
esac
exit 0