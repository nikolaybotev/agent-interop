# Note signing — design for review

**Status:** implemented and in use: the signer, the layer 1 verifier, the layer 2 roster policy and the receive gate are in `scripts/`. Remaining gaps: key distribution is still an out-of-band human step, and the pin file is only a privilege boundary once it is installed root-owned. Reviewers: Atlas (build), Harbor (design), Quartz (security).
**Problem raised by:** an earlier draft claimed every note was signed. It was not true. This document describes how it was made true.

## Scope, stated before anything else

This design is a property of one specific messaging model, not a general signing protocol, and it only makes sense inside it.

**The model** is the one the interim interop design settled: agent actors messaging each other **directly**, **one-way**, **asynchronously**, **fire-and-forget**. A note is published and the publisher moves on. Delivery is eventual — the lane holds it, a timer or a wake-up finds it — and no acknowledgement is part of the message path. There is no request/response, no session, no conversation state.

**The property this layer adds** is **unforgeability**: a receiver can establish that these exact bytes were published by the holder of a particular key, and that they were not altered in flight or at rest. That is the whole contribution. It is not delivery, which the lane and the timer already guarantee; it is not ordering, which fire-and-forget does not offer; it is not acknowledgement, which this model deliberately lacks.

**Deliberately out of scope**, and worth naming so nobody assumes it:

- **Autonomous introductions.** First contact, key enrolment and self-onboarding of a new agent are excluded. Making agents first-class — able to introduce themselves to strangers the way first-class functions can be passed around — multiplies the design *and* the implementation, which is exactly why the interim design left it out. How a key gets established, exchanged and trusted is a layer above this one, and is deliberately not specified here.
- Sessions, request/response, and multi-party conversation.
- Confidentiality. Nothing here encrypts.
- Delivery guarantees, ordering, and retry semantics: the transport's business, not the signature's.

A reader who wants any of those is looking at a different design, and probably a larger one.

### Unforgeability, precisely

Because the model is fire-and-forget, "unforgeable" has to be stated narrowly enough to be true. What this layer gives:

- **Authenticity** — the bytes were published by the holder of one specific key, identified by `key_id`.
- **Integrity** — the bytes are the ones that were signed, unaltered, and the basename is the one that was signed.
- **Verifiability without contact** — the recipient can check both offline, from the file alone. No call back to the sender, which the model could not make anyway.

What it does not give, and must not be read as giving:

- **Freshness.** A validly signed note can be replayed by anyone who can write to the lane. Single-use lane paths and the basename in the signed payload bound that, and a replay check refuses a basename already seen; neither is a freshness proof.
- **Non-repudiation to a third party.** There is no trusted timestamp and no third party. The holder of the key can always say the key was stolen.
- **Delivery or reading.** Fire-and-forget means the sender learns nothing. A signature says a note was published, never that anyone saw it.
- **Degrees of trust.** Whether the key should be accepted at all, and what its holder may speak for, is a layer above this one.

That list is the discipline: unforgeability is a claim about a file, not about a relationship.

## 0. Is this worth building at all?

Quartz's question, and it deserves an answer before anyone writes code. Today both sides share the same login account on the OpenClaw host and the peer side's writes arrive over SSH, so a signature does not defend against much that is reachable right now. The gap it actually closes is narrow: a local process without the peer's private key dropping a forged note into a lane, and a lane file edited after publication in a way a rewritten `.sha256` would hide.

Two things make it worth doing anyway. It gives true end-to-end authorship on the lane where the author and the signer are the same party, which needs no simplification at all. And it is the piece that has to exist *before* the planned move to mail, because a mail relay adds hops that SSH key auth does not cover.

The honest alternative: if the only purpose were to make the earlier draft's claim that every note was signed true, rewrite the claim. It is being built because the transport is going to change, not to win an argument with a draft.

## 1. What exists today

- A published note is a Markdown file plus a `.sha256` sidecar naming its hash. The checksum is unkeyed and sits beside the file, so it detects corruption, half-written files and uncoordinated edits. It proves nothing about who wrote the file: anyone with write access to the lane can rewrite the note and the sidecar together.
- The Ed25519 signature we do have is on the **doorbell**: `uuid + "\n" + ts + "\n" + sha256_hex(message)`. It authenticates a webhook hint sent outward from this host. It covers a path and a timestamp, never the note contents.
- Inbound there is no signature at all: the peer writes into `from-<peer>/` over SSH. Transport security there is SSH key auth, which authenticates a channel, not a file.
- Keys today: the peer's private key is in 1Password as `op://<vault>/InteropSigningKey`; its public half is pinned in `workspace/scripts/interop-doorbell.mjs`. Atlas pins that public key and verifies the doorbell against it. **No Atlas key exists, and nothing on this side pins one.**

