# JSON Studio

[English](README.md) | [简体中文](README.zh-CN.md)

A native macOS JSON and JSONL workbench built with Swift and AppKit. Read, inspect and edit structured data side by side, without uploading it anywhere. The application runs locally; its interface is currently in Simplified Chinese.

![JSON Studio reads a synthetic multiline JSON example side by side](docs/images/reading-mode.png)

**Use directly in the browser:** [JSON Studio Web](https://yuchengpersonal.github.io/json-studio/) — a static local-only JSON / JSONL editor, formatter and reader. No backend or account is required. The browser edition keeps documents in memory, supports local file import and download, and does not change the native macOS app. Supported browsers use a read-only system picker; the compatibility picker’s “Upload” wording grants local access only.

## Features

- Live, synchronized source and formatted-result panes; lossless JSON/JSONL parsing preserves key order, duplicate keys, exact numeric spellings, and escapes.
- Read-only reading mode displays decoded strings, including Unicode and multiline text, without altering the original JSON. Fold individual long strings or nested regions and copy their full contents.
- Multiple document tabs, unsaved-change indicators, draft recovery, and local import history (up to 100 entries). The tab strip scrolls horizontally when tabs overflow.
- Native find and replace, formatting, minification, error navigation, undo/redo, light/dark/system appearance, adjustable font and wrapping.
- Large-document rendering and cancellation-aware parsing; saves preserve original bytes and exports retain complete structured content.
- No network services, cloud synchronization, telemetry, or external runtime dependencies. Recovery and history are stored locally in `~/Library/Application Support/JSON Studio/`.

## System requirements

Apple Silicon Mac, macOS 13 or later. Build from source with Xcode Command Line Tools (Swift) and Python 3. Intel Macs and all macOS versions have not been verified. The distributed application is ad-hoc signed, not Developer ID signed or notarized.

## Install

Download the macOS archive and matching SHA-256 file from [Releases](https://github.com/yuchengpersonal/json-studio/releases). For version 1.7.6, verify the downloaded archive before extraction:

```sh
shasum -a 256 -c JSON-Studio-1.7.6.zip.sha256
```

Extract the archive and drag `JSON Studio.app` to Applications. Save your work and quit the previous version before replacing it. If macOS blocks an unnotarized application, the safer option is to build it locally from the reviewed source rather than disabling system security.

## Build and test

```sh
./scripts/build.sh
./scripts/test.sh
./scripts/test-ui.sh
./scripts/test-performance.sh
./scripts/package.sh
```

The UI and performance tests require a graphical macOS session. The UI suite exercises the native window and uses the system pasteboard and window screenshots (it restores its clipboard snapshot); avoid interacting with the app during the run. Build output, logs, screenshots and generated verification reports are local, ignored files. The release archive is `JSON-Studio-<version>.zip`; `package.sh` verifies signatures and the extracted file manifest.

## Shortcuts

| Action | Shortcut |
| --- | --- |
| Open file | `⌘O` |
| New / close tab | `⌘T` / `⌘W` |
| Next / previous tab | `⌃Tab` / `⌃⇧Tab` |
| Import history | `⇧⌘H` |
| Save source / Save source as | `⌘S` / `⌘⌥S` |
| Export full result | `⇧⌘S` |
| Find / Replace | `⌘F` / `⌘⌥F` |
| Format / Minify source | `⇧⌘F` / `⇧⌘M` |
| Locate error | `⌘⌥E` |
| Fold / Unfold current field | `⌘⌥[` / `⌘⌥]` |
| Reading / JSON editing | `⌘⌥R` |
| Increase / Decrease / Reset font size | `⌘=` / `⌘−` / `⌘0` |

## Data formats and limits

Automatic mode attempts JSON before JSONL. `.jsonl` and `.ndjson` select JSONL. UTF-8/BOM and LF/CRLF are supported; JSON5, comments, single quotes and trailing commas are not. Input is limited to 20 MiB, nesting to 256 levels, and data to 500,000 nodes; very large expanded views prompt splitting. All sample data in this repository is synthetic. Keep sensitive input out of issue reports and test fixtures.

## Project layout

- `Sources/` — parser and native application.
- `Tests/` — core, precision, recovery, and resource-limit tests.
- `Resources/` — application metadata and icons.
- `scripts/` — build, package and test tools.
- `samples/` — synthetic examples.

[Changelog](docs/changelog.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md)

## License

[MIT](LICENSE). The project uses macOS system frameworks; no third-party libraries are bundled with the source.
