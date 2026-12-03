#!/usr/bin/env node
// interop-note signing — layer 1 only. Signs a note's canonical payload.
// Canonical payload (signing design §2):
//   "interop-note-v1\n" + basename + "\n" + sha256_hex(note_bytes)
// UTF-8, LF, no trailing newline after the digest.
//
// Usage: interop-sign.mjs <note.md> [--key <pem>] [--basename <final-name>] [--sig-out <path>]
//   default key source: op://<vault>/InteropSigningKey (via $OPENCLAW_ROOT/op.py)
//
// --basename lets publish sign the FINAL lane name while the bytes are still staged
//   under a temporary path; without it the payload would bind the staging name.
// --sig-out writes the signature somewhere other than <note>.md.sig.
//
// Writes one line of standard base64 (64-byte Ed25519 signature).
// Does not publish, does not ring, does not verify. Used by interop-publish.sh and by hand.

import { createHash, createPrivateKey, createPublicKey, sign } from "node:crypto";
import { readFileSync, writeFileSync, statSync, lstatSync, renameSync, openSync, writeSync, closeSync, constants } from "node:fs";
import { execFileSync } from "node:child_process";
import { basename, join } from "node:path";

const OP_REF = "op://<vault>/InteropSigningKey";
const OPENCLAW_ROOT = process.env.OPENCLAW_ROOT || "";
const OP_ENV = join(OPENCLAW_ROOT, "op.env");
const OP_PY = join(OPENCLAW_ROOT, "op.py");

function loadOpEnv() {
  try {
    for (const raw of readFileSync(OP_ENV, "utf8").split("\n")) {
      const line = raw.trim();
      if (!line || line.startsWith("#") || !line.includes("=")) continue;
      const i = line.indexOf("=");
      process.env[line.slice(0, i).trim()] ??= line.slice(i + 1).trim().replace(/^["']|["']$/g, "");
    }
  } catch { /* op.env optional when a key file is passed */ }
}

function keyFromOnePassword() {
  loadOpEnv();
  // Same resolver the doorbell uses: `op read` handles a custom "private key" field
  // that op.py's inject path cannot address. Try it first, then fall back.
  for (const field of ["private key", "private_key", "credential", "password"]) {
    try {
      const pem = execFileSync("op", ["read", `${OP_REF}/${field}`], {
        env: { ...process.env },
        encoding: "utf8",
        stdio: ["ignore", "pipe", "ignore"],
        timeout: 20000,
      }).trim();
      if (pem) return pem.endsWith("\n") ? pem : pem + "\n";
    } catch { /* try the next label */ }
    try {
      const out = execFileSync("python3", [OP_PY], {
        input: JSON.stringify({ ids: [`${OP_REF}/${field}`] }),
        encoding: "utf8",
        timeout: 20000,
      });
      const v = JSON.parse(out)?.values?.[`${OP_REF}/${field}`];
      if (v) return v;
    } catch { /* try next label */ }
  }
  throw new Error(`no key resolved from ${OP_REF}`);
}

export function canonicalPayload(notePath, noteBytes, finalName = null) {
  const digest = createHash("sha256").update(noteBytes).digest("hex");
  const name = finalName || basename(notePath);
  return { payload: Buffer.from(`interop-note-v1\n${name}\n${digest}`, "utf8"), digest, name };
}

export function signNote(notePath, pem, finalName = null) {
  const bytes = readFileSync(notePath);
  const { payload, digest, name } = canonicalPayload(notePath, bytes, finalName);
  const key = createPrivateKey(pem);
  if (key.asymmetricKeyType !== "ed25519") throw new Error(`key type is ${key.asymmetricKeyType}, not ed25519`);
  const sig = sign(null, payload, key);
  return { sig: Buffer.from(sig).toString("base64"), digest, payload, name };
}

function main() {
  const [notePath, ...rest] = process.argv.slice(2);
  if (!notePath) { console.error("usage: interop-sign.mjs <note.md> [--key <pem>]"); process.exit(2); }
  const ki = rest.indexOf("--key");
  let pem;
  if (ki >= 0) {
    const keyPath = rest[ki + 1];
    // Regular file, no symlink, and not readable by group or other. A key that anyone
    // else can read is a misconfiguration, not a convenience.
    let st;
    try { st = lstatSync(keyPath); } catch { console.error(`refusing key file ${keyPath}: cannot stat`); process.exit(2); }
    if (!st.isFile()) { console.error(`refusing key file ${keyPath}: not a regular file (symlink?)`); process.exit(2); }
    const mode = st.mode & 0o777;
    if (mode & 0o077) {
      console.error(`refusing key file ${keyPath}: mode ${mode.toString(8)}, expected 600 (no group or other access)`);
      process.exit(2);
    }
    pem = readFileSync(keyPath, "utf8");
  } else {
    pem = keyFromOnePassword();
  }
  if (!notePath.endsWith(".md")) { console.error("refusing to sign a non-.md note"); process.exit(2); }
  const bi = rest.indexOf("--basename");
  const finalName = bi >= 0 ? rest[bi + 1] : null;
  if (finalName !== null && !/^[A-Za-z0-9._-]+\.md$/.test(finalName)) {
    console.error("--basename must be a plain <name>.md with no path"); process.exit(2);
  }
  const si = rest.indexOf("--sig-out");
  const sigOut = si >= 0 ? rest[si + 1] : `${notePath}.sig`;

  const { sig, digest, name } = signNote(notePath, pem, finalName);

  // Atomic write: a reader must never see a half-written signature.
  const tmpSig = `${sigOut}.tmp-${process.pid}`;
  writeFileSync(tmpSig, sig + "\n", { mode: 0o644 });
  renameSync(tmpSig, sigOut);

  // Report the key_id of the key that signed (verification is interop-verify.mjs's job).
  const pub = createPublicKey(createPrivateKey(pem));
  const keyId = createHash("sha256").update(pub.export({ type: "spki", format: "der" })).digest("hex").slice(0, 16);
  console.log(JSON.stringify({ note: name, digest, key_id: keyId, sig_file: sigOut }));
}

if (import.meta.url === `file://${process.argv[1]}`) main();