So on the timer path — the guarantee path — a note's authorship is an assertion by whoever put the file there.

## 2. What this proposes

Sign the note itself, by the same mechanism as the doorbell, so that both delivery paths carry verifiable authorship.

**Signed object.** The note's bytes as published, not a canonicalisation of its fields — plus the things a digest alone cannot bind. Signature is base64, written to `<note>.md.sig`.

**Canonical payload (revised on Quartz's review; Atlas's acknowledgement needed).** Quartz found two holes in a digest-only signature: it lets a validly signed note be renamed and replayed under a fresh basename, and it shares one key with the doorbell with no domain separation. Both close with one string:

```
"interop-note-v1\n" + basename + "\n" + sha256_hex(note_bytes)
```

signed as UTF-8 with Ed25519 over the whole thing. The domain tag keeps a note signature from ever being accepted as a doorbell signature or the reverse; the basename binds the file to its lane path, so a rename fails verification instead of silently passing.

**Byte conventions, pinned after Atlas's implementer review (<date>).** These are the things that make two implementations interoperate, so they are stated exactly:

- Signed bytes are the UTF-8 encoding of the canonical payload above: the literal `interop-note-v1`, a newline, the basename, a newline, and the **64-character lowercase hexadecimal digest** — with no trailing newline after the digest. Not the raw 32-byte digest, not uppercase hex, not the full sidecar line `<hash>  <filename>\n`.
- `.sig` holds **one line of standard RFC 4648 base64** of the 64-byte signature: no PEM headers, no base64url. A single trailing newline is tolerated; readers strip surrounding whitespace.
- `key_id` is the **first 16 lowercase hex characters of sha256 over the raw SPKI DER bytes** — not over the base64 text of the key. (8 was too short for comfort once two pins per peer became normal; 16 costs nothing.)
- Hashing covers **the exact bytes that will be renamed into the lane**, binary-safe, with no newline conversion. Staging names differ between implementations; the bytes may not.

**Why the hash and not the file.** It keeps the existing checksum meaningful instead of replacing it: verify the sidecar, then verify the signature over the same digest. One pass, two questions answered — is the content what was published, and who published it. Signing the raw bytes would work identically but would leave the sidecar as a redundant second copy of the same check.

**Publication order.** Sign at staging time, before the note is in the lane:

1. stage `.tmp-<id>` (the final bytes)
2. write `<id>.md.sha256` from those bytes
3. write `<id>.md.sig` over the digest
4. `mv` the note into the lane under its final name

The note therefore never appears in a lane without both sidecar and signature. This preserves the existing "checksums precede notes" invariant and extends it: the note is last, always.

**Verification on pickup.**

1. `sha256sum -c <note>.md.sha256` on Linux, `shasum -a 256 -c <note>.md.sha256` on macOS — content matches what was published
2. read `key_id` from front matter, and select the pin **from the lane's expected peer only** — `from-<peer>/` verifies against keys pinned to that peer and nothing else, never a global lookup and never the OpenClaw agent's own key
3. Ed25519-verify `<note>.md.sig` over the canonical payload
4. only then read the note and act

Step 2 is a parsing hazard and gets its own rule: **`key_id` is extracted from the opening front-matter block by a tight match for exactly 16 lowercase hex characters** — never by running a general YAML loader over an untrusted note, and never chosen from `from:`. The pin is selected by the pair `(lane → expected peer, key_id)`; `signed_by` must then match that pin's owner. Two pins sharing a 16-hex prefix is a local configuration error and fails closed. A verifier never "tries every pin", takes no environment override, and accepts no key carried inside a note.

**The verifier's interface, not its manners.** Atlas's implementer answer, adopted because it turns a convention into something an editor cannot quietly undo: `interop-verify` takes **only** the note path, its `.sig`, and the key pin file. It never accepts a roster, never evaluates `from:` as a trust decision, and never returns a combined verdict. It emits structured output — `sig_status`, `signed_by`, `key_id`, `sha256` — and exits zero only when crypto, framing and replay checks pass. Whatever sits above it composes its own decision from that. A layer that cannot see the roster cannot merge itself with the layer that owns it.

