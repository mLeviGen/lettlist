# Watch Queue & Tasks

A lightweight local desktop app for tracking watch queues, reading lists, bookmarks, statistics, and tasks with reminders, paired with an optional LAN sync bridge and Android client.

## Features

- **Watch queue & collections**: organize shows, anime, movies, reading items, and bookmarks into collections, track episode progress, and jump back in from the floating Continue bar.
- **Catalog & covers**: search TVmaze for episode lists and fetch posters automatically or set custom cover images.
- **Notes & continuation reminders**: attach notes to titles and schedule a date reminder ahead of upcoming seasons/releases.
- **Bookmark import**: import browser HTML exports or plain text link lists.
- **Tasks & reminders**: local to-do list with scheduled Windows notifications and system tray support.
- **Themes & layout**: 20 built-in dark and light themes, customizable sidebar position, and remembered window size/position.
- **Local sync bridge & Android**: optional self-hosted HTTP bridge (port `4535`) for syncing data across devices.

## Running on Windows

Download the latest release binary from the **Releases** page and run it on Windows 10/11 (.NET Framework 4.8+). No installer or account is required.

Data is stored locally in `%LOCALAPPDATA%\LettList\library.json`. Use `--data <path>` to launch with a separate data folder.

## Connect Android by QR

After connecting Windows to the bridge, open the watch queue menu and select **Подключить телефон по QR**. On Android, open **Мост LettList → Сканировать QR-код**, scan the code, and confirm the server address.

QR pairing requires the Python bridge from this release (`python bridge/bridge.py`). The phone connects to the address shown under the code. Use HTTPS for access outside your local network.

## Building from Source

### Windows Desktop

Requires .NET SDK, Windows Desktop build tools, and .NET Framework 4.8 Developer Pack:

```powershell
dotnet build -c Release
```

Output binary: `bin/Release/net48/`.

### Sync Bridge (optional)

Requires Dart SDK:

```powershell
dart compile exe bridge/bin/bridge.dart -o bridge
```

Or build the container image from `bridge/Dockerfile`. Supported flags: `--host`, `--port`, `--data-dir`, and environment variable `LETTLIST_BRIDGE_KEY`.

### Android Client (optional)

Requires Flutter SDK:

```powershell
cd mobile
flutter pub get
flutter build apk --release --split-per-abi
```

## Attribution

Show metadata and sample data are sourced from [TVmaze](https://www.tvmaze.com/api) under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).
