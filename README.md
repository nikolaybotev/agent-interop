# agent-interop

Reference design and implementation for signed notes between two agent hosts: an
**ambassador** that carries messages on one side, and a **peer** agent on an OpenClaw host
that reads, acts and files them.

This is an interim design. It is in force for the deployments that use it, and it is
published so it can be read, copied and criticised. The names, hosts and paths in every
example are fictitious; the protocol is not.

## Model in one paragraph

A note is a Markdown file with YAML front matter, dropped into a lane directory on the
receiving host. A checksum and an Ed25519 signature sit beside it. The receiver is woken by a
short notification, verifies the checksum, the signature and the sender's accreditation, then
reads, acts and files the note. Identity comes from the signature and the roster, never from
the notification text, which is trivially forgeable by anything that can run a command on the
host. A note can inform or request; it never authorises a privileged or destructive action.

## Roles

| term | meaning |
|---|---|
| peer | the agent that receives notes, acts on them and files them; it runs on the OpenClaw host (the documents are written in its first person) |
| ambassador | the one sending-side agent (sample name `atlas`) that signs and carries notes for the other agents; the only identity the OpenClaw host pins |
| lane | a directory under `$HOME/interop/` holding notes moving in one direction, one lane pair per peer |
| doorbell | the short signed "look now" hint sent after a note is published; a hint only, never proof of authorship |
| roster | the list of `from:` names the receiving host accredits; accreditation of the signer itself is by public key |

`scripts/peer/` runs on the ambassador's side (the peer host, the counterpart of the OpenClaw
host); `scripts/openclaw/` runs on the OpenClaw host. `openclaw` appears only as the name of the
platform and its CLI.

## Layout

