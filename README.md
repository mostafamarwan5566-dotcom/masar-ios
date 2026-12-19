# مسار — Masar Browser (iOS)

Safari-style iOS browser (SwiftUI + WKWebView) with real WebExtension support powered by **Apple's official `WKWebExtension` framework** (iOS 18.4+ / WebKit).

## Features

- Safari-like UI: bottom glass address bar, favorites start page, tabs overview grid, progress bar, error page, RTL Arabic interface.
- Multiple live tabs, back/forward, reload/stop, new tab, close, close all, popups open in new tabs.
- Search / URL resolution in the bottom bar (Google search fallback).
- Extension manager: bundled Valeria sample extension, import from Files (`.zip` or unpacked folder with `manifest.json`), enable/disable, delete, details screen.

## Extension engine (WKWebExtension)

Masar hosts Apple's real WebKit WebExtension runtime — the same extension engine family as Safari on iOS — via `WKWebExtensionController`, `WKWebExtensionContext`, `WKWebExtension`, `WKWebExtensionAction` and the `WKWebExtensionControllerDelegate` / `WKWebExtensionTab` / `WKWebExtensionWindow` protocols.

Because WebKit implements the WebExtensions APIs itself, extensions run with genuine browser APIs:

- `content_scripts` (match patterns, CSS/JS, run_at, all_frames)
- `action` / `browser_action` popups (presented using `WKWebExtensionAction.popupViewController`)
- background pages, MV3 service workers, `importScripts`
- `browser.*` / `chrome.*` APIs supported by WebKit: `storage`, `tabs`, `windows`, `scripting`, `declarativeNetRequest`, `cookies`, `alarms`, `notifications`, `contextMenus`, `permissions`, `i18n`, `runtime` messaging, `webNavigation`, etc.
- options pages (presented in a modal navigation controller using `WKWebExtensionContext.webViewConfiguration`)

### Supported manifests

- MV2 and MV3 unpacked extensions (Chrome / Edge / Safari WebExtensions).
- Minimum iOS: **18.4** (required for `WKWebExtension`).

### Adding extensions

1. Zip the unpacked extension folder (with `manifest.json` at the zip root or inside a single top-level folder) and transfer it to the iPhone (AirDrop / Files / Tayyer).
2. Open Masar → الإضافات (puzzle button or start page) → **+** → choose the `.zip` or the folder.
3. Enable it, open the target website, and tap the extension from the puzzle button menu to open its popup.

### Bundled sample

`Resources/BundledExtensions/valeria-card-scraper` is installed automatically on first launch as a test extension.

## Build

```sh
xcodegen generate
xcodebuild -project Masar.xcodeproj -scheme Masar -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

Output is an unsigned `.app`; sign with Feather / Sideloadly / AltStore after zipping `Payload/`.
