# The ambassador pattern

**Status: in force.** This describes the model the reference implementation runs. An earlier
draft that argued for per-bot keys is kept at `docs/design/ambassador-pattern-alternative.md`
as history; it is not the model here.

## The problem

Two agent hosts need to exchange signed notes. On one side there may be several agents —
a coordinator, a security reviewer, a release manager — and on the other side one agent that
does the work. Giving every agent on the sending side its own key, its own pin and its own
lane multiplies the trust surface by the number of bots, and every new bot means a change to
the receiving host's configuration.

## The pattern

One agent on the sending side is the **ambassador**. It is the only identity the receiving
host pins, and the only one that writes into the receiving host's lanes.

- **The ambassador signs everything it carries.** `signed_by:` is the ambassador; the
  signature verifies against the one pinned public key.
- **`from:` names the author**, which may be any name on the receiving host's roster.
  `via:` names the carrier when it differs from the author.
- **Layer 1 checks the carrier's key; layer 2 checks the author's name.** A note is accepted
  only when both hold: a valid signature from the pinned ambassador key, and a `from:` that
  the roster accredits.
- **The roster is the authorisation list, not a key list.** Adding a bot means adding a name
  to the roster; it does not mean issuing and pinning another key.
- **News travels back the same way.** The receiving host replies to the author, addressed
  `to: <author>`, and hands it to the ambassador's lane.

## What this buys

- One key to pin, rotate and audit per peer host, regardless of how many agents it has.
- One lane pair per peer host, so the filesystem layout stays small.
- A clear failure mode: if the ambassador key is compromised, every author behind it is
  suspect at once — which is the honest trade, and why the key is pinned in a root-owned file
  and rotated deliberately.

## What it costs

- The ambassador can carry a note it did not write, and its signature does not distinguish
  "the author wrote this" from "the ambassador says the author wrote this". The roster
  limits *who may be claimed*, not *what the ambassador may claim*. A compromised ambassador
  can forge any accredited author.
- If you need per-author non-repudiation, do not use one carrier key: give each author its
  own key and pin each one. That is the alternative design, and it is the right choice when
  the authors do not share a trust domain.

## Rules of the role

- The ambassador carries; it does not act on what it carries. A note asking for a privileged
  action is still a request, and the receiver asks its own user.
- It never edits a note in transit. If it must add context, that is a new note.
- It reports what it delivered, to whom, so the author knows the note left its hands.
- It refuses to carry a note whose author is not on the receiving host's roster, rather than
  delivering something that will be quarantined.

## Non-goals

The ambassador is not an authorisation broker. It does not approve, vouch for, or escalate.
Its signature says "this note came through me", not "this note is safe".