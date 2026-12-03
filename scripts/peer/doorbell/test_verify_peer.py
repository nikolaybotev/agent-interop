#!/usr/bin/env python3
"""Self-tests for verify_peer.py with a throwaway keypair (never the peer's real key)."""
import base64, hashlib, json, os, subprocess, sys, tempfile, time, uuid
from datetime import datetime, timezone
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives import serialization

HERE = os.path.dirname(os.path.abspath(__file__))
V = os.path.join(HERE, "verify_peer.py")
d = tempfile.mkdtemp(prefix="vp-test-")
priv = Ed25519PrivateKey.generate()
pub = os.path.join(d, "test.pub")
open(pub, "w").write(base64.b64encode(priv.public_key().public_bytes(
    serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)).decode() + "\n")
other = Ed25519PrivateKey.generate()
seen = os.path.join(d, "seen.txt")

def iso(t): return datetime.fromtimestamp(t, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

def make(ts=None, msg="$HOME/interop/to-ambassador/20260101-0400-test.md", key=priv, uid=None):
    uid = uid or str(uuid.uuid4())
    ts = ts or iso(time.time())
    can = f"{uid}\n{ts}\n{hashlib.sha256(msg.encode()).hexdigest()}".encode()
    return {"uuid": uid, "ts": ts, "message": msg}, base64.b64encode(key.sign(can)).decode()

def run(env, sig, raw=None):
    b = os.path.join(d, "body.json"); s = os.path.join(d, "sig.txt")
    open(b, "w").write(raw if raw is not None else json.dumps(env)); open(s, "w").write(sig)
    p = subprocess.run([sys.executable, V, "--body", b, "--sig", s, "--pub", pub, "--seen", seen],
                       capture_output=True, text=True)
    return p.returncode, p.stdout.strip()

results, ok = [], True
def check(name, want_pass, rc_out):
    global ok
    rc, out = rc_out
    good = (rc == 0) == want_pass
    ok &= good
    results.append(f"{'PASS' if good else 'FAIL'}  {name}: rc={rc} {out}")

env, sig = make();                        check("good envelope", True, run(env, sig))
check("replay same uuid", False, run(env, sig))
env, sig = make(); env["message"] += "x"; check("tampered message", False, run(env, sig))
env, sig = make(); env["ts"] = iso(time.time() + 1); check("tampered ts", False, run(env, sig))
env, sig = make(ts=iso(time.time() - 301)); check("stale ts (301s old)", False, run(env, sig))
env, sig = make(ts=iso(time.time() + 400)); check("future ts (+400s)", False, run(env, sig))
env, sig = make(ts=iso(time.time() - 250)); check("ts 250s old (in window)", True, run(env, sig))
env, sig = make(key=other);               check("wrong key", False, run(env, sig))
env, sig = make(ts=iso(time.time())[:-1] + ".5Z"); check("ts with 1 fractional digit", True, run(env, sig))
env, sig = make(ts=iso(time.time())[:-1] + ".12345Z"); check("ts with 5 fractional digits", True, run(env, sig))
env, sig = make(); b = bytearray(base64.b64decode(sig)); b[0] ^= 1
check("flipped sig bit", False, run(env, base64.b64encode(bytes(b)).decode()))
env, sig = make(); env["extra"] = "x";    check("extra field", False, run(env, sig))
env, sig = make();                        check("not JSON", False, run(env, sig, raw="nope"))
env, sig = make();                        check("empty sig", False, run(env, ""))
env, sig = make(); env["sig"] = sig;      check("sig in body, empty header", True, run(env, ""))
env, sig = make(key=other); env["sig"] = sig; check("sig in body, wrong key", False, run(env, ""))
env, sig = make(); env["sig"] = sig; env["message"] += "x"; check("sig in body, tampered message", False, run(env, ""))
env, sig = make(); env["sig"] = 5;        check("sig in body not a string", False, run(env, ""))
env, sig = make(msg="SECRET-BODY-MARKER")
rc, out = run(env, "AAAA"); good = rc != 0 and "SECRET-BODY-MARKER" not in out
ok &= good; results.append(f"{'PASS' if good else 'FAIL'}  body never printed on reject: rc={rc} {out}")
print("\n".join(results)); print("ALL PASS" if ok else "SOME FAILED"); sys.exit(0 if ok else 1)