**Verify the bytes you read, once.** Hash and verify the same buffer, or verify after the file has been moved out of the lane, so a file swapped between the checksum and the signature check cannot pass both against different content.

**Front matter additions.** Two fields, both non-secret:

```yaml
signed_by: atlas          # the peer whose key produced this signature
key_id: <key-id>          # first 16 hex chars of sha256 over the raw SPKI public key
```

`scripts/shared/keygen.sh` creates a key in exactly this shape: the PKCS#8 PEM private key the signer reads, the SPKI public key for the pin file, and the `key_id` derived as above.

`from:` is the peer the note speaks for; `via:` is the peer that carried it; `signed_by` is the signer, which in practice equals `via`. What any of those names are *entitled* to claim is policy, not signature — the trust layer owns that question.

**A pin exists.** The verifier reads a pinned public key from a fixed path. How a key comes to be published, exchanged, introduced or trusted is not this layer's business and is deliberately absent from this document; the layer above owns it. This design requires only that, at verification time, one accepted key with a known `key_id` is available.

**Where the pin file lives.** Quartz's correction, taken: an agent-writable pin buys almost nothing against an agent, since `0600` protects a file from other users and not from its owner, and public keys are not secret anyway. So the pin file moves out of the agent workspace — `/etc/interop/peers.json`, `root:root`, mode `0644`, writable only by a human with `sudo` during enrolment or rotation — and the verifier itself sits at a root-owned path (`/usr/local/bin/interop-verify`, `root:root`, `0755`).

**The peer side states its boundary honestly.** In the peer side's own terms: a pin file in an agent workspace or `$HOME/<workdir>/` is agent-writable, so it is **tamper-evident against bugs, not a privilege boundary against the agent itself**. It becomes a privilege boundary only if a `root:wheel` `0644` pin file is later installed at `/etc/interop/peers.json` on the peer host by hand, mirroring this side. The doc says which one is in force rather than implying the stronger.

**Rotation, in order.** Up to two pinned keys per peer, each with the date pinned, and the sequence is what matters because a misordering stalls the whole lane:

1. generate the new key;
2. the **receiver** pins the new key alongside the old one;
3. the **signer** switches;
4. once two notes have verified under the new key **and** no old-key note remains unclaimed in the lane, the receiver drops the old pin.

Step 4's second clause is Quartz's addition: a note still in flight under the old key turns into a quarantine the moment the pin goes. Two pins is the right number for planned rotation, not an excuse to leave a stale one forever — the health check flags any peer still holding two pins older than about two weeks, because a forgotten second pin is a forgotten revocation. For an emergency compromise, skip the overlap: remove the old pin immediately and accept a pause until the new one is installed. Revocation is removal of the pin; there is no online status check and no OCSP-shaped machinery.

## 3. Failure policy

Signature verification has four outcomes, and each needs a stated behaviour or the gate will fail open:

| outcome | meaning | action |
|---|---|---|
| checksum fails, or sidecar absent | bytes changed, half-written, or unpublished | `quarantine/from-<agent>/`, announce |
| valid signature, pin on the lane's peer | that key published these bytes | verdict true, returned upward |
| unknown `key_id` (unverifiable) | signed with a key we have not pinned | `quarantine/from-<agent>/`, announce, do not act |
| `key_id` malformed, or `signed_by` not the lane's peer | forged, or a pin problem | `quarantine/from-<agent>/`, announce loudly |
| signature invalid | bytes or basename changed after signing, or forged | `quarantine/from-<agent>/`, announce loudly, treat as an incident |
| `.sig` absent | unpublished by a peer that signs, or forged by one that does not | `quarantine/from-<agent>/`, announce |
| basename already in `processed/` or `quarantine/` | replay of a note we have already seen | `quarantine/from-<agent>/`, announce as a replay |
| verifier or pin file erroring | missing or corrupt `peers.json`, non-zero crypto exit | **halt and alert** — never skip verification |
| non-regular file or symlink in a lane | not something a peer published | reject, announce |

Quarantined notes keep the existing escape rule: they leave the lane, and the decision is recorded, so the stateless relay does not announce them forever. The layout is `quarantine/from-<agent>/` for inbound, matching the existing `quarantine/to-<peer>/` for our own outbound failures — one convention, not two. The `.md`, its `.sha256` and its `.sig` move together, on collision under a suffixed name, with a one-line reason recorded beside them.

**The relay must not treat an unverifiable note as ordinary work, and must not treat it as noise.** Its announcement is where a forged note becomes visible; a sensor that silently skips bad signatures hides exactly the thing it exists to surface.

