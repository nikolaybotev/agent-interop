#!/usr/bin/env node
// interop-policy — LAYER 2 ONLY. Consumes layer 1's verdict and the accredited roster,
// and decides whether the note is welcome. It never touches key material and never
// verifies a signature; it may not overrule the layer beneath it.
//
// Usage: interop-policy.mjs <note.md> --lane-peer <name> [--verdict <file|->] [--roster <path>]
//   --verdict   layer 1's JSON, stdin ("-") or a file. Default: stdin.
//   --roster    default /etc/interop/roster.json. Any other path requires --test-paths.
//   --test-paths  allow non-default verdict/roster paths (tests only, never production glue)
//
// Output: {"policy_status", "sig_status", "from", "lane_peer", "key_id", "reason"} — every
// key on every exit, nulls where unknown.
//
// Exit codes:
//   0  accepted        — hand the note upward
//   1  refused         — not_signed | off_roster | malformed_from: quarantine it
//   2  fault           — policy could not be evaluated: HALT and alert. Never quarantine
//                        a note because our own configuration or a lower-layer fault
//                        stopped us from forming an opinion.
//
// Status: implemented and in use (the receive gate and the receiving skill).

import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { readRegular, frontMatterField, NOTE_CAP, SMALL_CAP, PEER_NAME, KEY_ID, SHA256_HEX } from "./interop-frontmatter.mjs";

const DEFAULT_ROSTER = "/etc/interop/roster.json";
const EMIT_KEYS = ["policy_status", "sig_status", "from", "lane_peer", "key_id", "reason"];

function emit(fields, code) {
  const out = {};
  for (const k of EMIT_KEYS) out[k] = fields[k] ?? null;
  process.stdout.write(JSON.stringify(out) + "\n");
  process.exit(code);
}

const fault = (reason) => emit({ policy_status: "error", reason }, 2);

function arg(name) {
  const i = process.argv.indexOf(name);
  if (i < 0) return null;
  const v = process.argv[i + 1];
  if (v === undefined || v === "" || v.startsWith("--")) fault(`${name} needs a value`);
  return v;
}

const notePath = process.argv[2];
const lanePeer = arg("--lane-peer");
const verdictArg = arg("--verdict") || "-";
const testPaths = process.argv.includes("--test-paths");
const rosterPath = arg("--roster") || DEFAULT_ROSTER;

if (!notePath || !lanePeer) fault("usage: interop-policy.mjs <note.md> --lane-peer <name> [--verdict <file|->] [--roster <path>]");
if (!PEER_NAME.test(lanePeer)) fault(`lane peer name has unexpected characters: ${lanePeer}`);
if (arg("--roster") && !testPaths) fault("a custom --roster path requires --test-paths");
if (arg("--verdict") && !testPaths) fault("a custom --verdict path requires --test-paths");

// 1. Layer 1's verdict. A fault below stays a fault here: policy must never turn
//    "we could not check the signature" into "we refused this note".
let verdict = null;
if (verdictArg === "-") {
  // stdin is a pipe, not a path: nothing to no-follow, and no cap to bypass.
  try { verdict = JSON.parse(readFileSync(0, "utf8")); }
  catch { fault("verdict on stdin is unreadable or not JSON"); }
} else {
  const read = readRegular(verdictArg, SMALL_CAP, "verdict");
  if (read.fault) fault(read.fault);
  if (read.missing) fault("verdict file missing");
  try { verdict = JSON.parse(read.bytes.toString("utf8")); }
  catch { fault("verdict is not JSON"); }
}
if (!verdict || typeof verdict !== "object") fault("verdict is not an object");

const sigStatus = verdict.sig_status;
if (sigStatus === "error" || sigStatus === undefined || sigStatus === null) {
  fault(`layer 1 reported ${sigStatus ?? "no verdict"}: halt rather than quarantine`);
}
if (!["valid", "absent", "unverifiable", "invalid"].includes(sigStatus)) {
  fault(`unknown sig_status ${JSON.stringify(sigStatus)}`);
}


if (sigStatus !== "valid") {
  emit({ policy_status: "not_signed", sig_status: sigStatus, reason: `sig_status ${sigStatus}` }, 1);
}
if (typeof verdict.signed_by !== "string" || verdict.signed_by === "") fault("verdict has no signed_by");
if (!KEY_ID.test(verdict.key_id ?? "")) fault("verdict has no valid key_id");

// 2. The roster. Root-owned, human-written, single schema key.
const rosterRead = readRegular(rosterPath, SMALL_CAP, "roster");
if (rosterRead.fault) fault(rosterRead.fault);
if (rosterRead.missing) fault(`roster missing at ${rosterPath}`);
let roster;
try { roster = JSON.parse(rosterRead.bytes.toString("utf8")); }
catch { fault("roster is not valid JSON"); }
// One schema key only: `peers`. A second alias would let one silently shadow the other.
if (!roster || typeof roster !== "object" || !Array.isArray(roster.peers)) fault("roster has no peers array");
if (Object.prototype.hasOwnProperty.call(roster, "names")) fault("roster carries both peers and names: pick one schema");
const names = roster.peers;
if (names.length === 0) fault("roster is empty");
for (const n of names) {
  if (typeof n !== "string") fault("roster contains a non-string");
  if (!PEER_NAME.test(n)) fault(`roster name has unexpected characters: ${JSON.stringify(n)}`);
}
if (new Set(names).size !== names.length) fault("roster contains duplicate names");

// 3. The note, read once and bound to the verdict we were given.
const noteRead = readRegular(notePath, NOTE_CAP, "note");
if (noteRead.fault) fault(noteRead.fault);
if (noteRead.missing) fault("note missing at policy stage");
if (!SHA256_HEX.test(verdict.sha256 ?? "")) fault("verdict has no valid sha256");
const actual = createHash("sha256").update(noteRead.bytes).digest("hex");
if (actual !== verdict.sha256) {
  // The bytes policy would judge are not the bytes layer 1 judged. That is a fault,
  // not a refusal: it means the file changed underneath us or the verdict is stale.
  fault(`note bytes do not match the verdict (${actual} vs ${verdict.sha256})`);
}
const text = noteRead.bytes.toString("utf8");

// 4. `from:` — strict, single, exact.
const fromField = frontMatterField(text, "from");
if (fromField.error) emit({ policy_status: "malformed_from", sig_status: sigStatus, reason: fromField.error }, 1);
const from = fromField.value;

if (verdict.signed_by !== lanePeer) {
  emit({ policy_status: "off_roster", sig_status: sigStatus, from, lane_peer: lanePeer, key_id: verdict.key_id, reason: `signed_by ${verdict.signed_by} is not this lane's peer` }, 1);
}
if (!names.includes(from)) {
  emit({ policy_status: "off_roster", sig_status: sigStatus, from, lane_peer: lanePeer, key_id: verdict.key_id, reason: `${from} is not on the accredited roster` }, 1);
}

emit({ policy_status: "accepted", sig_status: sigStatus, from, lane_peer: lanePeer, key_id: verdict.key_id, reason: "on roster and signed by the lane's peer" }, 0);