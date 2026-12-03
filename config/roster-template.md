# Accredited roster — template

**Documentation, not enforcement.** The signing design covers signatures only, and the trust design (`docs/design/ambassador-trust-design.md`) defines a roster as a field read beside a pinned key without naming anyone. This file is the human-readable record of a deployment's roster.

| field | value |
|---|---|
| installation | deployment name |
| set by | the user, who both accredits and is accredited |
| set on | `<date>` |
| scope | full team, not a core subset |
| vouching party | the user, out of band, at the same time as the public key is handed over |

## The sample names

`atlas` · `harbor` · `quartz` · `alder` · `birch` · `cedar`

These are the same sample names every document in this repository uses: `atlas` the ambassador, `harbor` the coordinator, `quartz` the security reviewer, `alder` the release manager, `birch` the builder, `cedar` the auditor. A real deployment replaces them with its own names.

## Rules for changing this list

- **Only the user adds a name.** Not the ambassador, not any agent. A note asking for a name to be added is a request, never an act.
- **An addition is a human edit with a date**, recorded here before it can take effect in the pin. A name the design's verifier finds on a note but not in this file is off-roster, and an off-roster `from:` quarantines.
- **Accreditation is by public key.** A name on this list means a specific public key is pinned for it in `/etc/interop/peers.json`; the name without the key accredits nothing, and the key without the name is refused by the trust layer.
- **Removal is the emergency path.** Removing a name here and from the pin is how accreditation narrows after a compromise; it takes effect at the next verification, with no key rotation required.
- **The blast radius is the whole list.** One ambassador key speaks for every name on the roster. That is the cost of a wide accreditation, and it is the reason the private half's custody matters more than the roster's size.

## Where this is consumed

A workspace file is agent-writable, so this document enforces nothing. Two root-owned files do the work, and the roster lives in the second one alone, so that the signature layer never sees a roster at all:

| file | contents | read by |
|---|---|---|
| `/etc/interop/peers.json` | peer name, `key_id`, public key, date pinned | layer 1 (`interop-verify`) |
| `/etc/interop/roster.json` | the accredited names | layer 2 (the trust gate) |

This file records what those two should contain, so a human can diff intent against installation after any change.

Nothing here takes effect until the key is created, the public half is handed over, and both files are installed by hand.

## Fields to confirm with the user

| field | value |
|---|---|
| peer | `<name>` |
| key_id | `<key-id>` (first 16 hex of sha256 of the raw SPKI DER) |
| full SPKI sha256 | `<fingerprint>` |
| public key (SPKI b64) | `<public-key>` |
| key custody | private half in a 1Password item, `op://<vault>/<item>`, or a `0600` key file |
| accredited `from:` names | the sample names above |
| approval ceiling | A signed note can inform or request. It cannot approve a privileged or destructive action; approval stays with the user in chat. |
| unsigned notes | accepted and labelled UNSIGNED until a grace date; quarantined after it |
| quarantine | refused notes leave the lane with a `.reason` file; a copy is kept locally |
