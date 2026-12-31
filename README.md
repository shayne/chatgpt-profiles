# ChatGPT Profiles

A small macOS launcher for opening ChatGPT Desktop under multiple accounts with one local Codex thread history.

[Download ChatGPT Profiles for Apple silicon](https://github.com/shayne/chatgpt-profiles/releases/latest/download/ChatGPTProfiles.zip) and drag the extracted app to Applications. Requires macOS 15 or later and ChatGPT Desktop in Applications.

Open an account by clicking its email or photo. **Add account** opens a separate ChatGPT window for sign-in. After signing in, return to the launcher to see the account’s email and photo. The account list scrolls and the Add account row stays visible as you add profiles.

Right-click the ChatGPT Profiles Dock icon to switch accounts by email. The optional first-run guide helps you allow access to the Dock for profile photos or initials in the Dock and ⌘Tab. Choose **Not Now** to use the launcher without badges. Revisit setup from **ChatGPT Profiles → Profile Badges…**. On hover, the launcher covers the native ChatGPT caption with a click-through email bubble. The app name stays unchanged elsewhere in macOS.

Close the picker with the red button or **⌘W** to keep badges running without a Dock or menu bar icon. Open ChatGPT Profiles again from Spotlight to bring back the picker. **⌘Q** quits the launcher and removes the badges.

macOS reports the same app URL for each ChatGPT tile. The launcher initially matches tiles in launch order and tracks them as you rearrange them. If you already rearranged the tiles before starting the launcher, check the account email in ChatGPT. Quit and reopen the affected profiles one at a time to restore the mapping.

During motion, the launcher uses the Dock’s Accessibility frames to estimate where each badge should appear at the next display refresh. The app switcher exposes a separate list without process IDs. ChatGPT Profiles matches it to the front-to-back application order using private Launch Services functions. It skips ambiguous matches. While the switcher is visible, the launcher uses private window server functions to place its badges in a temporary layer above it. A macOS update can change these interfaces.

## Remote connections

Open each account you want to reach and enable **Settings → Connections → Control this Mac → Allow connections** in its ChatGPT window. Keep those desktop instances running. On the remote device, use the matching account and select this Mac. You can close the profile picker.

Each profile keeps its own sign-in and installation identity. ChatGPT manages remote registration per account. Sharing local threads also makes that history available to the accounts you allow to connect. Use separate threads for simultaneous work.

## Updates

Each push to `main` runs tests, signs and notarizes the app, publishes a versioned [GitHub release](https://github.com/shayne/chatgpt-profiles/releases), and deploys the [Sparkle feed](https://shayne.github.io/chatgpt-profiles/appcast.xml) to GitHub Pages. Published builds check hourly while running. Choose **ChatGPT Profiles → Check for Updates…** for an immediate check.

## Build

Use macOS 15 or later, Swift 6, and ChatGPT installed at `/Applications/ChatGPT.app`. Open Codex in your main ChatGPT account once before adding accounts.

```sh
./scripts/build-app
open ".build/ChatGPT Profiles.app"
```

You can move the built app to Applications. Run the focused tests with `swift test`.

## Shared history

Each additional account gets its own desktop data directory, sign-in, settings, and logs. The accounts share the local SQLite directory and the rollout files, archives, attachments, and locks under `~/.codex`. Cloud conversations and jobs stay with their account.

Codex allows one writer per thread. To continue a thread in another account, leave the thread in the original window and let Codex unload it. If the other window still reports an active writer, quit the originating desktop instance and retry.

This launcher uses local storage and launch behavior from ChatGPT Desktop 26.1218.102019. A desktop update may change those details. Use it with accounts that are allowed to share the same thread content.

Account labels come from the local sign-in’s email and photo. The launcher hands authentication to ChatGPT Desktop and loads the photo directly from its HTTPS image URL.

ChatGPT Profiles is an independent project. The MIT license covers the launcher source.
