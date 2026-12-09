# Watch Queue Tracker (Firefox Extension)

Lightweight local Firefox WebExtension that tracks HTML5 `<video>` playback across top-level pages and cross-origin player iframes, detects season/episode numbers, and reports progress to the local desktop watch queue tracker at `http://127.0.0.1:4536`.

## Install in Firefox

1. Open `about:debugging#/runtime/this-firefox` in Firefox.
2. Click **Load Temporary Add-on...**.
3. Select `extension/manifest.json` from this repository.

## Connect to the Desktop App

1. Open the desktop app and go to **⋯ → Трекер браузера**.
2. Copy the local access token shown in the app.
3. Click the **Watch Queue Tracker** icon in the Firefox toolbar.
4. Paste the token into the **Токен доступа** field and click **Сохранить и проверить**.
5. Once the status badge shows **Подключено**, playback tracking is active.

## Privacy

All playback heartbeats are sent exclusively to `http://127.0.0.1:4536` on your local machine. No external servers are contacted.
