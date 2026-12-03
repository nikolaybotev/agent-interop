#!/usr/bin/env node
// interop-note verification — LAYER 1 ONLY. Signature, framing, replay.
// Never reads a roster, never evaluates `from:` as a trust decision, never returns a
// combined verdict. One JSON object on stdout, every key always present.
//
// Exit codes, documented once and relied on by the trust layer:
//   0  valid                     — hand the note upward
//   1  reject                    — absent | unverifiable | invalid | replay: quarantine it
//   2  fault                     — verifier or configuration error: HALT and alert, do not quarantine
// A symlink, fifo or device where a regular file is expected is exit 2: that is a fault in
// the lane, not a note a peer published, and quarantining it would hide an attack.
//
// Usage: interop-verify.mjs <note.md> --pins <peers.json> --expect-peer <name>
//                             --processed <dir> [--quarantine <dir>]
//
//   --processed   REQUIRED. Directory holding filed basenames, e.g. processed/from-<peer>
//   --quarantine  Optional. Directory holding quarantined basenames.
//   --pins        {"peers":[{"name","key_id","public_key_spki_b64"}]}
//
// Status: implemented and in use (publish self-verify, the receive gate, the skills).

import { createHash, createPublicKey, verify } from "node:crypto";
import { lstatSync } from "node:fs";
import { NOTE_CAP, SMALL_CAP, SAFE_BASENAME, KEY_ID, readRegular, frontMatterField, strictBase64 } from "./interop-frontmatter.mjs";
import { basename, join } from "node:path";

const EMIT_KEYS = ["sig_status", "signed_by", "key_id", "sha256", "reason"];

function emit(fields, code) {
  const out = {};
  for (const k of EMIT_KEYS) out[k] = fields[k] ?? null;
  process.stdout.write(JSON.stringify(out) + "\n");
  process.exit(code);
}

const fault = (reason) => emit({ sig_status: "error", reason }, 2);

function arg(name) {
  const i = process.argv.indexOf(name);
  if (i < 0) return null;
  const v = process.argv[i + 1];
  if (v === undefined || v === "" || v.startsWith("--")) fault(`${name} needs a value`);
  return v;
}

const notePath = process.argv[2];
const testPaths = process.argv.includes("--test-paths");
const pinsPath = arg("--pins") || (testPaths ? null : "/etc/interop/peers.json");
const expectPeer = arg("--expect-peer");
const processedDir = arg("--processed");
const quarantineDir = arg("--quarantine");

if (!notePath) fault("usage: interop-verify.mjs <note.md> [--pins <peers.json>] --expect-peer <name> --processed <dir>");
if (!pinsPath) fault("--pins is required with --test-paths");
if (arg("--pins") && !testPaths) fault("a custom --pins path requires --test-paths");
if (!expectPeer) fault("--expect-peer is required");
if (!processedDir) fault("--processed is required: replay protection cannot be optional");

// Directories that must exist, so replay protection cannot be disabled by a typo.
for (const dir of [processedDir, quarantineDir]) {
  if (!dir) continue;
  let st;
  try { st = lstatSync(dir); } catch { fault(`replay directory does not exist: ${dir}`); }
  if (!st.isDirectory()) fault(`replay path is not a directory: ${dir}`);
}

const name = basename(notePath);
if (!SAFE_BASENAME.test(name)) fault(`unsafe basename: ${JSON.stringify(name)}`);

const noteRead = readRegular(notePath, NOTE_CAP, "note");
if (noteRead.fault) fault(noteRead.fault);
if (noteRead.missing) fault("note missing");
const noteBytes = noteRead.bytes;
if (noteBytes.length === 0) fault("note is empty");

const digest = createHash("sha256").update(noteBytes).digest("hex");
const text = noteBytes.toString("utf8");

// 1. checksum sidecar: exactly one line, `<64 hex>  <filename>`, filename matching this note.
const sidecarRead = readRegular(`${notePath}.sha256`, SMALL_CAP, "sidecar");
if (sidecarRead.fault) fault(sidecarRead.fault);
if (sidecarRead.missing) emit({ sig_status: "invalid", sha256: digest, reason: "sidecar absent" }, 1);
const sidecarText = sidecarRead.bytes.toString("utf8");
const sidecarLine = sidecarText.replace(/\n$/, "");
if (sidecarLine.includes("\n")) emit({ sig_status: "invalid", sha256: digest, reason: "sidecar has more than one line" }, 1);
const sidecarMatch = sidecarLine.match(/^([0-9a-f]{64}) {2}(.+)$/);
if (!sidecarMatch) emit({ sig_status: "invalid", sha256: digest, reason: "sidecar is not `<hex>  <filename>`" }, 1);
if (sidecarMatch[2] !== name) emit({ sig_status: "invalid", sha256: digest, reason: "sidecar names a different file than this note" }, 1);
if (sidecarMatch[1] !== digest) emit({ sig_status: "invalid", sha256: digest, reason: "checksum mismatch" }, 1);

