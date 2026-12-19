# مسار — Masar Browser (iOS)

Safari-style iOS browser (SwiftUI + WKWebView) with a Chrome/Edge extension runtime.

## Features

- Safari-like UI: bottom glass address bar, favorites start page, tabs overview grid, progress bar, error page, RTL Arabic interface.
- Tabs: multiple live tabs with back/forward, reload/stop, new tab, close, close all, share links via long press? (standard link preview / target=_blank opens new tab).
- Search / URL resolution: type a URL or query in the bottom bar (Google search fallback).
- Extension manager: bundled sample extension, import from Files (`.zip` or unpacked folder with `manifest.json`), enable/disable, delete, details screen.

## Extension runtime

Supported subset of the WebExtensions API (MV2 + MV3 manifests):

- `content_scripts`: `matches` / `exclude_matches` (Chrome match patterns including `<all_urls>`), `js`, `css`, `run_at` (`document_start` / `document_end` / `document_idle`), `all_frames`.
- `action.default_popup` / `browser_action.default_popup` / `options_page`: served from `masar-ext://<id>/...` in an isolated popup sheet.
- `chrome.storage.local` / `sync` / `session`: `get` (callbacks + promises, strings/arrays/defaults objects), `set`, `remove`, `clear`, and `onChanged` broadcast across content scripts, popup and background.
- `chrome.tabs`: `query` (active/currentWindow/windowId), `get`, `sendMessage` (callbacks + `chrome.runtime.lastError`), `create`, `update`, `onUpdated/onActivated/onRemoved/onCreated` events.
- `chrome.runtime`: `sendMessage`, `onMessage` (sync + async `return true` / `sendResponse` + Promise), `getURL`, `getManifest`, `id`, `lastError`, `onInstalled`, `onStartup`.
- Background: MV2 `background.scripts` / `background.page`, MV3 `background.service_worker` (run in a hidden WKWebView with `importScripts(...)` inlined).
- `chrome.action` / `browserAction` (`onClicked`, `setTitle`, `setBadgeText`, ...), `scripting.executeScript` / `tabs.executeScript` (basic), `clipboard` bridging, `<a download>` interception in popups, `windows`, `i18n` (from `_locales`), `permissions`, `alarms`, `notifications`, `contextMenus` no-op shims.

Not supported: Chrome `declarativeNetRequest` / webRequest blocking, real Service Worker lifecycle, Chrome sync across devices, `nativeMessaging`, `chrome.debugger`, remote code execution restrictions (unpacked extensions are loaded as-is).

## Tested extensions

- `valeria-card-scraper` (bundled as a sample, auto-installed on first launch): content script scraping + MutationObserver + clipboard + `chrome.storage.local` + popup (`tabs.query`, `tabs.sendMessage`, re-scan, copy, `.txt` export).

## Build

```sh
xcodegen generate
xcodebuild -project Masar.xcodeproj -scheme Masar -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

Output is an unsigned `.app`; sign with Feather / Sideloadly / AltStore after zipping `Payload/`.
