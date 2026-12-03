#!/usr/bin/env python3
"""Verify a signed doorbell from a peer (an OpenClaw agent on the OpenClaw host).

Usage: verify_peer.py --body <file> [--sig <file>] [--pub peer.pub] [--seen seen-uuids.txt]

Body: JSON {"uuid","ts","message"} plus optional "sig" (base64 signature; used instead of --sig when present).
Canonical bytes (UTF-8): uuid + "\n" + ts + "\n" + sha256_hex(message)
Signature: base64 Ed25519 over the canonical bytes (X-Interop-Signature header value).
Checks: signature valid against peer.pub (SPKI DER base64), |now - ts| <= 300 s,
uuid unseen. On success the uuid is recorded. Exit 0 = verified; non-zero otherwise.
Prints only a short reason; never prints the body.
"""
import argparse, base64, binascii, fcntl, hashlib, json, os, re, sys, time
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
SKEW = 300
SEEN_KEEP = 3600          # prune seen uuids older than 1 h (well beyond the 300 s window)
MAX_BODY = 64 * 1024
UUID_RE = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")
TS_RE = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?Z$")


def fail(code, reason):
    print(f"REJECT: {reason}")
    sys.exit(code)


def load_pub(path):
    from cryptography.hazmat.primitives.serialization import load_der_public_key
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
    try:
        with open(path) as f:
            der = base64.b64decode("".join(f.read().split()), validate=True)
        key = load_der_public_key(der)
    except Exception:
        fail(10, "public key missing or unreadable")
    if not isinstance(key, Ed25519PublicKey):
        fail(10, "public key is not Ed25519")
    return key


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--body", required=True)
    ap.add_argument("--sig", default=None, help="header signature file; optional when the body carries sig")
    ap.add_argument("--pub", default=os.path.join(HERE, "peer.pub"))
    ap.add_argument("--seen", default=os.path.join(HERE, "seen-uuids.txt"))
    ap.add_argument("--now", type=float, default=None, help=argparse.SUPPRESS)  # tests only
    a = ap.parse_args()
    now = time.time() if a.now is None else a.now

    key = load_pub(a.pub)

    try:
        with open(a.body, "rb") as f:
            raw = f.read(MAX_BODY + 1)
    except OSError:
        fail(2, "body file unreadable")
    if len(raw) > MAX_BODY:
        fail(2, "body too large")
    try:
        env = json.loads(raw.decode("utf-8"))
    except Exception:
        fail(2, "body is not UTF-8 JSON")
    if not isinstance(env, dict) or set(env) not in ({"uuid", "ts", "message"}, {"uuid", "ts", "message", "sig"}) \
            or not all(isinstance(env[k], str) for k in env):
        fail(2, "body must be exactly {uuid, ts, message[, sig]} strings")
    uid, ts, msg = env["uuid"], env["ts"], env["message"]
    if not UUID_RE.match(uid):
        fail(2, "uuid not a lowercase v4 uuid")
    if not TS_RE.match(ts):
        fail(2, "ts not UTC ISO-8601 (…Z)")

    try:
        if "sig" in env:
            s = env["sig"].strip()
        else:
            with open(a.sig) as f:
                s = "".join(f.read().split())
        sig = base64.b64decode(s, validate=True)
    except (OSError, TypeError, binascii.Error, ValueError):
        fail(3, "signature missing or not base64")
    if len(sig) != 64:
        fail(3, "signature wrong length")

    canonical = (uid + "\n" + ts + "\n" + hashlib.sha256(msg.encode("utf-8")).hexdigest()).encode("utf-8")
    try:
        key.verify(sig, canonical)
    except Exception:
        fail(4, "bad signature")

    try:
        # strptime + explicit fraction: datetime.fromisoformat on Python 3.9-3.10 accepts
        # only 3 or 6 fractional digits, while the format allows 1 to 6.
        frac = TS_RE.match(ts).group(1) or ""
        t = datetime.strptime(ts[:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc).timestamp()
        t += float("0" + frac) if frac else 0.0
    except ValueError:
        fail(2, "ts unparseable")
    if abs(now - t) > SKEW:
        fail(5, "stale or future ts (>300s)")

    # Replay check + record, under an exclusive lock.
    fd = os.open(a.seen, os.O_RDWR | os.O_CREAT, 0o600)
    with os.fdopen(fd, "r+") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        keep, seen = [], False
        for line in f.read().splitlines():
            parts = line.split()
            if len(parts) != 2:
                continue
            try:
                at = float(parts[1])
            except ValueError:
                continue
            if parts[0] == uid:
                seen = True
            if now - at <= SEEN_KEEP:
                keep.append(line)
        if seen:
            fail(6, "uuid already seen (replay)")
        keep.append(f"{uid} {now:.0f}")
        f.seek(0); f.truncate(); f.write("\n".join(keep) + "\n")
        f.flush(); os.fsync(f.fileno())
    print("OK: verified")
    sys.exit(0)


if __name__ == "__main__":
    main()
