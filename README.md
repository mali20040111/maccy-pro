# maccy-pro

English | [简体中文](./README.zh-CN.md)

A high-performance, split-pane macOS clipboard manager evolved from [Maccy](https://github.com/p0deje/Maccy). The installed app name and storage path remain **Maccy**, so your existing clipboard history and macOS Accessibility settings continue working seamlessly.

Requires **macOS Sonoma 14** or later.

## Interface language

Open Maccy and press ⌘, to open **General → Language**. Choose **System Default**, **简体中文**, or **English**. Click **Restart Maccy** to apply your choice. This changes only Maccy and preserves clipboard history.

## What's Improved Over Original Maccy

| Area | Original Maccy | maccy-pro |
| --- | --- | --- |
| **Layout & Preview** | Single-column dropdown with an animated pop-out window (`SlideoutView`) that dynamically resizes height/width | Fixed-height integrated **split-pane** layout with a draggable divider and instant live preview (`⌃Space` toggles preview in place without window jumping) |
| **Type Filtering** | Text search only | Top-right **content-type filter** (`All Types`, `Images`, `Text`, `Links`, `Files`, `Colors`) cyclable via `⌘P` |
| **Copy Order** | Reorders items to top on every paste (`lastCopiedAt`) | **Order-Locked** default (`firstCopiedAt` + `pasteByDefault`) preserving exact cursor position for sequential pastes |
| **Multi-Select** | PasteStack only | **Paste All** sequentially (`↵`), **Paste Queue** (`⌘↵`), and smart **Copy** (`⌘C` merges plain text or queues images/files) with live selection count & keycap footer |
| **Image & Rich Preview** | Basic preview popup | Full preview canvas: double-click/button to open images in macOS Preview (`.png`/`.jpg`/`.heic`/`.tiff`), hex color swatch card, file cards, clickable `Open Link`, and compact 2-line metadata strip |
| **Electron / WeChat Paste** | TIFF-only screenshots often fail to paste in Electron/Chromium apps; focus can fail to return from `nonactivatingPanel` | Auto-generates cached `public.png` via ImageIO, explicitly reactivates previous app, and guards `changeCount` against self-reingestion |
| **Image Performance** | Full-res `NSImage` decoded on `@MainActor` just to check `hasImage`, read dimensions, or build thumbnails | Header-only `CGImageSource` pixel dimensions (~0.02 ms), off-main-thread hardware-accelerated ImageIO downsampling, zero full-res decode on list render |
| **Startup & Scrolling** | Eagerly faults SwiftData `contents` & parses RTF/HTML on launch; recreates `ColorImage` via `lockFocus()` and queries LaunchServices every frame | Lazy `previewText`, zero-decode `hasImage`/`hasPlainText`/`hasRichText`, `NSCache` color swatches with O(1) hex pre-check, cached app names, no full-list SwiftUI diff animation |
| **Search Speed** | `Throttler` sign bug forced a 200 ms stall on every keystroke; single-threaded Fuse search; recompiles regex per item | Fixed `Throttler` (0 ms first-keystroke response, 30 ms debounce, instant clear), pre-compiled regexes, multi-core `DispatchQueue.concurrentPerform` fuzzy search |
| **Stability & Codebase** | IME / `⌘C` broken on `nonactivatingPanel` (`NSApp.keyWindow == nil`); pin keys collided with `⌘C`/`⌘P`; legacy slideout code | Fixed `activeFirstResponder` for CJK IME & search selection, sheet/alert-safe Return handling, reserved `c`/`p` pins, live filter+pin sync, balanced divider cursor, and removed 4 dead legacy views (~470+ lines) |

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘⇧V` | Toggle Maccy popup |
| `↵` | Paste selected item (or Paste All sequentially in multi-select) |
| `⌘↵` | Start Paste Queue for manual `⌘V` one-by-one (in multi-select) |
| `⌘C` | Copy selected item(s) without pasting (respects selected text in search bar) |
| `⌘P` | Cycle content-type filter |
| `⌥P` / `⌘⇧P` | Pin / unpin selected item |
| `⌃X` / `⌥⌫` | Delete selected item(s) |
| `⌃Space` | Toggle right preview pane |
| `⇧↑` / `⇧↓` / `⌘+Click` | Multi-select items |
| `⌘,` | Open Settings |
| `⌘⌥⌫` | Clear unpinned history |
| `⌘⌥⇧⌫` | Clear all history (including pinned) |
| `Esc` | Exit multi-select → clear search → reset filter → close popup |

## Download or Build & Install

### Pre-built Binary (macOS 14+, Apple Silicon)

Download `Maccy.dmg` (or `Maccy.app.zip`) from the [GitHub Releases](https://github.com/mali20040111/maccy-pro/releases/latest) page, open the DMG, and drag `Maccy.app` to `/Applications`.

### Build from Source

```bash
./scripts/build-and-install.sh
```

The script compiles Release, deep-signs it with the local `Maccy Local Dev` certificate when available (otherwise ad hoc), and verifies a staged copy on the installation volume before stopping the installed process. It atomically exchanges the two apps, checks the exact installed process finished launching and stayed alive briefly, then removes only its verified backup/build artifacts. An existing certificate-signed installation must accept the new signature. If the candidate fails to launch, it restores the previous bundle and its prior running state; the built candidate is retained. It does not invoke Maccy’s “clear on quit” command.

Run `./scripts/test-install.sh` for signed temporary-bundle regression checks without installing Maccy. See [installation and recovery](docs/installation-recovery.md) for failure and recovery limits.

### Run Unit Tests

```bash
xcodebuild \
  -project Maccy.xcodeproj \
  -scheme Maccy \
  -derivedDataPath .build/DerivedData \
  -destination 'platform=macOS' \
  -only-testing:MaccyTests \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  DEVELOPMENT_TEAM="" \
  test
```

## Credits & License

Originally forked from [p0deje/Maccy](https://github.com/p0deje/Maccy) by Alexey Rodionov and redesigned as a standalone project. Released under the [MIT License](./LICENSE).
