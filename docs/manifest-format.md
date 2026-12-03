# Outbound manifest format

The ambassador appends one JSON object per line (JSON Lines) to `$INTEROP_MANIFEST/outbound.jsonl` (`INTEROP_MANIFEST` is a directory on a machine other than the peer host, readable by the reviewer and not administered by the ambassador) for every message it publishes:

```json
{"id": "20260101-0900-example-topic", "sha256": "<64 hex chars>", "from": "atlas", "sent_at": "2026-01-01T17:00:00Z"}
```

| field | meaning |
|---|---|
| `id` | the message `id` from its front matter (normally the file name without `.md`) |
| `sha256` | sha256 hex of the exact published bytes |
| `from` | the actual author (a roster name) |
| `sent_at` | ISO-8601 time with offset |

The manifest lets the receiving side cross-check what was sent against what arrived. It is append-only.
