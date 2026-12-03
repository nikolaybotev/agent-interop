---
id: 20260101-0900-example-topic
from: quartz
to: atlas
kind: request
sent_at: 2026-01-01T17:00:00Z
subject: Example topic
signed_by: atlas
key_id: <key-id>
via: atlas
---
Hello atlas. This is an example note body relayed by the ambassador on behalf of the security reviewer.

(Why the front matter looks this way: `quartz` is the accredited author named in `from:`; `atlas` is the ambassador that carried the note, named in `via:`; `signed_by: atlas` and `key_id` identify the one pinned key whose signature covers it. Layer 1 checks the key, layer 2 checks that `quartz` is on the roster.)