// 2. signature file existence, BEFORE any front-matter parsing, so an unsigned note is
//    reported as absent rather than unverifiable.
const sigRead = readRegular(`${notePath}.sig`, SMALL_CAP, ".sig");
if (sigRead.fault) fault(sigRead.fault);
if (sigRead.missing) emit({ sig_status: "absent", sha256: digest, reason: "no .sig" }, 1);
const sig = strictBase64(sigRead.bytes.toString("utf8"));
if (!sig) emit({ sig_status: "invalid", sha256: digest, reason: ".sig is not canonical base64" }, 1);
if (sig.length !== 64) emit({ sig_status: "invalid", sha256: digest, reason: `.sig is ${sig.length} bytes, not 64` }, 1);

// 3. front matter: key_id is 16 lowercase hex, signed_by must be this lane's peer.
const keyIdField = frontMatterField(text, "key_id");
if (keyIdField.error) emit({ sig_status: "unverifiable", sha256: digest, reason: keyIdField.error }, 1);
const keyId = keyIdField.value;
if (!/^[0-9a-f]{16}$/.test(keyId)) emit({ sig_status: "unverifiable", sha256: digest, key_id: keyId, reason: "key_id malformed" }, 1);

const signedByField = frontMatterField(text, "signed_by");
if (signedByField.error) emit({ sig_status: "unverifiable", sha256: digest, key_id: keyId, reason: signedByField.error }, 1);
const signedBy = signedByField.value;
if (signedBy !== expectPeer) {
  emit({ sig_status: "unverifiable", sha256: digest, signed_by: signedBy, key_id: keyId, reason: `signed_by ${signedBy} is not this lane's peer ${expectPeer}` }, 1);
}

// 4. pin file: strict shape, and every entry's key_id must match its own SPKI bytes.
const pinsRead = readRegular(pinsPath, SMALL_CAP, "pin file");
if (pinsRead.fault) fault(pinsRead.fault);
if (pinsRead.missing) fault("pin file missing");
let pins;
try { pins = JSON.parse(pinsRead.bytes.toString("utf8")); }
catch { fault("pin file is not valid JSON"); }
if (!pins || typeof pins !== "object" || !Array.isArray(pins.peers) || pins.peers.length === 0) {
  fault("pin file has no peers array");
}
const peers = [];
for (const p of pins.peers) {
  if (!p || typeof p.name !== "string" || typeof p.key_id !== "string" || typeof p.public_key_spki_b64 !== "string") {
    fault("pin entry is missing name, key_id or public_key_spki_b64");
  }
  let der;
  try { der = Buffer.from(p.public_key_spki_b64, "base64"); } catch { fault(`pin ${p.name}: public key is not base64`); }
  const derived = createHash("sha256").update(der).digest("hex").slice(0, 16);
  if (derived !== p.key_id) fault(`pin ${p.name}: key_id does not match its public key (${derived})`);
  let key;
  try { key = createPublicKey({ key: der, format: "der", type: "spki" }); }
  catch (e) { fault(`pin ${p.name}: public key unparseable: ${e.message}`); }
  if (key.asymmetricKeyType !== "ed25519") fault(`pin ${p.name}: key type is ${key.asymmetricKeyType}, not ed25519`);
  peers.push({ name: p.name, keyId: p.key_id, key });
}

const candidates = peers.filter((p) => p.keyId === keyId && p.name === expectPeer);
if (candidates.length === 0) emit({ sig_status: "unverifiable", sha256: digest, signed_by: signedBy, key_id: keyId, reason: "no pin for this peer and key_id" }, 1);
if (candidates.length > 1) fault("two pins share this peer and key_id");

// 5. the signature itself, over the canonical payload.
const payload = Buffer.from(`interop-note-v1\n${name}\n${digest}`, "utf8");
let ok = false;
try { ok = verify(null, payload, candidates[0].key, sig); }
catch (e) { fault(`verify failed: ${e.message}`); }
if (!ok) emit({ sig_status: "invalid", sha256: digest, signed_by: signedBy, key_id: keyId, reason: "signature does not verify" }, 1);

// 6. replay: basename already filed or quarantined. Only ENOENT means unseen.
for (const dir of [processedDir, quarantineDir]) {
  if (!dir) continue;
  const candidate = join(dir, name);
  try {
    lstatSync(candidate);
    emit({ sig_status: "invalid", sha256: digest, signed_by: signedBy, key_id: keyId, reason: `replay: ${name} already present in ${dir}` }, 1);
  } catch (e) {
    if (e.code !== "ENOENT") fault(`replay check failed in ${dir}: ${e.code || e.message}`);
  }
}

emit({ sig_status: "valid", sha256: digest, signed_by: signedBy, key_id: keyId, reason: "ok" }, 0);