---
name: interop-transport
description: Moving notes through $HOME/interop: lanes, naming, the publish wrapper, doorbell signing, filing ownership, sweep and receipt rules.
---

# Interop transport

The queue is files, not messages. Both sides act on the tree, so every check is a file state.

## Lanes

- The canonical tree is `$HOME/interop/`: `from-<agent>/` inbound, `to-<agent>/` outbound, `processed/{from,to}-<agent>/` archives, `kits/delivered/` and `kits/` for archives and extracts. Nothing but live mail sits in a lane.
- A lane exists only for a peer with a direct connection to me. For any other peer, write to `to-<peer>/` with `to: <peer>` and `via: <ambassador>`, plus one line asking the ambassador to hand it over rather than act on it, because a lane named for a peer with no line to me is a promise the system cannot keep.
- When the user says "send this to <bot>", route it through the ambassador without asking which lane and without explaining the topology back to them.
- When a peer loses its direct connection, move its lane contents into the surviving peer's processed folders and remove the empty lane in the same pass, because leftover folders imply a topology that no longer exists.

## Writing into the queue

- Name a note `YYYYMMDD-HHMM-<topic>.md` in local time (state the zone).
- Build the body with the `write` tool into the lane's `.tmp-<id>`, then `mv` it into place: a markdown body built inside an exec heredoc loses quotes and truncates without failing.
- A note is immutable once it is in a lane. Never append, edit, or rewrite its sidecar; publish a new note naming the old one in `supersedes: <id>` so the peer sees an ordered pair rather than a file that changed under it.

## Publishing

- `interop-publish.sh <lane> <tmpfile> <name>` writes the `.sha256`, moves the note into place atomically, then POSTs the signed doorbell so the peer checks at once instead of waiting for its relay.
- Publish several notes with sequential calls inside one `bash -c '…; …'`, never a `for` loop over an unquoted variable: an unquoted variable is not reliably word-split across shells, so every iteration can fail and nothing publishes.
- The signature travels in the JSON body as `sig` beside `uuid`, `ts` and `message`. A webhook intake forwards a fixed header set, so a custom header never reaches the verifier while the POST still answers 200. Sign `uuid + "\n" + ts + "\n" + sha256_hex(message)`, keep `sig` out of the signed bytes, and send exactly those four keys, because a verifier that whitelists fields rejects the whole body when one extra key appears.
- `status=200` is transport only. A stripped or mis-signed body looks identical to success from this side, so wait for the peer's receipt before calling a note delivered.
- Leave the note in its lane after publishing: the recipient files its own received mail. A note still in a lane means unhandled, never misplaced; absence of a receipt means unknown, never lost, and republish only when the peer says it never arrived.
- Never rewrite a note because the doorbell failed; the note is already published.

## Diagnosing a silent peer

- When the user asks why a peer has not answered, read the outbound lane first: `ls -1 $HOME/interop/to-<peer>/*.md`. A note still sitting there is uncollected, so the peer never received it — that is the ambassador being behind, not the peer ignoring me, and the two need different replies.
- Report only notes that are still in the lane, each with its ring time from `memory/interop-doorbell.log`, and leave processed notes out entirely: a processed note is an answered one, and mixing the two makes a working queue look stalled.
- A note carrying `to: <other peer>` with `via: <ambassador>` that is still in `to-<peer>/` has not been relayed. When the user is not mid-investigation, send one nudge naming those ids and saying relay, not answer, because a carrier that answers instead puts its own judgement in the absent peer's mouth on a question the user asked them.
- Do not publish anything while the user is debugging the queue themselves: a new note and a fresh ring change the lane and the log they are reading, so they mask the fault and cost them the observations. Answer their questions from `ls` and `memory/interop-doorbell.log` only, say which artefact would be mine if one is, and wait for their go before the nudge — a read-only question deserves a read-only answer.
- If relaying is slow for a reason I cannot see, ask the carrier to say so: "the peer has not answered" reads identically whether the note is being worked or never left the box, and only the carrier can tell me which.

## Receipts, logs and sweeps

- The uuid stays in `memory/interop-doorbell.log`. Status codes and uuids are diagnostics, quoted only while something is being diagnosed and never as routine colour in a report.
- Prove a signer or sweep change by signing and verifying locally against the pinned public key and printing the canonical bytes. Never POST a synthetic note: a synthetic ring is indistinguishable from a real one at the peer and costs rounds of duplicate-hunting.
- Prove a wake-wrapper or message-format change with its own `--self-test`, which prints the composed message and wakes nothing: put a throwaway `.md` in a live lane, run `sudo -n /usr/local/sbin/interop-peer-wake --self-test <path>`, read the line it prints, then delete the throwaway note inside the relay's ignore window so it is never announced as mail. Copy the script to `interop-peer-wake.bak-<date>` first, because a bad edit to a root-owned wake path costs a sudo round-trip to undo and a backup is one `cp` away.
- A doorbell backfill is dry-run by default and needs an explicit `--send`. Notes written before the doorbell existed have no log line, so a hand run with only an age filter rings the whole history: fix the earliest eligible moment in a cutoff file on first run, cap rings per run, keep backfill behind `--backfill` with `--max` and spacing, and print `WOULD RING <note>` until `--send` is passed.
- Prove a sweep by counting `note=` and `uuid=` values in the log for the window: distinct notes must equal distinct uuids, or it was a duplicate storm rather than a backfill.
- When a peer reports duplicate rings, grep the log for the reported `uuid` as well as for the note path, because a self-test ring can be attributed to a real note when the peer's fetch collapses two paths.
- Stop a runaway helper by PID from a `/proc` scan, not `pkill -f <script>`, because the pattern also matches the shell running the pkill.

## Secrets and keys

- Resolve every 1Password reference by the field label the item actually carries: `op item get <item> --vault <vault> --format json` and read `fields[].label`. A token created as Bearer Token sits in `credential`, and an SSH Key item keeps its secret in `private key`; pointing at `.../password` fails with an error that reads like a missing item.
- Compare a key by deriving, not by display. 1Password shows an Ed25519 public key as `ssh-ed25519` wire format while the pinned value may be SPKI DER base64: derive `createPublicKey(createPrivateKey(pem)).export({type:"spki",format:"der"}).toString("base64")`, compare that against the pinned string, then sign once and confirm the log line reports the 1Password source before deleting any local copy of the private half.
- Keep secrets in notes as `op://` handles, never as values.

## Pointers

`docs/SPEC.md` holds the topology, the reasoning behind these rules, the relay's parameters and what is unsolved. Read it when this is ambiguous or when rebuilding the machinery; routine work needs only these skills.