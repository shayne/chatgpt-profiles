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

On the same Mac, open the thread in the other profile. Idle threads move on the first open. If a turn is running, let it finish and click **Retry**.

After updating Profiles, let active work finish and reopen each running ChatGPT instance once through the picker to load the new helper.

Remote opens go directly to ChatGPT on the host Mac. To switch accounts remotely, close the original remote view, then choose **Release thread…** (⇧⌘R) on the host if the thread is still held. Search by title, project or account and click **Release**. Open the thread from the other account on your remote device. A remote view that stays subscribed can keep the lock.

[FirstOpenHandoff](Sources/ProfileBridge/FirstOpenHandoff.swift) tracks desktop `thread/resume` requests with the `thread/resume:` ID prefix. It ignores background notification IDs. On a writer conflict, it checks that the same profile still owns the thread, requests a release and replays the original request once after the lock clears.

The picker matches open writer locks to ChatGPT processes and reads titles from SQLite in read-only mode. [ProfileBridge](Sources/ProfileBridge/main.swift) forwards the local app server’s standard input and output. Its private socket accepts a thread UUID. The helper checks for an idle thread with `thread/read`, then sends `thread/unsubscribe` on the owning connection. The launcher sets `thread_unload_delay_secs=1` for these servers and waits for the writer to disappear before reporting success. It never deletes a lock file.

## Build

Use Swift 6 on macOS 15 or later. Install ChatGPT at `/Applications/ChatGPT.app` and open Codex once to initialize its local store.

```sh
swift test
./scripts/build-app
open ".build/ChatGPT Profiles.app"
```

Run `python3 scripts/test-handoff.py` after building to test transfers across three isolated app servers with a local mock model. The optional developer test `uv run scripts/test-remote-handoff.py` exercises ChatGPT’s remote transport against a loopback fixture.

## Maintenance notes

- **Remote access.** Leave `CODEX_APP_SERVER_FORCE_CLI` unset. Forcing the cloud connection through the CLI starts a second local server and causes a `409 Conflict` during registration.
- **Badges.** [DockBadges](Sources/ChatGPTProfiles/DockBadges.swift) positions click-through panels using Accessibility. It matches Dock icons by launch order, then tracks them as you move them. If you rearrange them before starting the picker, reopen the affected accounts one at a time. The ⌘Tab overlays use private macOS APIs and may break after an OS update.
- **Releases.** [GitHub Actions](.github/workflows/distribute.yml) tests each push to `main`, signs and notarizes the app, then publishes the [release](https://github.com/shayne/chatgpt-profiles/releases) and the [Sparkle feed](https://shayne.github.io/chatgpt-profiles/appcast.xml).

[MIT license](LICENSE) for the launcher source.
