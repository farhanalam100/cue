# Cue

A Chrome extension that saves your AI chats and files, keeps work, personal and
your own spaces apart, and brings saved context into a new chat. Works on Claude, ChatGPT and
Gemini. Nothing else to install: the OCaml core is compiled to JavaScript and
runs inside the extension.

**Status: development build.** Version 1.2.1. The core and server have automated tests. The extension has been
tested against stand-in pages, and only partly on the real sites, which can
change at any time.

## Features
- **Save** your last prompt and reply, or the entire chat. Saving the same chat
  again updates its entry.
- **Files:** images and files you attach or paste while Cue is running, many
  files you download from a chat, and any file you add yourself.
- **Grab words on screen** (Option/Alt + Shift + S): drag over text, then
  confirm before it is saved.
- **Autosave new chats:** saves each prompt and reply, only in chats started
  while it is on. Older chats are left alone.
- **Save files automatically:** saves attached and downloaded files, and new
  pictures in new chats.
- **Spaces:** Work and Personal are built in. Add your own (up to 10) with a
  name and colour. A save stays in its space unless you pick **All spaces**.
  Deleting a space erases what it saved, including what it shared.
- **Backup and restore** from the extension's options page.
- **Add my context:** type a question, review the matches and their files, add.
- **Use in chat:** put a whole saved entry into another chat.
- **Saved tab:** Chats, Files and Links.
- **Use short:** inserts a smaller version of a long chat. It keeps the last
  exchange and the newest code, and cuts earlier messages down. No AI is called.
  It can drop details, so **Full** is always there. Token counts are estimates
  of the text only, not of attached files.

### What it cannot do yet
- Copy Word or PDF files that were attached before Cue was running.
- Read content inside embedded windows (for example a Canva preview), or some
  AI-made files until you download them.
- Search inside files, or match by meaning. Matching is by shared words.

Use "Add files to this save" for anything it misses.

## Planned, not built yet
- Continue a half-finished task in another AI, with your uploaded images.
- Remember facts about you on your device and add the relevant ones to new
  chats.

## Other AI sites
Claude, ChatGPT and Gemini work out of the box. For any other AI chat
(Perplexity, DeepSeek, Grok, Copilot and so on), open it, click Cue in Chrome's
toolbar and allow it. There Cue does not know which text is yours and which is
the reply, so:
- **Save entire chat** keeps the chat text on the page, without You/AI labels.
- **Save last messages** and **Autosave new chats** work for messages sent while
  Cue is open.
- Attaching files back depends on the site. A few sites may not work at all.

## Install
In Chrome open `chrome://extensions`, turn on Developer mode, press
**Load unpacked** and choose the `extension` folder. That is all.
(From the Chrome Web Store it would be one click. It is not listed yet.)

Saves live in that Chrome profile. Other Chrome profiles and computers do not
see them, and **removing the extension erases them**, so keep a backup.

## For developers
Rebuild `extension/core.js` after editing the OCaml (needs `js_of_ocaml`):

    make core

`server.ml` is a separate local HTTP server over the same core (`make server`).
The extension does not use it.

Web Store files are in `store/`.

## How it is built
| File | Job |
|---|---|
| `memory.ml` | Pure core: who sees what, retries, recall |
| `store.ml` | Append-only log on disk |
| `codec.ml`, `wire.ml` | Log format and replies, shared by both builds |
| `web.ml` | The core inside the browser |
| `server.ml` | Separate local server, not used by the extension |
| `extension/` | Buttons, capture and panel |

Rules:
- The space is set by what you pick, never by saved or typed text.
- A space sees its own saves plus the shared ones, and nothing else.
- Nothing becomes Shared without an explicit choice. Autosave never shares.
- Recall filters by space before ranking.
- A retried request returns the first answer.

## Tests
    make test    # core and storage, including randomized leak and deletion tests
    make e2e     # real server on localhost, needs curl

The leak test runs 5,000 random sequences and checks that unshared Personal
activity never changes what Work gets back. This is testing, not proof, and it
does not cover the extension or timing.

## Privacy and security
- Data stays in the extension's storage in your browser. A backup file holds
  every space together. The developer server keeps data in `data/`; never commit it.
- Spaces in one browser profile are separation, not a security lock:
  whoever uses that profile can switch between them.
- Text and files are **not encrypted**.
- Some passwords and keys in text are blocked or warned about. Files are not
  checked.
- Forget removes text and files from Cue's storage, not necessarily from disk
  blocks or backups.
- The extension asks for the `downloads` permission to copy files you download
  from chat sites, and `identity.email` to show the profile's Google address in
  the panel.

## Before anyone else uses it
Testing on the real sites, encryption, a privacy policy, a Chrome Web Store
listing, and a check of each site's terms.
