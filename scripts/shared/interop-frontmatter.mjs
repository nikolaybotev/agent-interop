#!/usr/bin/env node
// Shared helpers for both layers, so their parsing cannot drift.
// Layer 1 (interop-verify) and layer 2 (interop-policy) import the same code and the
// same constants; a divergence here would be a divergence in what "a note" means.

import { openSync, fstatSync, readSync, closeSync, constants } from "node:fs";

export const NOTE_CAP = 1 << 20;   // 1 MB
export const SMALL_CAP = 4096;     // sidecar, .sig, pin file, roster, verdict file
export const SAFE_BASENAME = /^[A-Za-z0-9._-]+\.md$/;
export const PEER_NAME = /^[A-Za-z0-9._:-]+$/;
export const KEY_ID = /^[0-9a-f]{16}$/;
export const SHA256_HEX = /^[0-9a-f]{64}$/;

// Read a regular file safely: no symlinks, size capped, one descriptor, one read.
// Returns {bytes}, {missing} or {fault}. A non-regular target is a lane fault, not a verdict.
export function readRegular(path, cap, what) {
  let fd;
  try {
    fd = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW);
  } catch (e) {
    if (e.code === "ENOENT") return { missing: true };
    return { fault: `${what} cannot be opened: ${e.code || e.message}` };
  }
  try {
    const st = fstatSync(fd);
    if (!st.isFile()) return { fault: `${what} is not a regular file` };
    if (st.size > cap) return { fault: `${what} is ${st.size} bytes, over the ${cap}-byte cap` };
    const buf = Buffer.alloc(st.size);
    let read = 0;
    while (read < st.size) {
      const n = readSync(fd, buf, read, st.size - read, read);
      if (n === 0) break;
      read += n;
    }
    return { bytes: buf.subarray(0, read) };
  } finally {
    closeSync(fd);
  }
}

// Tight, single-value extraction from the opening front-matter block. No YAML loader.
// Duplicates, empty values, trailing comments and unbalanced quotes fail closed.
export function frontMatterField(text, field) {
  const fm = text.match(/^---\r?\n([\s\S]*?)\r?\n---\r?\n/);
  if (!fm) return { error: "no front matter" };
  const hits = [];
  for (const line of fm[1].split(/\r?\n/)) {
    const m = line.match(new RegExp(`^${field}\\s*:\\s*(.*)$`));
    if (m) hits.push(m[1]);
  }
  if (hits.length === 0) return { error: `${field} missing` };
  if (hits.length > 1) return { error: `${field} appears ${hits.length} times` };
  let v = hits[0].trim();
  if (v === "") return { error: `${field} empty` };
  if (/\s#/.test(v)) return { error: `${field} has a trailing comment` };
  const quoted = v.match(/^"([^"]*)"$/) || v.match(/^'([^']*)'$/);
  if (quoted) v = quoted[1];
  else if (/^["']/.test(v) || /["']$/.test(v)) return { error: `${field} has unbalanced quotes` };
  if (!PEER_NAME.test(v)) return { error: `${field} has unexpected characters` };
  return { value: v };
}

// Strict base64: multiple of four, RFC 4648 alphabet, canonical round trip.
export function strictBase64(text) {
  const s = text.trim();
  if (s.length === 0 || s.length % 4 !== 0) return null;
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(s)) return null;
  const buf = Buffer.from(s, "base64");
  if (buf.toString("base64") !== s) return null;
  return buf;
}