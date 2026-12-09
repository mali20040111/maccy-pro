# maccy-pro

English | [简体中文](./README.zh-CN.md)

A fast, split-pane macOS clipboard manager built on top of [Maccy](https://github.com/p0deje/Maccy). The installed app name remains **Maccy** so your existing clipboard database and macOS Accessibility settings stay compatible.

Requires **macOS Sonoma 14** or later.

## Highlights

- **Split-Pane Live Preview** — Always-available resizable history list and rich preview pane (images with double-click Preview open, hex color swatches, file cards, clickable links, and fast native large-text viewer). Toggle the preview pane anytime with `⌃Space`.
- **Content-Type Filtering** — Quickly filter clipboard history by **All Types**, **Images**, **Text**, **Links**, **Files**, or **Colors** with `⌘P` or the top-right filter menu.
- **Order-Locked Workflow** — Defaults to original copy order (`firstCopiedAt`) and auto-paste (`↵`), keeping sequential multi-item pasting predictable without list jumping.
- **Multi-Select & Paste Queue** — Select multiple items via `⇧↑`/`⇧↓` or `⌘+Click`, then:
  - `↵` to start a sequential **Paste Queue** (`PasteStack`),
  - `⌘↵` to **Paste All** sequentially into the active app,
  - `⌘C` to copy merged plain text (or load non-text items into a queue).
- **Electron / Chromium Image Reliability** — Automatically generates cached PNG representations via ImageIO for TIFF-only screenshots and reliably restores focus to the previous app before pasting.
- **High-Performance Engine** — Off-main-thread hardware-accelerated ImageIO thumbnail/preview downsampling, header-only image dimension reads, lazy SwiftData text loading, `NSCache`-backed color swatches, multi-core parallel fuzzy search, and zero-stall debounced search input.

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘⇧V` | Toggle Maccy popup |
| `↵` | Paste selected item (or start Paste Queue in multi-select) |
| `⌘↵` | Paste all selected items sequentially (in multi-select) |
| `⌘C` | Copy selected item(s) without pasting |
| `⌘P` | Cycle content-type filter |
| `⌥P` / `⌘⇧P` | Pin / unpin selected item |
| `⌃X` / `⌥⌫` | Delete selected item(s) |
| `⌃Space` | Toggle right preview pane |
| `⌘,` | Open Settings |
| `⌘⌥⌫` | Clear unpinned history |
| `⌘⌥⇧⌫` | Clear all history (including pinned) |
| `Esc` | Exit multi-select → clear search → reset filter → close popup |

## Build & Install

```bash
./scripts/build-and-install.sh
```

The script compiles the `Release` configuration, deep-signs the bundle (automatically using a local `"Maccy Local Dev"` certificate in Keychain if present, or ad-hoc `-` signing otherwise), replaces `/Applications/Maccy.app`, and launches it.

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

Based on [p0deje/Maccy](https://github.com/p0deje/Maccy) by Alexey Rodionov. Released under the [MIT License](./LICENSE).
