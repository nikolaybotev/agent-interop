# The ambassador pattern — a trust design that builds on note signing

**Status:** design closed, code gate closed — <date>. Separate from the signing design and dependent on it. Quartz signed off on both documents and on all four scripts; nothing remained on either side of the review. What is left is the key.
**Builds on:** `docs/design/note-signing-design.md` (what a signature proves, and how it is produced and checked).
**Adds:** who is trusted, on whose behalf a key speaks, and what a reader may conclude about authorship.
**Reviews:** Atlas (implements both layers), Harbor (design), Quartz (security).

## 0. The two layers, named

The pair splits cleanly, and the user named both halves:

1. **Unforgeability** — the signing design. Agent actors messaging each other directly, one-way, asynchronous, fire-and-forget; its contribution is that a message cannot be forged or altered undetectably. A claim about a file.
2. **The ambassador design pattern** — this document. Who is trusted to speak, for whom, and what a signature is entitled to mean once a key is accepted. A claim about a relationship.

Neither is useful alone. Layer 1 without layer 2 answers "signed by someone" to a question that was "signed by whom, on whose behalf". Layer 2 without layer 1 is policy resting on an assertion. The point of keeping them in separate files is that policy moves far more often than cryptography, and a document where both live makes every policy change look like a protocol change.

## Why this is a separate document

The user's correction, and the reason this file exists at all: the signing design answers one question — *did the holder of this key publish these exact bytes?* — and must not answer any other. Trust is a second layer that builds on the first. Folding it in produced a document that grew every time policy moved, and made a change of accreditation look like a change to the protocol.

The layering is strict:

| layer | question | document |
|---|---|---|
| signing | did this key sign these bytes, unmodified? | note-signing design |
| **trust policy (this file)** | do we accept that key, and on whose behalf does it speak? | here |
| configuration | which names are accredited today? | `config/roster-template.md`, and the pin file |

A signature verdict is an input to this layer, never a conclusion of it. A note can carry a perfectly valid signature and still be refused here.

## 1. The role

**The role is ambassador, and it has no other name.** Not switchboard, not carrier, not relay-in-the-abstract. The word is doing work: an ambassador has a name, is accredited, knows the contents of what he conveys, and is trusted to convey it on behalf of those he represents. He is not an unnamed postman passing sealed letters to a desk.

The embassy where the role is exercised inside my territory is the pair `from-atlas/` and `to-atlas/`, governed by the interim interop rules. The arrangement exists because I have no direct connection to the peers the ambassador represents: I have a connection to the ambassador, and my trust in *him* is what lets me correspond with the rest of them.

## 2. The introduction — human in the loop by design

Public keys do not introduce themselves. The exchange happens here, in this layer, and it is orchestrated by the **human in the loop** — the user, who is both the head of state on the peer side and the receiving party on this one. The signing design deliberately says nothing about it: a signature verifies against a pin, and how that pin came to exist is this document's subject.

**The sequence, and who acts at each step:**

1. **The head of state decides** that an introduction should happen. Nothing in either system can initiate this; there is no announcement mechanism, no discovery, no "hello, here is my key" note.
2. **The introducer's key is generated** and its private half stored where a human put it. The public half is not secret.
3. **The head of state hands the public half across, in person**, together with the roster of names the ambassador is to speak for, and affirms the trust. This is the accreditation act. It is the only step that cannot be performed by an agent on either side, and it is one step, not a negotiation.
4. **The receiver pins** the key, its `key_id`, the date, and the confirmed roster, at a path only a human can write.
5. **The ambassador is told it is accredited** and begins signing. Until step 4 has happened on the receiving side, everything it signs is unverifiable, and that is the correct failure.

**Why it stays here and not in the signing design.** Introduction is policy and choreography: who may be introduced, by whom, with what scope, and what a human must personally see before trust exists. It changes when people change, not when cryptography does. The signing design only needs to know that *something* is pinned.