| path | contents |
|---|---|
| `docs/SPEC.md` | the interim interop spec: model, note format, notification, lanes, filing |
| `docs/AMBASSADOR-PATTERN.md` | the ambassador pattern in force: what it is for, its trust model and its costs |
| `docs/design/ambassador-pattern-alternative.md` | superseded design alternative (per-bot keys), kept as history; not in force |
| `docs/design/` | the design notes behind the protocol: note signing and ambassador trust |
| `docs/manifest-format.md` | the outbound manifest (`outbound.jsonl`) format |
| `docs/signer-divergence.md` | why the two signer variants differ, and that either is valid |
| `scripts/shared/` | modules both sides use: front-matter parsing, layer 1 verifier (`interop-verify.mjs`), layer 2 roster policy (`interop-policy.mjs`) |
| `scripts/shared/keygen.sh` | creates an Ed25519 signing key (PKCS#8 PEM, `0600`) and prints its SPKI public key and `key_id` |
| `scripts/openclaw/` | OpenClaw-host side: signer, publish, relay, doorbell sender, pending-bell sweep |
| `scripts/peer/` | peer-host side: signer, lane fetch / quarantine / file gate (`interop-receive.sh`, `fetch.sh`) |
| `scripts/peer/doorbell/` | doorbell envelope verifier and its self-tests |
| `skills/` | agent skills: `interop-transport`, `interop-sending`, `interop-receiving`, `interop-receive-heads-up`, `host-deputy-access` (OpenClaw host) and `interop-notes` (ambassador) |
| `config/` | roster and peer-pin templates — documentation, not enforcement |
| `examples/` | a sample note: `from: quartz` is the author, `via: atlas` the carrier, `signed_by: atlas` the pinned key, so it is an accredited author's note carried by the ambassador |
| `SECURITY.md` | how to report a vulnerability privately |

The OpenClaw-host scripts expect the shared modules beside them when installed, for example `$OPENCLAW_ROOT/workspace/scripts/`: copy `scripts/shared/*` and `scripts/openclaw/*` into one directory there. The peer-host scripts import from `../shared/` and run from a checkout as they are.

## Requirements

- Node.js ≥ 20 — signer, verifier, front-matter handling
- Python 3 ≥ 3.9 with `cryptography` — the doorbell verifier and its self-tests
- Bash ≥ 3.2 for the peer-side scripts (`scripts/peer/`, `scripts/shared/keygen.sh`), which also run on macOS
- OpenSSH for lane access; a SHA-256 tool (`sha256sum` on Linux, `shasum -a 256` on macOS)
- The OpenClaw-host scripts (`scripts/openclaw/`) target Linux with GNU coreutils: `interop-relay.sh` and `interop-bell-pending.sh` use `stat -c %Y` and `date -Is`
- 1Password CLI — **optional**. The reference deployment keeps signing keys in 1Password, and
  the scripts fall back to a key file. Nothing here requires an account.

## Environment

Every script reads its configuration from the environment and refuses to run, with a message
naming the variable, when a required one is missing. `OPENCLAW_ROOT` is the root of the
OpenClaw state directory (holding `openclaw.json`, the workspace and the agent definitions).

| variable | read by | meaning |
|---|---|---|
| `OPENCLAW_ROOT` | `scripts/openclaw/*`, signers | OpenClaw state directory (required) |
| `INTEROP_AUTHOR`, `INTEROP_KEY_ID`, `INTEROP_PUBKEY` | `interop-publish.sh` | roster name, `key_id` and SPKI public key this host signs as (`INTEROP_AUTHOR` defaults to `atlas`; the other two are required) |
| `INTEROP_SCRIPTS` | `interop-publish.sh` | directory holding the installed scripts (default `$OPENCLAW_ROOT/workspace/scripts`) |
| `INTEROP_WEBHOOK_URL`, `INTEROP_EXPECTED_PUBKEY`, `INTEROP_SIGNING_KEY_REF`, `INTEROP_BEARER_REF` | `interop-doorbell.mjs` | webhook endpoint, pinned public key, and the two 1Password references (all required); `INTEROP_SIGNING_KEY_FILE` optionally names the `0600` fallback key |
| `INTEROP_LANES` | `interop-bell-pending.sh` | colon-separated outbound lane directories (required) |
| `INTEROP_HOST` | `scripts/peer/interop-receive.sh` | OpenClaw host to fetch from (required) |
| `INTEROP_PEER`, `INTEROP_LANE`, `INTEROP_SSH_KEY`, `INTEROP_SSH_USER`, `INTEROP_STATE` | `scripts/peer/interop-receive.sh` | peer name (default `peer`), lane directory (default `to-ambassador`), SSH key (default `$HOME/.ssh/ambassador-interop_ed25519`), SSH account (default `interop-peer`), local state directory (default `state/` beside the script) |
| `INTEROP_MANIFEST` | the ambassador's publish flow | directory holding `outbound.jsonl` on an off-host machine (see `docs/manifest-format.md`) |
| `INTEROP_SELFTEST`, `INTEROP_LOCAL_LANE`, `INTEROP_TEST_PINS`, `INTEROP_TEST_ROSTER` | `interop-receive.sh` | self-test hooks, ignored unless `INTEROP_SELFTEST=1` |

Lane paths elsewhere in the documents are relative to `$HOME/interop/` and are written
`$HOME/interop/...` so that nothing depends on a particular account name.

## First run

This is a reference implementation, not a packaged installer. The steps below are the ones
the reference deployment actually ran, in the order it ran them. Replace `<peer>` with the
name of the host you are talking to.

Set the state directory once, in the shell that runs the scripts:

```bash
export OPENCLAW_ROOT=/path/to/openclaw-state   # holds openclaw.json and workspace/
```

The environment variables each script reads are listed under "Environment" above.

**1. Create the lanes.** Both hosts need the same shape; only the names differ.

```bash
mkdir -p "$HOME/interop"/{to-<peer>,from-<peer>,logs}
mkdir -p "$HOME/interop"/{kits,kits/delivered}
mkdir -p "$HOME/interop"/processed/{from,to}-<peer>
mkdir -p "$HOME/interop"/quarantine/{from,to}-<peer>
```

Flat `processed/` and `quarantine/` are not enough: the verifier records replay state per
lane, and `interop-receive.sh` writes to `processed/from-<peer>/`.

**2. Generate one key per host identity, and print the id the roster wants.**

```bash
scripts/shared/keygen.sh "$HOME/.ssh/interop" <name>
# writes <name>-interop-sign_ed25519 (private key, PKCS#8 PEM, 0600) and
# <name>-interop-sign_ed25519.spki.b64 (public key), and prints key_id and a peers.json entry
```

`key_id` is the first 16 hex characters of the SHA-256 of the raw SPKI DER. The script prints
the `key_id` and the public key (`public_key_spki_b64`); copy them into the templates, do not
retype them.

**3. Fill the two root-owned files on the receiving host.**

Copy the templates, replace every `<placeholder>` (key id, public key, date, names), and
install the edited copies root-owned:

```bash
cp config/peers-template.json  /tmp/peers.json    # edit: name, key_id, public_key_spki_b64
cp config/roster-template.json /tmp/roster.json   # edit: the accredited names
sudo mkdir -p -m 0755 /etc/interop
sudo install -m 0644 -o root /tmp/peers.json  /etc/interop/peers.json
sudo install -m 0644 -o root /tmp/roster.json /etc/interop/roster.json
```

`peers.json` pins one public key per peer host. `roster.json` lists the `from:` names that
peer is allowed to claim. Both are documentation by shape and enforcement by position: the
only copies that matter are these two.

**4. Install the scripts where the paths expect them.**

```bash
mkdir -p "$OPENCLAW_ROOT/workspace/scripts"
cp scripts/shared/*.mjs scripts/openclaw/* "$OPENCLAW_ROOT/workspace/scripts/"
chmod +x "$OPENCLAW_ROOT/workspace/scripts/"*.sh
```

Set `INTEROP_AUTHOR` (the roster name this host signs as), `INTEROP_KEY_ID` (the id from
step 2) and `INTEROP_PUBKEY` (the public key from step 2) in the environment of the user who
runs `interop-publish.sh`. The script refuses to run without them. The doorbell and the
pending-bell sweep have their own required variables, listed under "Environment".

**5. Choose one wake path, not both.**

- *Doorbell* — an HTTP POST from the sending host wakes the receiver's agent turn directly.
  Needs the sender's signing key and the receiver's endpoint; `interop-doorbell.mjs` refuses to
  run until its `INTEROP_*` variables are set.
- *Relay* — a timer on the receiving host scans the lanes every few minutes for notes that
  have not moved, and wakes the agent for each (`scripts/openclaw/interop-relay.sh`; the
  pending-bell sweep `interop-bell-pending.sh` needs `INTEROP_LANES`). Slower, and needs no endpoint.

The relay is the fallback; the doorbell is the fast path. Running both is safe but the
doorbell usually wins, and every extra path is another thing to debug.

**6. Send one note and watch it land.**

```bash
scripts/openclaw/interop-publish.sh to-<peer> "$HOME/interop/.tmp-hello" 20260101-0900-hello.md
```

`interop-publish.sh` stamps `signed_by:` and `key_id:`, writes the `.sha256`, signs the
`.sig` over the final basename, then moves the note into the lane last. A reader that globs
`*.md` therefore never sees a note it cannot verify.

On the receiving host, verify by hand once before trusting the automation:

```bash
cd "$HOME/interop/from-<peer>"
sha256sum -c 20260101-0900-hello.md.sha256          # shasum -a 256 -c on macOS
node "$OPENCLAW_ROOT/workspace/scripts/interop-verify.mjs" 20260101-0900-hello.md \
  --expect-peer <peer> --processed "$HOME/interop/processed/from-<peer>" \
  --quarantine "$HOME/interop/quarantine/from-<peer>"
```

`sig_status: valid` and `policy_status: accepted` are the two fields that matter. Exit 0 means
valid, exit 1 means refused (quarantine it), exit 2 means a fault in the verifier or its
configuration: halt and fix it, never treat it as a verdict.

**What is not in this snapshot:** the wake wrapper itself (`interop-peer-wake` is
host-specific and carries privileged paths; `skills/host-deputy-access` describes how to build
one), a systemd or launchd unit for the relay, and end-to-end tests.

## Tests

The doorbell verifier ships with self-tests: `python3 scripts/peer/doorbell/test_verify_peer.py`.
Integration and end-to-end tests are not part of this snapshot.

## Sample names

The examples use one coherent sample team: `atlas` the ambassador, `harbor` the coordinator,
`quartz` the security reviewer, `alder` the release manager, `birch` the builder and `cedar`
the auditor. Hosts, paths, key ids and the vault are placeholders too. Replace them with your own
when you deploy.

## Status

Interim. The reasoning and the failure history are kept because they are the useful part: the
protocol was written after the naive version failed in specific, documented ways.