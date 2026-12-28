# Cue

Run: `make test` (needs OCaml 4.14 or later, no extra packages)

## Rules
- A connection is either Work or Personal. Request text cannot change this.
- Work sees Work + Shared. Personal sees Personal + Shared.
- Nothing becomes Shared without an explicit Share (the UI must require a click).
- A retried request returns the first answer and adds nothing.
- Recall filters by lens before ranking, then applies a token budget.

## Tested
Across 5,000 random runs, unshared Personal activity changed nothing
that Work's requests returned. This is testing, not a proof, and it does
not cover timing or anything outside this module.

## Storage
- Entries are flushed to disk before a request is reported as done.
- Replace and Forget rewrite the log without the old text. This removes it
  from the file, not necessarily from disk blocks or backups.
- A line cut off by a crash is dropped on the next start.
- One process at a time. The file is not encrypted.

## Server
    make server
    ./server.exe add-token alice work       # prints a token once
    ./server.exe serve                      # 127.0.0.1:8080
    make e2e                                # needs curl

POST /save, /replace/ID, /forget/ID, /share/ID (with Idempotency-Key)
and /recall (query in the body), all with "Authorization: Bearer TOKEN".

Local use only. Before putting it online: HTTPS through a reverse proxy,
rate limits, real sign-in, token removal, SHA-256 for token digests and
encryption at rest. It handles one request at a time.

## Extension (development build)
1. `make server`, create tokens, then `./server.exe serve`.
2. Chrome: chrome://extensions, turn on Developer mode, "Load unpacked",
   choose the `extension` folder.
3. Extension Details > Extension options, paste the token.
4. Open claude.ai, chatgpt.com or gemini.google.com. In a second Chrome profile, repeat with the other token.

Automated tests use stand-in pages, not the real sites. Check claude.ai's
terms before publishing it.

## Not done yet
- No sign-in, and the extension only talks to a local server.
- Secret blocking only knows a few key formats and password labels.
- Token counts are estimates. Search is plain word matching.
