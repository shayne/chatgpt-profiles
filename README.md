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

### Local plugins

When creating a profile, [LocalPlugins](Sources/ChatGPTProfiles/LocalPlugins.swift) asks ChatGPT’s bundled Codex CLI which local plugins are enabled in the default profile (`~/.codex`). It installs those plugins from the marketplaces on disk, including the document tools and any private marketplace checkouts. Git marketplaces use their local checkout as the source. ChatGPT sets up its own built-in tools.

This runs once. You can change or remove plugins independently afterward. Each account needs its own app connections and hook approvals.

### Switching accounts

ChatGPT checks the identity of the processes that start its native app tools. The launcher uses a shell script that replaces itself with ChatGPT’s own Codex executable. This keeps the original parent process intact.

Versions 0.14–0.16 used ProfileBridge for thread handoff. It interfered with native tools such as `fork_thread` and `send_message_to_thread`. After updating, let work finish, then quit and reopen each affected ChatGPT instance through Profiles. Updating the picker alone leaves existing processes running.

To switch accounts on a thread, close the thread in the original account and on any connected devices. If the lock persists, quit the original instance after its work finishes, then click **Retry** in the other account. Automatic handoff and manual release are unavailable.

## Build

Use Swift 6 on macOS 15 or later. Install ChatGPT at `/Applications/ChatGPT.app` and open Codex once to initialize its local store.

```sh
swift test
./scripts/build-app
open ".build/ChatGPT Profiles.app"
```

The launch tests use an isolated fixture to verify the parent process, arguments, credential handling and shared storage without signing in.

## Maintenance notes

- **Remote access.** Leave `CODEX_APP_SERVER_FORCE_CLI` unset. Forcing the cloud connection through the CLI starts a second local server and causes a `409 Conflict` during registration.
- **Badges.** [DockBadges](Sources/ChatGPTProfiles/DockBadges.swift) positions click-through panels using Accessibility. It matches Dock icons by launch order, then tracks them as you move them. If you rearrange them before starting the picker, reopen the affected accounts one at a time. The ⌘Tab overlays use private macOS APIs and may break after an OS update.
- **Releases.** [GitHub Actions](.github/workflows/distribute.yml) tests each push to `main`, signs and notarizes the app, then publishes the [release](https://github.com/shayne/chatgpt-profiles/releases) and the [Sparkle feed](https://shayne.github.io/chatgpt-profiles/appcast.xml).

[MIT license](LICENSE) for the launcher source.
