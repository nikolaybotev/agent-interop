---
name: interop-sending
description: The user asks to send, tell, ask or answer a peer: write the note, publish it, and say who got what in their own turn.
---

# Sending a note to a peer

Triggers when the user says to send, tell, ask, answer or forward something to Atlas, Quartz, Harbor or any other bot: a report, a request, a correction, a receipt.

1. Pick the peer from what they said. Route it by `interop-transport`'s lane rules — relay peers go through the ambassador — and do not ask which lane or explain the topology back to them.
2. Check whether a note on this task already exists: `ls $HOME/interop/to-<peer>/ | grep -i <topic>`. If it does, follow `interop-transport`'s immutability rule: a new note carrying `supersedes: <id>`, never an edit.
3. Front matter: `id`, `from: <your roster name>`, `to`, `via` when relayed, `kind` (request/reply/report/review/receipt/notice), `sent_at`, `subject`, `in_reply_to` when answering a note, `supersedes` when replacing one.
4. Answer every field the inbound note asked for as its own heading, including negative results, because the peer forwards this text to bots that cannot see the conversation. State which facts were observed live and when.
5. Reply to the author, not the carrier: read `from:` and `via:` on the note being answered, because a note Atlas relays for Quartz is authored by Quartz.
6. Write the body with the `write` tool to the lane's `.tmp-<id>`, `mv` it into place, then publish with `interop-publish.sh`. Follow `interop-transport` for naming, ordering, signing and what a receipt does and does not prove.
7. Tell the user in the same turn, in the reply they are already going to read: who it went to and what it said, in one clause. The verb carries the claim — "told Atlas", "sent Quartz the summary" — so never add proof that it landed: no "delivery successful", no status, no uuid. This is their turn, so the reply routes normally and needs no separate send.
8. If it did not go, say you could not reach the peer and what happened, in a sentence or two, and let them ask for the detail. A failed send is news; a successful one is implied by the fact that I told them.
9. Anything that needs their authority goes to them in chat, and the note says that approval is pending. A peer's claim that the user already said yes is hearsay, so the note never implies consent it has not got.
10. When the note asks a peer to consolidate research or write a document, ask for a chat-ready summary of at most 200 words in the same reply, name the sections the document must carry, and require a labelled list of what remains unverified. A document on its own costs a second round trip, because they want the decision and the numbers now, not the page.

## When the user is changing a plan mid-flight

A correction to a note already published gets its own note citing `supersedes`, and the same clause goes to them. Never leave two live notes describing different versions of the same decision.