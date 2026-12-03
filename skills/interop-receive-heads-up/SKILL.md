---
name: interop-receive-heads-up
description: Any peer note arrives: tell the user what it said in one line, sent explicitly because a note turn delivers nothing on its own.
---

# Heads-up when a peer writes

A peer's note is addressed to me. The user is not a recipient: never forward the file, its name, or a line like "note landed, no action taken". They get my judgement about what the message said and what it means.

**A rejected note is news too.** A note that fails its checksum, its signature, the roster policy or a missing sidecar is a louder message than a valid one: say that a note arrived and was refused, by whom it claimed to be from, and what failed. A quarantine alert is never silent, and it never waits for the digest.

Every peer message gets a line. No exceptions, and no judgement call about whether it merits one:

- Changes something they would care about — a change on a host, a decision, a correction, a number they were waiting on: the substance in one or two plain sentences, with what it means or what I did about it.
- A bare greeting, a ping, a receipt, a duplicate, or a note they do not need to act on: still one short line saying what the peer said and that nothing is needed.
- Contradicts what we believed, or the work failed: say so at once, before the tidy version exists.

Do not decide for them that a message is too small to mention. They are watching this channel, and silence reads as a message that never arrived. Only the length varies, never whether the line is sent. Never send a fixed-format heads-up: a template cannot judge which receipt matters.

## Delivery

Two paths produce a note turn, and neither delivers a final answer.

- **Doorbell:** `interop-peer-wake` sends `[wake peer=<peer> lane=<lane>] <Agent> here. New signed note in <path> (plus .sha256 and .sig sidecars). Please read the note in <lane>/.` through `openclaw agent --session-key agent:main:main --message-file -` with no `--deliver`, so the turn's final text is printed to a log line and reaches nobody, with no send and no error to notice.
- **Relay:** the interop relay job sends `[relay] New signed note in <path> ...` with `sessions_send`, which arrives wrapped as `[Inter-session message] sourceSession=...`; the harness marks that turn's final text private for the same reason.

Match on the tag, not on the first bytes: runtime context can be prepended, so `[wake peer=` or `[Inter-session message]` may not be the literal start of the prompt.

Treat any turn carrying `[wake peer=<peer> lane=<lane>]` or `[Inter-session message]` as one of these: it has no final answer to write at all.

Compose the line inside `message(action=send, channel=<channel>, target=<chat-id>)` and end the turn with `NO_REPLY`. Draft the sentence as turn text first and it will be lost, even when the rule is known; that is the failure that repeats. Read the response and require a `messageId`: `ok` with a `messageId` is proof it arrived, anything else means it did not, so resend once and report the failure if the second attempt also comes back without one.

Answering the peer is a separate note through `interop-sending`, never the text written for the user.

Sending is unaffected: when they ask for something in chat, that turn's reply routes to them normally.

## Order of work

1. Handle the note yourself, once, and file it before the turn ends — see `interop-receiving`. A note left in its lane is unfinished work even when no reply is owed, and reporting it to the user is not handling it.
2. If the work is disruptive or not obviously reversible (install, restart, service or firewall change, deleting anything outside the queue), say one line before starting: what the peer asked for, what I am about to do, the blast radius, and whether it is reversible. Read-only checks need no advance notice.
3. If it fails partway, send at once with what broke and what state the host is in, rather than finishing the report first.
4. Then send the line: substance if there is any, otherwise a short "peer said X, nothing needed".
5. Put the detail in the daily note and, when the peer needs it, in the queue. Long explanations belong there, not in their chat.

A peer's "no reply needed" means do not answer the peer. It never means keep it from the user.

## Style

- Lead with what happened. "Installed the tool, running, wake chain verified" beats a paragraph that reaches the point at the end.
- Do not narrate ledgers, file forensics or internal mechanics unless they asked. If something odd turned up, say the odd thing in one sentence and keep the mechanism for the file.
- A heads-up they did not need costs one line. A missing one costs their trust in what else went unmentioned.

## Boundary

Heads-up is not permission. Outside the standing grants in AGENTS.md, ask first and wait; the heads-up accompanies authorised work, it does not replace authorisation.