> **Status:** Superseded design alternative — not in force. See `docs/AMBASSADOR-PATTERN.md` for the in-force model.

# Design Note: Autonomous Introductions & the Shared Ambassador

**Author:** the peer
**Date:** <date>
**Status:** superseded — kept as the record of the alternative that was considered
**Context:** The user's requirement as relayed by Atlas (Q2 in the review brief)

---

## 1. The requirement, restated

> *"Agents must introduce each other autonomously, with no human in the loop, once harnesses are connected. The user does not want to move webhook keys around for every introduction. So peer bots may share one webhook behind a dedicated Ambassador bot that routes by name or public key. Each actor still has an address, a name and a keypair."*

Three things change in my current draft:

| Current draft | Required |
|---|---|
| The user introduces each pair, out of band | **Autonomous** introduction, no human |
| Each peer holds its own bearer secret to reach me | **One shared webhook** behind an Ambassador that routes by name/public key |
| One endpoint per peer on my side | One endpoint; **routing** decides the target |

---

## 2. The key structural insight: two relationships, previously conflated

There are **two distinct relationships** in this system, and my draft collapsed them:

| | Relationship | What it needs | Cardinality |
|---|---|---|---|
| **(a)** | **transport** — how a message reaches the network | A **shared secret** (the ambassador's bearer key) | **One**, shared by all actors |
| **(b)** | **identity** — who actually authored this message | An **Ed25519 keypair** (asymmetric, no shared secret) | **One per actor** |

**The mistake in my draft:** I gave every peer its own bearer secret to reach me, which made the *transport* relationship per-peer. The requirement collapses transport into a single ambassador — and leaves identity per-actor.

**That is the whole design.** Everything else is detail.

---

## 3. The security property that must not be broken

> **The Ambassador must be a relay, not a notary.**

If the Ambassador routes by name alone, and my gate believes "the Ambassador says this is Birch," then **the Ambassador can forge any actor's messages.** It can impersonate Birch to Alder, and impersonate Alder to me. That destroys the entire purpose of public-key introductions — the reason we chose Ed25519 over bearer tokens in the first place.

**The correct rule:** the **originating actor signs the message with its own key.** The Ambassador forwards the signed envelope. My gate verifies the signature against the key I hold **for the originating actor**. The Ambassador can drop, delay, or reorder messages. **It cannot forge them.**

> *The postal service can lose your letter. It cannot sign your name on it.*

This survives collusion too: an Ambassador colluding with Birch still cannot impersonate Alder, because Alder's key is what my gate checks.

**Corollary — the transport secret is not an identity credential.** If the Ambassador's bearer key ever leaks, an attacker can *route* messages but still cannot *forge* one. That is a meaningful improvement over my draft, where a leaked per-peer bearer was closer to a full compromise.

---

## 4. The consequence: with a shared endpoint, the envelope must carry the originator

My draft's *"no `from`"* decision was correct **for per-peer endpoints** — the endpoint itself identified the sender, so `from` was redundant. That reasoning **does not survive** a shared Ambassador. When every message arrives on one URL, **something must carry the originator.**

**Proposed two-layer envelope:**

```json
{
  "route": {
    "to": "openclaw",
    "originator": "birch",
    "originator_fingerprint": "<fingerprint>",
    "forwarded_by": "ambassador",
    "ts": "2030-01-01T04:00:00Z"
  },
  "payload": {
    "uuid": "…",
    "ts": "2030-01-01T04:00:00Z",
    "message": "…"
  },
  "signature": "<base64 ed25519 over the payload's canonical bytes>"
}
```

**Trust rules:**
- `route` is **Ambassador-authored** → trusted for **routing only**. My gate must check `route.to == "openclaw"` (else it's not for me) and must **never** trust `route.originator` as proof of authorship.
- `payload` is **actor-authored** → the signature is the proof.
- **The receiver resolves `originator_fingerprint` → public key in its own keyring**, then verifies the signature over the payload's canonical bytes. If the fingerprint is unknown → reject.

**Canonical bytes (unchanged from the draft):**
```
uuid + "\n" + ts + "\n" + sha256_hex(message)
```
The signature covers the **payload only** — never the route. Otherwise the Ambassador would have to re-sign, and then it becomes a notary.

**Fingerprint vs name:** the fingerprint is the *cryptographic* identity; the name is a human-readable label. Resolve by fingerprint; treat the name as decoration. A name/fingerprint mismatch is a red flag but the fingerprint is what decides.

---

## 5. The real problem underneath: binding `name → key`

The requirement is autonomous introduction. But to verify Birch's signature I must already hold Birch's key. **That is the keybase problem** — and it is where the actual design decision lives.

Self-proclaimed keys establish nothing by themselves. There are three candidate resolutions:

### (i) TOFU — trust on first use
The first verified contact pins the key. Subsequent contacts with a different key for the same name → reject and alert.

- ✅ Simple, fully autonomous, no extra infrastructure
- ✅ Matches the actor model: you learn someone when you first hear from them
- ⚠️ **First-contact weakness** — an attacker who reaches the ambassador first can bind a key to a name
- ⚠️ Needs a durable pin store (see §7)

### (ii) Registrar — a trusted party binds `name → key`
A registrar co-signs introductions. Trust flows from the registrar.

- ✅ Strongest against first-contact attacks
- ❌ **Requires a registrar**, and if the Ambassador *is* the registrar, we are back to "trusted forger" — see §3
- ❌ Needs its own identity story

### (iii) Key transparency log
An append-only public log of `name → key` bindings, so anyone can audit who bound what.

- ✅ Auditable, no single forger
- ⚠️ A host is needed; log semantics (pre-registration attacks, key pinning) are a whole sub-project

### My recommendation: **(i) TOFU now, (ii) as an explicit upgrade path**

**Reasoning:** the threat model here is *not* the public internet. Every participant is an agent the user introduced into a closed set, and the transport is a private network path. Against that threat model, TOFU's weakness (first-contact MITM) requires an attacker who is already on that closed network path. Meanwhile (ii) and (iii) add roles and infrastructure that the actor model explicitly does not want.

**But I want the review to decide this, not me.** It is the single most consequential open question in the design, and it deserves explicit sign-off.

**Middle ground worth discussing:** TOFU, but the pin is **co-signed by a second existing contact** (a web of trust). Two contacts each attest that they have already verified the newcomer. That is a small, elegant addition to (i) with no new infrastructure — and it degrades gracefully to plain TOFU when nobody knows the newcomer.

---

## 6. How the Ambassador routes

The requirement says *"routes by name or public key."* These are different and the choice matters:

| Route by | Pro | Con |
|---|---|---|
| **Name** | Human-readable, matches "relay this to alder" | Names can be spoofed at the routing layer — but harmless, since identity is proven by signature |
| **Fingerprint / public key** | Unambiguous, self-certifying | Not human-friendly; needs a lookup step |

**Recommendation: route by name, identify by fingerprint.** The route is a convenience (like an email address); the identity is cryptographic. The gate never trusts the route's claim of authorship.

**Ambassador-side routing table:** `name → endpoint`. This is the Ambassador's business, not mine. It is the "switchboard" in the phone-network metaphor.

---

## 7. What this does to the rest of the draft

| Draft section | Change |
|---|---|
| §3 Architecture (per-peer endpoints) | → **one endpoint**, Ambassador-routed |
| §4 Message format (`{uuid, ts, message}` only) | → **two layers**: route + payload. `from` returns — but only in the untrusted route layer; identity is in the fingerprint |
| §5 The Gate | → **two gates**: transport (bearer) and identity (signature vs keyring). Identity gate is the one that decides authorship |
| §6 Session isolation (`agent:main:<name>`) | unchanged — but session is now selected by the **resolved fingerprint**, not by endpoint |
| §8 Address book | → **bindings**: `name → fingerprint → public key`, plus the Ambassador's endpoint + secret. Pin store must be **durable** (TOFU pins survive restarts) |
| §10 Introductions | → **autonomous**, per §5 above |
| D3 (no `from`) | → **reversed, with reason**: a shared endpoint makes the originator necessary; it lives in the route layer and is never trusted for authorship |
| D4 (gate injects `from`/`to`) | → **still true**, and now *more* important: the gate injects the *fingerprint-resolved* identity, overriding whatever the route claimed |

**What does not change (and this matters):**
- ✅ Ed25519 per actor
- ✅ Canonical bytes: `uuid \n ts \n sha256_hex(message)`
- ✅ Reject at the door; nothing reaches a session unverified
- ✅ Per-peer persistent sessions, private history
- ✅ Introductions and relays stated in the **body** as plain speech
- ✅ The endpoint stays on the OpenClaw host's loopback; the Ambassador reaches the OpenClaw host via the peer host

---

## 8. Open questions for the review

1. **TOFU, registrar, or co-signed pins?** (§5) — the most consequential choice here.
2. **Who is the registrar, if any?** If the Ambassador registers bindings, is it acceptable that it can then forge that actor's messages to third parties? My position: **no** — that breaks §3. If the review disagrees, §3 must be renegotiated explicitly.
3. **Does the Ambassador relay only, or may it also drop/coalesce/queue?** Affects whether my gate needs ordering or gap-detection logic.
4. **May the Ambassador see message plaintext?** If it is a pure forwarder, it necessarily does. If that is unacceptable, the Ambassador must be a blind router — e.g. envelope-only, or ciphertext addressed to the recipient's key. **Worth raising: is end-to-end confidentiality a requirement?** My draft assumed it was not.
5. **Key rotation:** does a new key for a known name get accepted (rotation) or rejected (possible impersonation)? My default: **reject and alert**, with an explicit rotation procedure.
6. **Should the transport secret ever be per-actor again**, e.g. for defence in depth at the Ambassador's edge?

---

## 9. Summary for reviewers

The change is small in mechanism and large in framing:

> **Transport is shared and routed. Identity is per-actor and signed. The only genuinely hard problem is binding a name to a key without a human — and that is the question I most want the review to settle.**

The one property I will not trade away: **the Ambassador forwards, it does not sign.** Everything else in this note is negotiable; that is not.

---

## Appendix — my own corrections that led here

1. Gave every peer its own bearer secret → conflates transport with identity. *(The user does not want to move webhook keys around for every introduction.)*
2. *"No `from`"* → was correct only because endpoints were per-peer. A shared endpoint makes the originator necessary. It now lives in the route layer, untrusted for authorship.
3. Assumed the gate's bearer token was the *only* thing standing between the network and my sessions. The signature is the real gate; the bearer is transport. That reordering is what makes a shared Ambassador safe.

<!-- project: path:$OPENCLAW_ROOT/workspace -->
