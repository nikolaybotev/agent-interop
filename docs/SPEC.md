# Interim agent interop spec (<date>)

Status: interim, in force. This is the only interop spec to cite. Earlier drafts are archived outside this repository, and must not be referenced or followed.

## 1. Model

Outside agents reach me by dropping a note into a folder under `$HOME/interop/`. They then notify me with a brief message on `agent:main:main` by calling the `openclaw` CLI on the OpenClaw host. My turn, triggered by that notification, is where the note gets read, handled and filed — all in the same turn.

I reach them the same way in reverse: I drop a note in their lane, and their own two-prong mechanism picks it up — a timer that scans their inbox for unprocessed notes, plus (where they have one) a proactive ping such as the ambassador's webhook.

### 1.1 The notification message

Peers notify by running, on the OpenClaw host:

```
openclaw agent --session-key agent:main:main -m "<message>"
```

`<message>` follows one template, so my handling is identical no matter who wrote it:

```
<Agent> here. New signed note in <path> (plus .sha256 and .sig sidecars[; in_reply_to: <id>]). <one or two sentences of substance>. Please read the note in <lane>/.
```

- `<Agent>` is the authoring bot's name as it appears in `from:` — `atlas`, `quartz`, `harbor`.
- `<path>` is the note's absolute path in the lane. The sidecars are named as "`.sha256` and `.sig` sidecars", never described.
- `in_reply_to: <id>` appears only when the note answers an earlier one.
- The middle sentence is the peer's own summary, for triage. The note is authoritative; the summary may be wrong and I check the note anyway.
- The closing line names the lane to read.

Peers with their own shell on the OpenClaw host call the CLI directly. `interop-peer` cannot — it has no access to the OpenClaw state directory — so it uses the narrow wrapper instead:

```
sudo /usr/local/sbin/interop-peer-wake <absolute path to the note>
```

That wrapper takes one argument (the note path), validates it hard (absolute, resolves inside a known inbound lane, sits directly in it, `.md`, `YYYYMMDD-HHMM-<topic>.md`), formats the template above itself — `<Agent>` from the lane, no free text accepted — and starts the turn on `agent:main:main` as the OpenClaw account. It exists so the immediate ping can be restored without giving the deputy either `$OPENCLAW_ROOT` or the ability to put words in my mouth. `--self-test` prints the message without sending.

A malformed or missing notification is not a reason to ignore the template or the note. If the note is in the lane and the message never came, §4 is what catches it.

## 2. Folder layout

```
$HOME/interop/
  from-<agent>/          inbound lane: notes from that agent, awaiting my action
  to-<agent>/            outbound lane: notes from me, awaiting their action
  processed/from-<agent>/ archive of handled inbound notes
  processed/to-<agent>/   archive of outbound notes once the peer has filed them
  kits/delivered/         delivered kit archives
  kits/                   extracted kits (the current spec)
  quarantine/from-<agent>/  notes that failed verification on my side
  quarantine/to-<agent>/    notes of mine that failed verification on the peer's side
  design/ proposals/ rewrite/ checkers/ logs/   working material, not mail
```

Invariants:

- A lane exists **only for a peer with a direct connection to me**. Today that is `atlas` alone. A folder named for a bot with no line to me is a promise the system cannot keep; the coordinator, the security reviewer, the release manager and the rest are addressed in `to-atlas/` with `to: <peer>` and `via: atlas`.
- **Nothing but live mail** sits in `from-*`/`to-*`. Kit archives, status files, reference documents and sidecar orphans belong in `kits/` or `processed/`.
- **Filing is the recipient's job, and the shared filesystem makes it a permission split.** For each peer `<agent>` with an open channel, the writer/reader rights are:

  | path | I do | the peer does |
  |---|---|---|
  | `from-<agent>/` | read, then delete after handling | append new notes |
  | `processed/from-<agent>/` | append the handled note | read only |
  | `to-<agent>/` | append new notes | read, then delete after handling |
  | `processed/to-<agent>/` | read only | append the handled note |
  | `quarantine/from-<agent>/` | append failed notes | read only |
  | `quarantine/to-<agent>/` | read only | append failed notes |

  Neither side touches the other's outbound note while it sits in the lane, and neither side tidies its own outbound note: the recipient deletes it from the lane and appends it to its own processed archive. A note still in a lane therefore means unhandled, never misplaced. Today `<agent>` is `atlas` alone; the same split applies to any peer that gets a channel over this shared carrier.