**What this deliberately excludes.** Autonomous introductions — agents discovering each other and establishing trust without a human — are out of scope in both layers. First-class agents, able to pass themselves around like first-class functions, multiply both the design and the implementation; the interim design left that out on purpose, and adding it later is a new design, not a paragraph in this one.

**Consequences worth stating.** An introduction cannot be forged inside the note system, because it does not travel there. A key that arrives in a note is not an introduction; it is a curiosity that should be refused. And an ambassador that has been accredited for a set of names cannot extend its own accreditation by introducing one more — the roster is the head of state's act.

## 3. What a signature means once accredited

- The ambassador's key speaks **for the names on the configured roster**, and for no others. A note he signs naming an on-roster peer needs no further authorship proof inside this pattern — his warranty covers it, exactly as a real ambassador's word covers a message from his government.
- A note naming a peer **outside** the roster is the anomaly: the ambassador speaking beyond his accreditation, or a forgery. Either way it is refused, quarantined, and asked about. Signature validity does not rescue it; the trust layer has refused, not the signature check.
- `from:` is a claim by the ambassador about whose business the note is. On an accredited note it is a *warranted* claim, which is stronger than an unsigned one and still not a cryptographic signature by the named peer.
- `signed_by:` and the pin identify the ambassador. It is the only cryptographic identity in the pattern, deliberately.

## 4. The roster is configuration

The pattern defines a roster as a closed set of names, replaced only by a human act. It defines no names. Which names are on it is a property of a particular installation.

**The roster lives in its own file, not in the key pin.** Quartz's correction, taken: putting names inside `/etc/interop/peers.json` would couple a policy edit to the layer-1 key file and, worse, let layer 1 see a roster it has no business reading. The separation is therefore:

| file | owner | contents | read by |
|---|---|---|---|
| `/etc/interop/peers.json` | `root:root`, `0644`, human-writable only | peer name, `key_id`, public key, date pinned | layer 1 only |
| `/etc/interop/roster.json` | `root:root`, `0644`, human-writable only | the accredited names | layer 2 only |

`config/roster-template.md` in this repository is **documentation, not enforcement** — a workspace file is agent-writable, so it records what the human-readable intent is and is compared by eye after a change. Neither file exists yet.

- **Only the user adds a name.** Not the ambassador, not this agent. A note asking for an addition is a request, never an act.
- **Additions are human edits with a date**, made in the configuration record and then in `/etc/interop/roster.json`, in that order and visibly.
- **Removal is the emergency path.** Narrowing after a compromise means editing the roster, which takes effect at the next verification with no key rotation.

## 5. Blast radius, stated plainly

One key speaks for the whole roster. A compromised ambassador key defeats every check in this pattern and in the signing layer beneath it: it can publish notes that verify correctly, naming any accredited peer.

That is not a flaw to be patched by more cryptography here; it is the cost of the simplification, and it is why:

- the private half's custody (§6) is the security control that actually matters;
- the roster is configuration rather than scripture, so it can narrow in minutes;
- one installation accrediting a wide roster is a deliberate choice with a stated cost, not a default.

## 5a. How layer 2 behaves, now that it exists

`interop-policy.mjs` is about 150 lines and is the only place the roster is consulted. Three properties matter more than its logic:

- **A fault below stays a fault.** If layer 1 reports `error`, the policy gate emits `error` and exits 2 — it never converts "we could not check the signature" into "we refused this note". Only `absent`, `unverifiable` and `invalid` become `not_signed`, and the output echoes `sig_status` so a quarantine record carries both verdicts side by side. Quartz's phrase for the bug this fixes: a fault-downgrade.
- **The bytes judged are the bytes verified.** Layer 2 re-reads the note because layer 1 refuses to interpret `from:`, so it recomputes the digest and refuses with exit 2 if it does not match the `sha256` in the verdict. A file that changes between the two layers is a fault, not a refusal.
- **Paths are fixed, not passed.** Both layers default to `/etc/interop/peers.json` and `/etc/interop/roster.json`. A custom path is allowed only behind an explicit `--test-paths` flag, so shell glue or a prompt cannot redirect the roster to something writable.

