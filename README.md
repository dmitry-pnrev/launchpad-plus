![Launchpad Plus — tabs, folders and fast bilingual search](docs/banner.png)

[Русская версия](README.ru.md) · [Build for macOS](#build-for-macos) · [Screenshots](#screenshots) · [Changelog](CHANGELOG.md) · [MIT](LICENSE)

# Launchpad Plus

An independent fork of [MacBook Launchpad](https://github.com/shivvyas2/macbook-launchpad) by Shiv Vyas, maintained by [dmitry-pnrev](https://github.com/dmitry-pnrev). Open your apps with **Option + Space**, switch between workspaces and launch the apps for a task together.

**macOS 26 or later · Apple Silicon and Intel · English and Russian interface**

[![Download for macOS (DMG)](docs/download.svg)](https://github.com/dmitry-pnrev/launchpad-plus/releases/download/v1.18.1/Launchpad-Plus-1.18.1.dmg)

[Version 1.18.1 · DMG · 3.8 MB](https://github.com/dmitry-pnrev/launchpad-plus/releases/tag/v1.18.1) · [Build from source](#build-for-macos)

Open the DMG and drag Launchpad Plus into Applications. The universal build is ad hoc signed and has not been notarized by Apple, so macOS may block the first launch.

English is the default on first launch. Choose **Settings → Language → Русский** to switch to Russian. Your choice is saved automatically.

![Demo of the grid, folders, tabs and search with macOS apps](docs/demo.gif)

## What changed from upstream?

| Area | MacBook Launchpad 1.0.8 | Launchpad Plus |
|---|---|---|
| Layout | Paged grid and folders | Vertical tabs, multi-select, merge folders and layout lock |
| Organization | Folder suggestions | Editable rules, remembered choices and optional sorting for new apps |
| Search | App names | Russian pronunciation, keyboard layout correction, aliases and typo matching |
| Launching | Open an app | Running indicators, usage views and group actions per tab |
| Recovery | Saved layout | Automatic local snapshots, verification and restore |
| Rendering | Full grid | Lossless icon cache, bounded page views and display-paced scrolling |

## Try it

- **Search.** Type `еу` with the Russian keyboard layout, `телеграм` or `телегарм` to find Telegram if installed. Use arrows and Return to launch the selected result.
- **Organize.** Command-click apps to group them, or select folders to merge. Drag to move an icon. Hold it over another app to make a folder.
- **Workspaces.** Create a tab with **+**. An app can belong to one custom tab and still appear in All. Right-click a tab to open its apps together or request that they quit.
- **Visibility.** Hover and use the small × to hide an app. The eye button shows hidden apps for recovery. Settings include Apple badges, built-in app filtering, new-app markers and layout locking.
- **Controls.** Configure the shortcut, trackpad pinch, hot corner, grid and icon size in Settings. The pinch feature uses a private macOS multitouch interface and may vary by OS release.

## Build for macOS

Use Xcode with the macOS 26 SDK or later and Swift 6.2 or later. From the repository root run

```sh
./build.sh
./scripts/check.sh
open "build/Launchpad Plus.app"
```

The default build signs locally and contains both arm64 and x86_64. It does not create a DMG, upload files or notarize the app. Move the app to Applications in Finder if desired. Quit the original launcher before using the same shortcut or gesture. On the first launch you can copy existing Launchpad data or start fresh. The original remains unchanged.

## Privacy and recovery

Layouts, tabs and backups live under `~/Library/Application Support/Launchpad Plus/`. Preferences and usage statistics stay on your Mac. The icon cache lives under `~/Library/Caches/io.github.dmitry-pnrev.LaunchpadPlus/`. Local backups contain app paths and usage history. Keep them private.

**Security note.** The optional Terminal action to remove a download quarantine attribute weakens macOS protection for the selected app. It requires confirmation and may prompt for an administrator password. It is not required to build or run Launchpad Plus. Only open software you have independently verified.

## Screenshots

| Grid | Folder |
|---|---|
| ![Grid](docs/grid.jpg) | ![Folder](docs/folder.jpg) |
| **Work tab** | **Search** |
| ![Work tab](docs/tab.jpg) | ![Search](docs/search.jpg) |

[Folder sorting preview](docs/organize.jpg)

These images use an example layout with system apps and a generated background. The live background depends on your desktop.

## Credits and contributions

Based on [Shiv Vyas’s original release 1.0.8](https://github.com/shivvyas2/macbook-launchpad/commit/577fc3d16dce33da1c5025d78012b31674bb4aff). The upstream project and the changes by dmitry-pnrev are distributed under the [MIT license](LICENSE). This fork is maintained independently of the original project and Apple.

Use the Issues tab of **dmitry-pnrev/launchpad-plus** for bugs and ideas in English or Russian. See [Contributing](CONTRIBUTING.md) for the test checklist.