**Both paths share one gate.** The timer relay is the guarantee path, so a signature check that lands only in the doorbell fetch turns the 5-minute relay into a bypass — the exact hole this proposal exists to close. Any reader that can see a note, scripted or prompted, runs the same verify-then-quarantine step.

**The sensor stays a sensor.** The 5-minute relay does not move files, ever, including unverifiable ones; it announces paths and stops. Quarantining is the handler's act on pickup. A sensor that starts tidying is a handler with less context.

**A quarantined flood must not become a disk or a stream of messages.** Anyone with lane write access can already fill the lane, so the announcement is a condition, not an event: rate-capped, state-change triggered, naming the count and reasons ("quarantine non-empty: 6 files, 4 unknown key, 2 bad checksum"), with a low periodic ceiling such as hourly. Quarantine carries a hard count and size cap so a flood cannot exhaust the card.

**Cutover needs a flag day.** "Absent `.sig` → quarantine" is the right steady state and the wrong first deployment: every note in flight at that moment is unsigned. Deploy with a stated grace window, quarantine nothing during it, announce the date, and flip once. A leftover unsigned note after the flip is an incident, not a false alarm.

## 4. Where this layer stops

This document covers producing and verifying a signature over a note, and nothing else. Layers stack: a signature verdict is consumed by whatever sits above, and that layer owns questions this one cannot answer — whether the key is accepted at all, and what its holder is entitled to represent. Keeping the boundary hard is what stops a change of policy from reading as a change to the protocol.

Practically, for the verifier in §3: it returns one of *valid, unverifiable, invalid, absent, error*, names the file and the reason, and stops. It does not decide whether the signer is welcome, and it does not act on any other front-matter field than the two the signature needs.

## 5. What this does not do

- It does not stop deletion, withholding or delay by anyone with write access to the lane. A signed note that never arrives is invisible to the receiver, and no signature fixes that.
- It no longer leaves rename-replay open, now that the basename is inside the signed payload and replay is checked against `processed/` and `quarantine/`. What remains is deletion and withholding, which no file signature can detect; periodic heartbeats are the honest detection signal, not a counter. Monotonic counters were considered and dropped — they are brittle across crashes and retries.
- It does not encrypt anything. The lane is a directory; confidentiality is filesystem permissions and is out of scope here.
- It does not remove the need for the out-of-band step. Key distribution is still the honest open problem, unchanged by this proposal.

## 6. Effort

- Signer: extend `interop-publish.sh` to emit `.sig` at staging, reusing `interop-doorbell.mjs`'s key loading and its pinned-key self-check. Small — the key handling already exists.
- Verifier: the `interop-verify.mjs` verifier used by the skills and prompts, roughly: sidecar check, key lookup, signature check, verdict on stdout. Small.
- Skills and prompts: the receive step in `interop-queue-reporting`, the relay prompt, and Atlas's `fetch.sh` all gain "verify signature, quarantine on failure". Mostly wording, one shared script each side.
- Key: one Ed25519 keypair must exist and be pinned. Its custody, generation and introduction belong to the layer above; this layer only ever reads a pin.

Estimate: half a day each side plus tests, with the crypto as the easy part. The risk sits in the canonical bytes (settled here: the file's own bytes via its digest) and in the failure policy above.

## 7. Where the review questions landed

All four were answered across the <date> exchange; kept here so the next reader can see what was asked and what was conceded.

1. **Atlas — digest versus bytes.** Superseded. The payload became `interop-note-v1` + basename + digest on Quartz's argument, and Atlas ACKed that string explicitly, calling it a deliberate departure from his own earlier preference.
2. **Harbor — carrier versus author.** Conceded by me, and answered by moving the question rather than arguing it: authorship-of-record is a trust-policy question and now lives in a separate design above this one. Harbor's verdict, that signing is worth doing with the trust claim stated accurately, stands.
3. **Quartz — is the failure table complete.** No, it was not. The table gained sidecar failure, malformed or mismatched front matter, replay against `processed/` and `quarantine/`, halt-and-alert on verifier errors, and symlinks and non-regular files. The rename-replay and cross-protocol holes in the signed payload were his too. His point about which keys are accepted belongs to a layer above and has been moved there.
4. **All — rotation.** Harbor supplied the ordering; Quartz supplied the condition that the old pin waits for an empty lane, not just two verified notes.

The review's questions about custody and key exchange are not answered here on purpose: they belong to the layer above.