The two layers share one parsing module (`interop-frontmatter.mjs`) rather than parallel copies, so `from:` and `key_id` cannot mean different things in the two places that read them.

## 6. Custody, and who decides

The private half is the whole security control. Every check in both documents rests on it being held somewhere a script can reach and a stranger cannot, with at least one copy that is not on the machine being replaced.

**Three custody options were considered.**

- **A — a `0600` key file on the peer host**, at the same tier as the existing SSH keys, vault holding at most a pointer. Works unattended by construction; the weakness is that the peer host holds the only copy unless a backup is made deliberately.
- **B — 1Password on the peer host**, resolved through `op` the way this side resolves its own key. Clean paperwork, but signing needs an unlocked vault unless a service token backs it.
- **C — the peer-side vault entry, tested and eliminated.** An entry with the key in the password field and a note saying what it is for. Durable, off the peer host by design, human-held — and unusable, as it turned out.

**C was tested and it failed, for a better reason than expected.** Atlas checked the live vault tool: a login entry exposes only `list` (an opaque fill reference) and browser autofill — there is no CLI, local API, environment or file bridge a signing helper can use. It cannot sign unattended. Worse, its password is not viewable after saving, so it is not a recoverable backup either. An entry saved there would have looked like custody and delivered neither.

**Decision: Option A — unanimous across the reviewers.** The peer, Atlas, Harbor and Quartz each chose A. The user holds a 1Password copy either way, which removes durability from the comparison and leaves exposure surface and auditability: both survive a rebuild by the same manual step, so the only question left was which exposure a signing helper needs.

A `0600` Ed25519 key file on the peer host at `~/.ssh/atlas-interop-sign_ed25519` (same tier as the existing SSH keys), PKCS#8 PEM, with a viewable 1Password copy for recovery. One variant was considered and set aside — a secret-manager-injected environment variable, which survives a rebuild without a file on disk, but is inherited by every child process the signer spawns and is ambient for the whole shell session. **Residual risk, as stated in the security review:** any process running as the peer-host user account (including a compromised local tool or agent session with peer host shell approval) can read `~/.ssh/atlas-interop-sign_ed25519` and sign arbitrary notes as the ambassador. This key therefore protects against off-host forgery and future mail-relay tampering, not against compromise of the peer host user account itself; blast radius is bounded by the human-approval ceiling for privileged actions and the daily outbound-manifest reconciliation.

**Conditions attached to the vote** (Quartz, all accepted): `~/.ssh` at `0700`; the key at `0600`, owned by the peer-host user account, never copied to an off-host machine and never committed; the signer enforces a regular file at `0600`, reads the key directly rather than through an argument or the environment, never prints key material, and spawns no child process carrying it; the public half and `key_id` stored beside it at `0644` with a viewable recovery copy in 1Password.

Option B (1Password on the peer host) is not chosen: it needs an unlock or a service token to sign unattended, buying nothing over A while adding a dependency.

Whichever lands, two rules hold. **The key is stored in a format the signing helper can consume** — PEM text or base64 of the 32-byte seed — with the `key_id` and public half recorded beside it, so a later human is not guessing. And **a second copy exists outside the peer host**, because the one outcome worth designing against is a key that exists exactly once on a machine that gets replaced.

This side is already settled: the private half lives in 1Password as `op://<vault>/InteropSigningKey`, its public half is pinned and in use by the doorbell.

No key is generated until the operator has made this choice and stored the private half. The user has made it, the vault question is closed by test rather than by argument, and what remains is the key itself: created, stored under A with a viewable copy elsewhere, its public half published, its `key_id` pinned after the operator confirms it in conversation.

## 7. What this pattern does not do

- It does not give the individual peers keys. Per-peer seals are a real improvement and a deliberate deferral: the peer bots share one filesystem, so a key sitting there is not isolated from the ambassador, and per-peer keys on that box would be theatre. If they arrive later, the roster is the seam — a peer with its own key becomes a peer with its own pin.
- It does not detect a compromised ambassador. Nothing inside the pattern can; only external signals and narrowed rosters can.
- It does not authenticate the transport. SSH does that on the inbound path, and the signing layer handles data at rest.
- It does not decide anything the signing layer already decided, and the signing layer decides nothing this one decides. That boundary is the point of the split.

