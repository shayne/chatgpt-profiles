# Codex Profiles

A small macOS launcher for opening ChatGPT Desktop under multiple accounts with one local Codex thread history.

Open an account by clicking its email or photo. **Add account** opens a separate ChatGPT window for sign-in. After signing in, return to the launcher to see the account’s email and photo. The account list scrolls and the Add account row stays visible as you add profiles.

## Build

Use macOS 15 or later, Swift 6, and ChatGPT installed at `/Applications/ChatGPT.app`. Open Codex in your main ChatGPT account once before adding accounts.

```sh
./scripts/build-app
open ".build/Codex Profiles.app"
```

You can move the built app to Applications. Run the focused tests with `swift test`.

## Shared history

Each additional account gets its own desktop data directory, sign-in, settings, and logs. The accounts share the local SQLite directory and the rollout files, archives, attachments, and locks under `~/.codex`. Cloud conversations and jobs stay with their account.

Codex allows one writer per thread. To continue a thread in another account, leave the thread in the original window and let Codex unload it. If the other window still reports an active writer, quit the originating desktop instance and retry.

This launcher uses local storage and launch behavior from ChatGPT Desktop 26.1218.102019. A desktop update may change those details. Use it with accounts that are allowed to share the same thread content.

Account labels come from the local sign-in’s email and photo. The launcher hands authentication to ChatGPT Desktop and loads the photo directly from its HTTPS image URL. The app icon is read from your installed copy of ChatGPT Desktop.

Codex Profiles is an independent project. The MIT license covers the launcher source.
