# Webcap

A tiny, zero-dependency native macOS utility that captures any local HTML file or remote URL as a crisp PNG saved directly to `~/Desktop`.

Built with Swift, SwiftUI, AppKit, WebKit, CoreGraphics, and ImageIO — compiled straight from `swiftc` with no Xcode project and no third-party dependencies.

<img width="668" height="368" alt="20261226-112655-067706-Nd1X3Fga" src="https://github.com/user-attachments/assets/cc1bc7a6-2629-4e24-9038-f10be9fe33bb" />

## Features

- **Local & remote capture**: accepts `http://`, `https://`, `file://`, bare domains, `localhost`/`127.0.0.1`, absolute paths, and `~/...` paths.
- **Drag-and-drop only**: drop HTML, SVG, XHTML, `.webloc`/`.inetloc`/`.url` files, or browser URLs directly onto the Webcap window — or onto the Webcap icon in the Dock or Finder. Multiple dropped items are queued and captured automatically.
- **Resolution presets & Tailwind breakpoints**:
  - Standard: Default (`2056×1329`), MacBook (`1440×900`), Full HD (`1920×1080`), 4K UHD (`3840×2160`), Mobile (`390×844`)
  - Tailwind: `sm` (`640×960`), `md` (`768×1024`), `lg` (`1024×768`), `xl` (`1280×800`), `2xl` (`1536×960`)
  - Custom width × height with quick swap (`W ↔ H`)
- **Ignore height (full-page capture)**: measures full document height after fonts, images, and `requestAnimationFrame` layouts finish so tall pages keep their footers.
- **Smart Auto settle & Delay**: defaults to **Auto delay**, which tracks in-flight `fetch`/`XMLHttpRequest` calls, subresource loads, DOM mutations, fonts, and images and waits until the page goes quiet before capturing; or choose **No delay** or a fixed delay (`1s`, `2s`, `3s`, `5s`, `10s`) for animations or slow scripts.
- **1× / 2× / 3× DPI support**: keeps the CSS layout viewport at your chosen breakpoint while scaling output pixels and embedding PNG DPI metadata (`72` / `144` / `216` DPI).
- **Persistent settings**: remembers your resolution, custom dimensions, ignore-height toggle, delay, and DPI across saves and launches.
- **Datetime-stamped output**: saves collision-safe files to `~/Desktop/webcap-YYYY-MM-DD-HHMMSS.png` and offers **Reveal in Finder**.
- **Unoccluded WebKit rendering**: keeps `requestAnimationFrame`, `ResizeObserver`, web fonts, and SVG overlays alive even for viewports larger than your display.

## Download

Download the latest release (`Webcap-v1.2.0-macos-arm64.zip` for Apple Silicon) from [Releases](https://github.com/evaneykelen/webcap/releases/latest), unzip it, and move `Webcap.app` into `/Applications`.

Because the app is ad-hoc signed rather than notarized with an Apple Developer ID, macOS Gatekeeper may block the first launch. Allow it in **System Settings → Privacy & Security**, or run:

```sh
xattr -dr com.apple.quarantine /Applications/Webcap.app
```

## Requirements

- macOS with Xcode Command Line Tools (`xcode-select --install`)

## Build & Run

```sh
make test
make app
open Webcap.app
```

## CLI Usage

```sh
./Webcap.app/Contents/MacOS/Webcap \
  --capture https://example.com \
  --width 1280 --height 800 \
  --scale 2 \
  --delay auto \
  --full-page \
  --out output.png
```

Omit `--out` to save to `~/Desktop/webcap-YYYY-MM-DD-HHMMSS.png`.

## Regenerating the Icon

```sh
swift Scripts/build_icon.swift path/to/source-1024.png Resources/AppIcon.png Resources/AppIcon.icns
```

## License

[MIT](LICENSE)