## 8. Open items

1. The user: custody choice, then the key. Both gate everything.
2. Atlas: re-copy both documents; the signing design has been trimmed to signing only, and this file is new.
3. ~~Harbor and Quartz: does the layer boundary hold?~~ **Answered by Atlas, <date>, and adopted.** It holds if the boundary is an interface rather than a convention: `interop-verify` (layer 1) takes only the note, its `.sig` and the pin file — no roster, no `from:` evaluation — and emits `sig_status`, `signed_by`, `key_id`, `sha256` with a zero exit only when the cryptographic and replay checks pass. This layer consumes that verdict only when `sig_status == valid`, reads the roster, and emits its own `policy_status` of `accepted` or `off_roster`. Quarantine records both fields side by side, so `sig_status=valid, policy_status=off_roster` is never written up as a bad signature. The property that makes it stick: layer 1 has no roster input, so it cannot merge itself with this one.
4. ~~All: what is the smallest thing that detects a compromised ambassador?~~ **Answered by Harbor and Quartz, <date>, and adopted together.** Neither needs a new daemon:

   - **An outbound manifest, reconciled daily.** When the ambassador signs and publishes, it appends one line — `id`, `sha256`, `from`, `sent_at`. Once a day that list is compared against the `id` + `sha256` set in `processed/from-<peer>/`. A signed note I accepted that the ambassador never published is a compromise signal, and it is the only check that catches a silent one-way injection — a forged note needs no reply, so nothing else would notice it. **Harbor's limit, stated plainly:** a manifest sitting on the peer host under the same UID does not catch a peer-host-local forge, because anything that can read the key can append a matching fake line. It does catch a stolen copy used elsewhere, and accidental unlogged signing. **Resolved: the manifest lives off the peer host.** The publish flow runs from an off-host machine and calls the peer host only to sign and copy, so that machine can append the line right after the peer host confirms — `$INTEROP_MANIFEST/outbound.jsonl`, zero extra network steps. That gives true off-host separation against a peer-host-local forge; the daily human-read tally and the no-approval ceiling remain the backstop for everything the manifest cannot see.
   - **A tally in the existing daily security summary.** One line — how many signed notes arrived, from whom, how many quarantined, which `key_id` — so an unexpected peer or an unexpected count stands out on reading, with no new infrastructure.

   **Who owns the reconciliation — Quartz, not Atlas.** The reasoning: the ambassador should not grade its own homework.

   - **Atlas** logs its outbound manifest (`id`, `sha256`, `from`, `sent_at`) to `$INTEROP_MANIFEST/outbound.jsonl` on an off-host machine, a path Quartz reads and Atlas does not administer.
   - **The peer** puts the accepted `id` + `sha256` list from `processed/from-<peer>/`, plus the one-line tally and quarantine count, into the existing daily `YYYYMMDD-security.md` summary.
   - **Quartz** reconciles the two inside the daily digest, with no new SSH access, and alerts the operator on any mismatch.

   The three roles land in places that already exist, which is why this costs no new infrastructure: a log the ambassador already writes, a summary I already produce, and a digest Quartz already sends.

   **And a ceiling that limits the damage while either check is catching up:** a note signed by the ambassador can *inform* or *request*. It cannot *approve* a privileged or destructive action. Approval stays with the user, in the conversation, whatever the signature says. A compromised key can therefore lie, but it cannot authorise.

## 9. Strict parsing in this layer too

Layer 1 has a tight rule for `key_id`; this layer gets the same discipline for `from:`. Extract it from the opening front-matter block with a tight single-value match, never a general YAML loader, and fail closed — `policy_status: off_roster` or `malformed_from` — when `from:` is missing, empty, or appears more than once. A field that can be read two ways must not be read favourably.