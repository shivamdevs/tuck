<p align="center"><img src="docs/icon.png" width="128" alt="Tuck icon"></p>

<h1 align="center">Tuck</h1>

<p align="center">Everything you copy, one keystroke away. A keyboard-first clipboard history for macOS.</p>

Press **⇧⌘V** in any app, type a few letters, press **return**: the clip is pasted where you were typing.

- **Fast search.** Results on every keystroke, under 10 ms across 10,000 clips (a CI benchmark checks this). Matches are highlighted. Narrow results with `app:safari`, `kind:code`, `is:pinned` or `is:secret`; type `app:` and Tuck suggests the apps in your history.
- **Secrets locked behind Touch ID.** Passwords from password managers, API keys, tokens, private keys and card numbers are detected on your Mac, encrypted with a key kept in your Keychain, and only shown or pasted after Touch ID (or your Mac password). One-time codes are never kept. Or choose not to save secrets at all.
- **Storage you control.** An overall limit, a limit per category (text and code, links, images, files, secure clips), a largest image size (bigger ones are saved smaller or skipped) and a largest text size. The oldest clips go first; pinned clips are never removed.
- **Light, dark or system** appearance.
- Text, rich text, links, colours, images and files, each previewed properly. Pin favourites; paste any of the first nine with ⌘1–9.
- A `tuck` command-line tool over the same history.
- Nothing leaves your Mac. Tuck makes no network requests.

## Install

```sh
brew install --cask shivamdevs/tap/tuck
```

Use the full name: Homebrew's own catalogue has an unrelated, disabled cask called `tuck`, and a plain `brew install --cask tuck` picks that one. Once installed, `brew upgrade` keeps it current. (Installs from the older `shivamdevs/tuck` tap keep working.)

This installs `Tuck.app`, the `tuck` command and its zsh, bash and fish completions.

Releases are signed ad hoc until there is a Developer ID, so the cask removes the download quarantine flag after installing. If you install from the zip on the Releases page instead, right-click Tuck.app and choose **Open** the first time.

## First run

Tuck walks you through three things:

1. **Clipboard access.** If macOS asks whether Tuck may read the clipboard, choose **Allow**.
2. **Paste for me.** To paste straight into the front app, Tuck needs **Accessibility** permission (System Settings → Privacy & Security → Accessibility). Without it, Tuck copies the clip and you press ⌘V.
3. **Secrets.** Lock them with Touch ID (the default) or don't save them.

## Keys

| Where | Key | Does |
|---|---|---|
| Anywhere | ⇧⌘V | Open the quick panel |
| Anywhere | ⌃⌥⌘P | Pause or resume capture |
| Anywhere | ⌃⌥⌘I | Don't save the next copy |
| Panel | ↩ / ⌥↩ | Paste / paste as plain text |
| Panel | ⌘1–9 | Paste that clip |
| Panel | ↑ ↓ | Move |
| Panel | ⇥ | Complete `app:`, `kind:` or `is:` while typing one; otherwise next kind filter |
| Panel | ⇧⇥ | Previous kind filter |
| Panel | ⌃← ⌃→ | Choose another suggestion |
| Panel | ⌘P | Pin or unpin |
| Panel | ⌘D | Delete the selected clip |
| Panel | esc | Clear the search, then close |

## Command line

```sh
tuck ls                      # recent clips
tuck search rebase           # search; app:, kind:, is:pinned, is:secret work here too
tuck get 42                  # print a clip (images print their file path)
tuck get 7 --reveal          # print a secret, after Touch ID
tuck copy 42                 # put a clip back on the clipboard
echo hello | tuck add        # save text
tuck pin 42 · tuck del 42 · tuck clear
tuck pause 10 · tuck resume  # pause capture in the app for 10 minutes
tuck open "kind:code"        # open the quick panel with a search
tuck stats                   # storage per category
tuck ls --json | jq '.[0]'
```

## How it works

- **Capture:** the app checks the pasteboard's change count four times a second, so nothing runs when nothing changes. It honours the [nspasteboard.org](http://nspasteboard.org) concealed and transient markers and skips apps you exclude (1Password, Bitwarden, Keychain Access and Passwords by default).
- **Storage:** SQLite in `~/Library/Application Support/Tuck` (WAL mode, folder readable only by you), images as files next to it. Secrets are sealed with AES-GCM; their duplicate check uses a keyed hash, so the database holds nothing that could be brute-forced offline.
- **Search:** each clip keeps a folded (case- and accent-insensitive) copy of its first 4 KB in memory and every search is a `memmem` scan; longer clips are matched through an SQLite FTS5 trigram index.
- **Paste:** Tuck writes the clip to the pasteboard and posts ⌘V to the front app. The quick panel is a non-activating panel, so the app you were in never loses focus. A pasted secret is cleared from the pasteboard after 30 seconds unless you copied something else.

## Build from source

Needs Xcode 16 or later (Swift 6).

```sh
swift test                         # unit tests and the search benchmark
ARCHS=arm64 scripts/build-app.sh   # dist/Tuck.app, signed ad hoc
open dist/Tuck.app
```

`TUCK_HOME=/some/dir` points the app (when started from a shell) and the CLI at another history folder.

Each ad hoc build has a new signature, so macOS asks for Accessibility again after you rebuild. Remove the old Tuck entry in System Settings and add the new one.

## Releasing

Actions → **Release** → Run workflow (patch, minor or major), or push a `v*` tag. The workflow tests, builds a universal app, signs and notarizes it if the Apple secrets are set (see the comments in `.github/workflows/release.yml`), publishes a GitHub release, updates `Casks/tuck.rb`, and publishes the cask to [shivamdevs/homebrew-tap](https://github.com/shivamdevs/homebrew-tap) (needs the `TAP_DEPLOY_KEY` secret).

To build on your own Mac instead of GitHub's runners, register it as a self-hosted runner and set the repository variable `MAC_RUNNER` to `self-hosted`.

## Licence

MIT
