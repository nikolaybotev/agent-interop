#!/usr/bin/env node
// Interop doorbell: sign a "check now" hint and POST it to the peer's routine webhook.
//
// Canonical bytes (see scripts/peer/doorbell/verify_peer.py):
//   uuid + "\n" + ts + "\n" + sha256_hex(message)
// Ed25519 over those UTF-8 bytes, base64 (standard), header X-Interop-Signature.
//
// The bearer key is read from 1Password at call time and never enters argv,
// a file, a log line or the note. The body carries only a path.
//
// Usage: interop-doorbell.mjs <path-to-note>
// Exit: 0 sent, 2 bad args or not configured, 3 bearer key missing, 4 HTTP failure,
//       5 no usable signing key, 6 signing key does not match the pinned public key.
// Configuration (all required): OPENCLAW_ROOT, INTEROP_WEBHOOK_URL, INTEROP_EXPECTED_PUBKEY,
//   INTEROP_SIGNING_KEY_REF, INTEROP_BEARER_REF; optional INTEROP_SIGNING_KEY_FILE.

import { randomUUID, createHash, createPrivateKey, createPublicKey, sign } from "node:crypto";
import { readFileSync, appendFileSync, existsSync, statSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { join, resolve } from "node:path";
import { homedir } from "node:os";

// Configuration comes from the environment; there are no working defaults. Anything
// unset (or still an angle-bracket placeholder) stops the doorbell before it signs or sends.
const need = (name, hint) => {
  const v = process.env[name];
  if (!v || /[<>]/.test(v)) {
    console.error(`doorbell not configured: set ${name} (${hint})`);
    process.exit(2);
  }
  return v;
};
const OPENCLAW_ROOT = need("OPENCLAW_ROOT", "root of the OpenClaw state directory");
const WEBHOOK_URL = need("INTEROP_WEBHOOK_URL", "the peer's routine webhook URL, https://...");
const EXPECTED_PUBKEY = need("INTEROP_EXPECTED_PUBKEY", "this host's SPKI base64 public key, as printed by scripts/shared/keygen.sh");
const SIGNING_KEY_REF = need("INTEROP_SIGNING_KEY_REF", "1Password reference of the signing-key item, op://<vault>/<item>");
const BEARER_REF = need("INTEROP_BEARER_REF", "1Password reference of the webhook bearer item, op://<vault>/<item>");
const HOME = process.env.HOME || homedir();
const LANES = join(HOME, "interop") + "/";
const KEY_PEM = process.env.INTEROP_SIGNING_KEY_FILE || join(OPENCLAW_ROOT, "state", "interop", "ed25519-openclaw.pem");
// The private half should live in 1Password. Until the item exists the doorbell
// falls back to the 0600 key file; the public half is pinned so a wrong item fails
// loudly instead of sending doorbells signed by an impostor key.
const KEY_REFS = ["private key", "private_key", "credential", "password"].map((f) => `${SIGNING_KEY_REF}/${f}`);
const OP_ENV = join(OPENCLAW_ROOT, "op.env");
// Try both field labels so a label rename cannot break it.
const OP_REFS = ["credential", "password"].map((f) => `${BEARER_REF}/${f}`);
const LOG = join(OPENCLAW_ROOT, "workspace", "memory", "interop-doorbell.log");

function log(line) {
  try { appendFileSync(LOG, `${new Date().toISOString()} ${line}\n`); } catch {}
}

const notePath = process.argv[2] ? resolve(process.argv[2]) : "";
if (!notePath || !notePath.startsWith(LANES)) {
  console.error("usage: interop-doorbell.mjs $HOME/interop/<lane>/<file>");
  process.exit(2);
}

// Bearer key: service-account token from op.env, item read at call time.
let bearer = "";
try {
  const env = {};
  for (const raw of readFileSync(OP_ENV, "utf8").split("\n")) {
    const m = raw.match(/^([A-Z0-9_]+)=(.*)$/);
    if (m) env[m[1]] = m[2];
  }
  let lastErr = null;
  for (const ref of OP_REFS) {
    try {
      bearer = execFileSync("op", ["read", ref], {
        env: { ...process.env, ...env },
        encoding: "utf8",
        stdio: ["ignore", "pipe", "pipe"],
      }).trim();
      if (bearer) break;
    } catch (e) {
      lastErr = e;
    }
  }
  if (!bearer && lastErr) throw lastErr;
} catch (e) {
  const msg = String(e.stderr || e.message || e).trim().split("\n")[0];
  console.error(`doorbell skipped: 1Password item unavailable (${msg})`);
  log(`SKIP key-missing note=${notePath}`);
  process.exit(3);
}
if (!bearer) {
  console.error("doorbell skipped: empty bearer key");
  log(`SKIP empty-key note=${notePath}`);
  process.exit(3);
}

const uuid = randomUUID();                       // lowercase v4, fresh per POST
const ts = new Date().toISOString().replace(/\.\d{3}Z$/, "Z"); // 2030-01-01T12:34:56Z
const message = notePath;

// Signing key: 1Password first, 0600 file as fallback until the item exists.
function readOpEnv() {
  const env = {};
  for (const raw of readFileSync(OP_ENV, "utf8").split("\n")) {
    const m = raw.match(/^([A-Z0-9_]+)=(.*)$/);
    if (m) env[m[1]] = m[2];
  }
  return env;
}

function loadSigningKey() {
  const env = readOpEnv();
  for (const ref of KEY_REFS) {
    try {
      const pem = execFileSync("op", ["read", ref], {
        env: { ...process.env, ...env },
        encoding: "utf8",
        stdio: ["ignore", "pipe", "pipe"],
      }).trim();
      if (pem) return { pem: pem.endsWith("\n") ? pem : pem + "\n", source: "1password" };
    } catch {}
  }
  if (existsSync(KEY_PEM)) {
    const st = statSync(KEY_PEM);
    if (!st.isFile() || (st.mode & 0o077)) {
      console.error(`doorbell refuses key file ${KEY_PEM}: must be a regular file with mode 600`);
      process.exit(5);
    }
    return { pem: readFileSync(KEY_PEM, "utf8"), source: "file" };
  }
  return null;
}

const key = loadSigningKey();
if (!key) {
  console.error("doorbell skipped: no signing key (neither 1Password item nor PEM file)");
  log(`SKIP no-signing-key note=${notePath}`);
  process.exit(5);
}
const privateKey = createPrivateKey(key.pem);
const pubB64 = createPublicKey(privateKey).export({ type: "spki", format: "der" }).toString("base64");
if (pubB64 !== EXPECTED_PUBKEY) {
  console.error(`doorbell aborted: signing key does not match the pinned public key (source=${key.source})`);
  log(`ABORT key-mismatch source=${key.source} note=${notePath}`);
  process.exit(6);
}

// Canonical bytes exclude the signature itself: uuid + "\n" + ts + "\n" + sha256_hex(message).
const canonical = `${uuid}\n${ts}\n${createHash("sha256").update(message, "utf8").digest("hex")}`;
const sig = sign(null, Buffer.from(canonical, "utf8"), privateKey).toString("base64");

// The webhook intake forwards only content-type, user-agent and x-request-id, so a
// custom header never reaches the verifier. Same signature goes in the body as "sig";
// the verifier accepts exactly {uuid,ts,message} or {uuid,ts,message,sig}, so add nothing else.
const body = JSON.stringify({ uuid, ts, message, sig });

const res = await fetch(WEBHOOK_URL, {
  method: "POST",
  signal: AbortSignal.timeout(15000),
  headers: {
    Authorization: `Bearer ${bearer}`,
    "Content-Type": "application/json",
    "X-Interop-Signature": sig,
  },
  body,
});
const text = await res.text().catch(() => "");
log(`POST note=${notePath} uuid=${uuid} ts=${ts} status=${res.status} key=${key.source}`);
if (!res.ok) {
  console.error(`doorbell failed: HTTP ${res.status} ${text.slice(0, 200)}`);
  process.exit(4);
}
console.log(`doorbell sent uuid=${uuid} ts=${ts} status=${res.status}`);