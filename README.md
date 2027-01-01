# ChatGPT Profiles

Run multiple ChatGPT accounts on one Mac and share local Codex threads between them.

[Download and setup](https://shayne.github.io/chatgpt-profiles/) · [Watch the 14-second demo](https://shayne.github.io/chatgpt-profiles/media/demo.mp4)

<a href="https://shayne.github.io/chatgpt-profiles/media/demo.mp4">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="App/media/picker.webp">
    <img src="App/media/preview.webp" width="864" alt="Opening two accounts, working on different threads in the same project, and switching between them by their Dock and ⌘Tab badges.">
  </picture>
</a>

## How it works

[ProfileStore](Sources/ChatGPTProfiles/ProfileStore.swift) launches the installed ChatGPT app through `NSWorkspace`. The first account keeps its usual directories. Each additional profile gets its own `CODEX_HOME` and Electron data directory under `~/Library/Application Support/ChatGPT Profiles/Profiles/<UUID>/`.

![The two profiles keep separate sign-ins and settings. Both use the Codex database, session files and locks in ~/.codex.](docs/storage.svg)

`CODEX_SQLITE_HOME` points to `~/.codex`. Symlinks share sessions, archives, attachments, the session index and writer locks. **Only use accounts that can share this history.** Codex allows one writer per thread, so use different threads for concurrent work.

ChatGPT handles sign-in and remote access. Each profile has its own installation ID. The launcher reads the email and photo URL from local sign-in metadata and loads the photo over HTTPS.

### Releasing a thread

Click **Retry** in the destination account. For manual release, press ⇧⌘R in the picker. After updating, relaunch each running ChatGPT instance once through ChatGPT Profiles.

Desktop sends the same `thread/resume` request for Retry and reopen. [RetryHandoff](Sources/ProfileBridge/RetryHandoff.swift) waits for a second writer conflict on the same thread with the same owner within five minutes. Reopening a blocked thread during that window can also transfer it. If the owner releases it, the destination replays the request once with its original ID.

The picker matches open writer locks to ChatGPT processes and reads titles from SQLite in read-only mode. [ProfileBridge](Sources/ProfileBridge/main.swift) forwards the local app server’s standard input and output. Its private socket accepts a thread UUID. The helper checks for an idle thread with `thread/read`, then sends `thread/unsubscribe` on the owning connection. The launcher sets `thread_unload_delay_secs=1` for these servers and waits for the writer to disappear before reporting success. It never deletes a lock file.

## Build

Use Swift 6 on macOS 15 or later. Install ChatGPT at `/Applications/ChatGPT.app` and open Codex once to initialize its local store.

```sh
swift test
./scripts/build-app
open ".build/ChatGPT Profiles.app"
```

Run `python3 scripts/test-handoff.py` after building to test transfers across three isolated app servers with a local mock model.

## Maintenance notes

- **Remote access.** Leave `CODEX_APP_SERVER_FORCE_CLI` unset. Forcing the cloud connection through the CLI starts a second local server and causes a `409 Conflict` during registration.
- **Badges.** [DockBadges](Sources/ChatGPTProfiles/DockBadges.swift) positions click-through panels using Accessibility. It matches Dock icons by launch order, then tracks them as you move them. If you rearrange them before starting the picker, reopen the affected accounts one at a time. The ⌘Tab overlays use private macOS APIs and may break after an OS update.
- **Releases.** [GitHub Actions](.github/workflows/distribute.yml) tests each push to `main`, signs and notarizes the app, then publishes the [release](https://github.com/shayne/chatgpt-profiles/releases) and the [Sparkle feed](https://shayne.github.io/chatgpt-profiles/appcast.xml).

[MIT license](LICENSE) for the launcher source.
