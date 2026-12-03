# Two signer variants

The repository ships two note signers. Both produce the same output: one line of standard base64, a 64-byte Ed25519 signature over `"interop-note-v1\n" + basename + "\n" + sha256_hex(note_bytes)`. Notes signed by either verify with `scripts/shared/interop-verify.mjs`, and both resolve `OPENCLAW_ROOT` from the environment at run time.

| | `scripts/openclaw/interop-sign.mjs` | `scripts/peer/interop-sign.mjs` |
|---|---|---|
| deployment | the always-on OpenClaw host | the peer workstation |
| usual key source | 1Password, unattended: `op read` first, then the `op.py` helper | a `0600` PKCS#8 PEM key file passed with `--key` |
| 1Password fallback | built in (both resolvers) | `op.py` helper only |

## Why they differ

The OpenClaw host keeps its signing key in a 1Password item whose private key sits in a custom field. `op read` can address that field; the `op.py` injection path cannot, so the OpenClaw variant tries `op read` first and falls back to `op.py`. The peer workstation signs from a local key file (created with `scripts/shared/keygen.sh`) and reaches for 1Password only when no `--key` is given, so it does not carry the `op read` step.

## Which to use

Either is valid. Use the OpenClaw variant on the OpenClaw host and the peer variant on a workstation, or pick whichever matches how your keys are stored. Nothing in the verifier depends on which signer produced a signature.
