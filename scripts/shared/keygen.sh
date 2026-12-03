#!/bin/bash
# keygen.sh — create an Ed25519 signing key in the format the interop scripts expect.
#
#   keygen.sh <out-dir> [name]
#
# Writes, refusing to overwrite anything:
#   <out-dir>/<name>-interop-sign_ed25519           private key, PKCS#8 PEM, mode 0600
#                                                   (what interop-sign.mjs --key reads)
#   <out-dir>/<name>-interop-sign_ed25519.spki.b64  public key, SPKI DER in base64, mode 0644
#                                                   (the public_key_spki_b64 value in peers.json)
# and prints the key_id: the first 16 hex characters of sha256 over the raw SPKI DER bytes,
# the same value interop-sign.mjs reports and interop-verify.mjs derives from a pin.
#
# Needs Node.js (already required by the signer). Works on Linux and macOS.
set -euo pipefail

out="${1:?usage: keygen.sh <out-dir> [name]}"
name="${2:-atlas}"
[[ $name =~ ^[A-Za-z0-9._-]+$ ]] || { echo "name has unexpected characters: $name" >&2; exit 2; }
command -v node >/dev/null 2>&1 || { echo "node is required" >&2; exit 2; }

sha256_hex() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

umask 077
mkdir -p "$out"
chmod 700 "$out"
key="$out/$name-interop-sign_ed25519"
pub="$key.spki.b64"
for f in "$key" "$pub"; do
  [ -e "$f" ] && { echo "refusing to overwrite $f" >&2; exit 2; }
done

der="$(mktemp)"
trap 'rm -f "$der"' EXIT

# Generate the pair; write the PEM (0600), the raw SPKI DER (temp) and its base64.
node - "$key" "$der" "$pub" <<'JS'
const { generateKeyPairSync } = require("node:crypto");
const { writeFileSync } = require("node:fs");
const [keyPath, derPath, pubPath] = process.argv.slice(2);
const { privateKey, publicKey } = generateKeyPairSync("ed25519");
writeFileSync(keyPath, privateKey.export({ type: "pkcs8", format: "pem" }), { mode: 0o600, flag: "wx" });
const der = publicKey.export({ type: "spki", format: "der" });
writeFileSync(derPath, der);
writeFileSync(pubPath, der.toString("base64") + "\n", { mode: 0o644, flag: "wx" });
JS
chmod 600 "$key"; chmod 644 "$pub"

key_id="$(sha256_hex "$der" | cut -c1-16)"
spki="$(tr -d '\n' < "$pub")"

echo "private key : $key (0600, PKCS#8 PEM)"
echo "public key  : $pub (SPKI DER, base64)"
echo "key_id      : $key_id"
echo
echo "peers.json entry:"
printf '{"name": "%s", "key_id": "%s", "public_key_spki_b64": "%s", "pinned": "<date>"}\n' "$name" "$key_id" "$spki"