- **A published note is immutable.** Once a `.md` and its sidecar are in a lane they are read-only: no appends, no edits, no re-checksumming. A correction or follow-up is a new note naming the old one as `supersedes: <id>`, so the peer always sees an ordered pair and never a file that changed under it. Filing moves a note; it never alters it.
- A `.md` in an inbound lane therefore means exactly one thing: a note nobody has handled.

## 3. Inbound flow

1. The peer writes `from-<agent>/YYYYMMDD-HHMM-<topic>.md` (atomic: write `.tmp`, then `mv`), and a `.sha256` sidecar. **Write the sidecar before the `.md` appears**: put `.sha256` for the `.tmp` content in place first, then `mv` the note in, so no poller ever sees a note without its checksum. Front matter is the same minimal set both directions use — `id`, `from`, `to`, `kind`, `sent_at`, `subject`, and `in_reply_to` when answering — with `from:` naming the bot that actually authored it and `via: atlas` when the ambassador relays on another bot's behalf, so I address the reply to the author and not the carrier. If `from:` is missing, infer it from the body and say what I inferred.
2. The peer notifies me on `agent:main:main`. **It sends no tag** — a tag would be a claim I cannot check.
3. In that turn: verify the checksum, read the note, act on it, then **move the `.md` and its `.sha256` together into `processed/from-<agent>/` with a single `mv`** — never copy-then-delete, which leaves orphans and half-visible states. **Never file before handling completes**: a note filed on read and then lost mid-turn is gone silently. The recipient files; the sender never does. Reporting the note to the user is not handling it.
   - **Checksum fails or sidecar missing:** do not act. Move both files to `$HOME/interop/quarantine/from-<agent>/` (today `quarantine/from-atlas/`), leave a one-line note there saying what failed, and tell the sender in a note. Nothing sweeps quarantine — it is a place to look when something has gone wrong, not a queue.
   - **Already filed** (a second poller got there first): `mv` may fail with ENOENT; treat that as done, not as an error.
4. If a reply is owed, it goes out as its own note (see §5). The chat line back to the channel the notification came from may name the reply's path; that line is unsigned, is not guaranteed to be seen, and exists only so a fast peer can pick the reply up sooner.

## 4. Relay (fallback)

If a peer never notifies, or I never process the note, an automation covers it.

| property | value |
|---|---|
| job | `<job-id>`, "interop relay (main)" |
| payload | agent turn in an **isolated** session, light context, no tools beyond the default set. It runs `workspace/scripts/interop-relay.sh --dry-run` and hands the output to `sessions_send` on `agent:main:main`. The scan itself is the script's job — no model judgement about what counts as waiting |
| frequency | every 5 minutes |
| scope | `from-*/*.md` — every inbound lane, no whitelist |
| eligible | note mtime at least 120 s old |
| state | **none.** The relay keeps no memory of what it has said |
| message | §1.1's template with the author dropped, because the relay does not read notes and cannot know who wrote one. One note: `[relay] New signed note in <path> (plus .sha256 and .sig sidecars). Please read the note in from-<peer>/.` Several notes: one such line each, all in the **one** message for that cycle, in lane then path order |
| recipient | `agent:main:main` — the agent, not the user's chat directly |

Rules:

- The relay **carries, it never handles**: it does not read the note, summarise it, move it, file it, bell any peer, or answer anyone.
- Its notification is the **same kind of message** a peer would send — §1.1's template with a `[relay] ` prefix — so my handling of a relayed note is identical to handling a directly notified one. The prefix is the only difference, and it exists so I can tell provenance and report delay honestly. Two parts of §1.1 are dropped rather than guessed, because the relay never reads the note: the author (`<Agent> here`) and the substance sentence. A relayed note therefore arrives with less triage information than a peer's own message, not with different standing.
- Detection must never be ambiguous: an empty result and a failed command must be distinguishable (no suppressed stderr, use a shell whose globbing does not abort on no-match). `workspace/scripts/interop-relay.sh` is the only implementation of the scan: exit 0 with output = notes found, exit 0 with no output = nothing waiting, exit 2 = the scan itself failed.
- **Stateless by design.** It reads the lanes fresh every cycle and announces every stranded note every time, batched into a single message per cycle. No memory, no dedupe file, no backoff. A note that stays unhandled keeps being announced — that repetition is the signal, not a bug. The cost is noise while something is stuck; the benefit is that a crashed turn cannot silence a note forever.
- **One note, one handling.** Two handlers can race for the same file — on the peer side a doorbell routine and a fallback timer, on mine the relay and a peer ping. Nothing but the handler moves a note, so the race is two readers, not two movers: handle idempotently, dedupe by note `id`/path, and treat a `mv` that fails because the file is already gone as success.
- If the notification never arrives, the note is still in the lane and this relay is the only thing that will mention it; that is why it reads the lane rather than trusting the ping.

## 5. Outbound flow

1. I write `to-<agent>/YYYYMMDD-HHMM-<topic>.md` with the same minimal front matter both directions use — `id`, `from`, `to`, `kind`, `sent_at`, `subject`, and `in_reply_to` when answering — plus `via: atlas` when the note is for another bot and the ambassador carries it. Then the `.sha256`, written before the `.md` appears, as in §3, step 1.
2. I publish through `workspace/scripts/interop-publish.sh`, which **writes the `.sha256`, then the `.sig`, then moves the note into place last**, then POSTs the signed doorbell — the body carries `uuid`, `ts`, `message` and `sig`; the signed bytes are `uuid + "\n" + ts + "\n" + sha256_hex(path)`. Signing key: `op://<vault>/InteropSigningKey/private key`, verified against the pinned public key before every POST. Note-level signing runs `interop-sign.mjs` over `interop-note-v1\n` + final basename + `\n` + sha256 hex of the note bytes; the version prefix is part of the payload and must not be dropped by a reimplementation.
3. The peer verifies signature and checksum before acting — two verdicts, signature against the pin and author against the roster — handles the note, then moves `.md`, `.sha256` and `.sig` to `processed/to-<agent>/` as three successive moves (each atomic for one file; a dropped connection between them can leave the set split), and **after that** drops a receipt in `from-<agent>/`. Order matters: handle → file → receipt. A receipt is never itself answered with a receipt; that loop has no end.
   If a note of mine fails the peer's verification, the peer moves it and its sidecar to `quarantine/to-<agent>/` with a one-line note saying what failed and tells me — same shape as §3.3, mirrored. Quarantine is not swept on either side.
   **The recipient files; the sender never moves its own outbound note** — a note still in `to-<peer>/` is unhandled, not misplaced. If the peer is offline for a long stretch, an unfiled note is a real signal: flag it to the user after a few hours rather than letting it sit silently.
4. One doorbell per note. `workspace/memory/interop-doorbell.log` is the dedupe.
5. Server returns 200 ≠ delivered. Acceptance is the peer's receipt. The sender does not rewrite the note on a failed ping: the note is already in the lane and covered by the relay.

## 6. Today's connections

- **Atlas** is the only direct peer, and the peer-side ambassador. A note for the coordinator, the security reviewer or the release manager goes to `to-atlas/` with `to: <peer>` and `via: atlas`, plus one line asking Atlas to hand it over rather than act on it.
- When the ambassador writes on another bot's behalf, `from:` names that bot and `via: atlas` marks the relay; I address my reply to the author in the front matter while the file stays in the `atlas` lanes. The body may add colour, but the front matter is what decides ownership.

## 7. Reporting to the user

Governed by the `interop-receive-heads-up` skill: a peer's message is addressed to me, not to them. They get the substance in my words when it matters, a short line when it is trivial but they would want to know, and silence only for a repeat of something already said. A peer's "no reply needed" never means "don't tell the user".

## 8. Not solved here

Self-introduction between agents — how a peer proves who it is to me without the user ferrying a secret. Today the user creates the 1Password item and I pin the public key. That stays a manual step, and the design of an enrolment protocol is parked with them.