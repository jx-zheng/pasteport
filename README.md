<p align="center">
  <img src="docs/icon.png" alt="Pasteport app icon" width="128">
</p>

# Pasteport

[![CI](https://github.com/jx-zheng/pasteport/actions/workflows/ci.yml/badge.svg)](https://github.com/jx-zheng/pasteport/actions/workflows/ci.yml)

Pasteport is a native macOS menu-bar utility that uploads a copied image or Finder file to an SSH destination and copies the resulting remote path back to your clipboard. It solves the gap when running terminal coding agents or shells over SSH (for example, over Tailscale), where pasting a screenshot directly into the remote terminal does not transfer the bytes.

Requirements: macOS 14 or later, `/usr/bin/ssh`, `/usr/bin/scp`, and working non-interactive SSH access (SSH key or `ssh-agent`). Tailscale is optional and works as a normal SSH hostname or `~/.ssh/config` alias.

Bundle id: `com.kevinzheng.pasteport`. Menu-bar agent (`LSUIElement = true`), no Dock icon, no main window, zero third-party Swift dependencies.

## Screenshots

<p align="center">
  <img src="docs/screenshots/panel-ready-dark.png" alt="Pasteport menu-bar panel in dark mode showing Dev Workstation (example-host) selected, a PNG screenshot preview with dimensions and generated filename, Upload Clipboard button, and two recent uploads." width="340">&nbsp;
  <img src="docs/screenshots/panel-success-dark.png" alt="Pasteport menu-bar panel in dark mode after uploading a screenshot to Dev Workstation, showing the absolute remote path and Copy Path button." width="340">
</p>
<p align="center"><em>Ready to upload (left) and completed upload with copied remote path (right).</em></p>

<p align="center">
  <img src="docs/screenshots/panel-uploading-dark.png" alt="Pasteport menu-bar panel in dark mode during an upload, showing the Upload stage, progress bar, elapsed timer, filename, and Cancel button." width="340">&nbsp;
  <img src="docs/screenshots/panel-ready-light.png" alt="Pasteport menu-bar panel in light mode with the same sample screenshot ready to upload." width="340">
</p>
<p align="center"><em>Uploading state with elapsed time and Cancel (left) and light mode ready state (right).</em></p>

<p align="center">
  <img src="docs/screenshots/settings-destinations-dark.png" alt="Pasteport Settings Destinations tab listing Dev Workstation (example-host) as default with a passing BatchMode SSH check and Build Box (build-box:2222)." width="390">&nbsp;
  <img src="docs/screenshots/settings-general-dark.png" alt="Pasteport Settings General tab showing the global shortcut recorder set to Control-Option-V, terminal-safe path escaping preview, optional typing toggle disabled by default, 25 MB warning threshold, and Launch at login." width="390">
</p>
<p align="center"><em>Settings tabs: Destinations with Test Connection (left) and General with shortcut recorder and output options (right).</em></p>

Every screenshot is rendered offscreen at 2× with deterministic sample data (`example-host`, `build-box`, synthetic thumbnail, and example filenames).

## Usage

1. Open **Settings…** from the Pasteport menu-bar panel and add an SSH destination (or import an explicit `Host` alias from `~/.ssh/config`). Click **Test** to verify non-interactive SSH access.
2. Copy an image or one or more files in Finder.
3. Press the global shortcut (**⌃⌥V** by default) or click **Upload Clipboard** in the menu-bar panel.
4. Paste the copied remote path into your SSH terminal or coding agent.

Behaviour details:

- **Clipboard priority.** When you trigger an upload or open the panel, Pasteport checks the pasteboard in order: (1) Finder file URLs, (2) PNG image data, (3) TIFF image data (converted to PNG before upload). Plain text alone is not uploaded and returns a clear message.
- **Filenames.** Copied files keep sanitized versions of their original names and extensions (stripping control characters, path separators, leading dots, and leading `-`). Raw clipboard images are named `pasteport-YYYY-MM-DD-HHMMSS-<6-hex>.png`. Existing remote files are never silently overwritten; collisions receive `-1`, `-2`, and so on.
- **Multiple files & escaping.** Escaped output modes (`Terminal-safe` and `Single-quoted`) join multiple remote paths with a single space rather than newlines, so pasting into an interactive shell or terminal agent will not submit a command early. `Raw` mode joins multiple paths with newlines.
- **Clipboard changed mid-upload.** Pasteport records `NSPasteboard.changeCount` when starting an upload. If you copy something else before the upload finishes, it leaves your newer clipboard intact and shows a warning so you can copy the path from the panel or Recent Uploads.
- **Optional typing & Accessibility.** Typing the remote path into the focused app is off by default. Enabling it requests Accessibility permission at that time; typing strips `\r`/`\n` so it never presses Return.

## Build and run

Requirements to build from source: Xcode with Swift 5.10+ toolchain and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The generated `Pasteport.xcodeproj` is gitignored.

```bash
# Run core unit tests (PasteportCore)
swift test

# Generate the Xcode project and run core + app tests
brew install xcodegen
xcodegen generate
xcodebuild test \
  -project Pasteport.xcodeproj \
  -scheme Pasteport \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  ENABLE_HARDENED_RUNTIME=NO

# Build Release and install locally (auto-selects Apple Development identity if present)
./scripts/install.sh
```

`scripts/install.sh` builds in Release, signs with the first valid `Apple Development` identity from `security find-identity` (or ad-hoc `-` if none is found), runs `codesign --verify --strict`, installs to `/Applications` when writable (otherwise `~/Applications`), and launches the app. Environment overrides: `DERIVED_DATA`, `INSTALL_DIR`, `PASTEPORT_IDENTITY`, and `NO_LAUNCH=1`.

**Signing note:** ad-hoc signing (`codesign -s -`) changes the binary `cdhash` on every rebuild. If you enable optional **Type remote path into focused app**, sign with a stable `Apple Development` identity so macOS does not forget your Accessibility grant across rebuilds.

### CI artifact

`.github/workflows/ci.yml` runs on standard hosted Apple-silicon `macos-15` runners with no Apple ID, signing certificate, SSH keys, or secrets. It zips the unsigned/ad-hoc-signed `Pasteport.app` with `ditto` as the `Pasteport-macOS-CI` workflow artifact (7-day retention). That artifact is a CI build, not a notarized release.

### Regenerating icon and screenshots

```bash
# Regenerate AppIcon.appiconset and docs/icon.png (requires Pillow only)
python3 scripts/make_app_icon.py

# Render deterministic 2x offscreen screenshots (light and dark)
Pasteport.app/Contents/MacOS/Pasteport --snapshot /tmp/pasteport-snap
```

## How an upload works

```mermaid
flowchart TD
    clipboard["Clipboard (on demand)"]
    stage["Temp PNG if image (0700 dir)"]
    mkdir["ssh /bin/sh: mkdir -p, verify writable, pwd -P"]
    scp["scp to hidden .pasteport-tmp-*.part"]
    rename["ssh /bin/sh: atomic ln + rm (collision-safe)"]
    out["Copy escaped absolute path (+ optional type)"]

    clipboard --> stage --> mkdir --> scp --> rename --> out
```

Every subprocess invokes `/usr/bin/ssh` or `/usr/bin/scp` directly via `Foundation.Process` argument arrays — Pasteport never builds a shell command string from user input on your Mac.

- Respects your existing `~/.ssh/config`, `ssh-agent`, keys, `known_hosts`, `ProxyJump`, and Tailscale hostnames.
- Runs with `BatchMode=yes`, `NumberOfPasswordPrompts=0`, and bounded `ConnectTimeout` / `ServerAliveInterval` / subprocess timeouts.
- Never passes `StrictHostKeyChecking=no`. If host-key verification fails, it instructs you to run `ssh <host>` once in Terminal to inspect and verify the fingerprint.
- If `scp` or finalization fails or is cancelled, Pasteport runs a best-effort remote `rm -f` on the hidden `.part` file and always deletes its local temporary directory.

## Settings

- **Destinations:** add, edit, delete, enable/disable, mark default, test non-interactive SSH connectivity, and import explicit `Host` aliases from `~/.ssh/config` (ignoring comments, `Match` blocks, wildcards, negations, and tokens).
- **Global Shortcut:** native key recorder with conflict reporting (`eventHotKeyExistsErr`), Reset (`⌃⌥V`), and Disable.
- **Output:** path escaping (`Terminal-safe`, `Single-quoted`, or `Raw`) with live preview, plus optional auto-typing (off by default).
- **Safety & Startup:** large-upload warning threshold (10, 25, 50, 100 MB, or Off; default 25 MB) and **Launch at login** via `SMAppService.mainApp`.

## Privacy and security

- Reads the clipboard only when you open the panel or trigger an upload. No background clipboard polling.
- Zero analytics, telemetry, accounts, cloud services, or outbound network traffic other than the SSH/SCP destinations you configure.
- No custom SSH stack; relies on system OpenSSH and strict host-key verification.
- Never extracts, displays, or logs `IdentityFile`, `ProxyCommand`, `HostName`, `User`, keys, passwords, clipboard contents, or file bytes.
- Local temporary files (converted PNGs) live under a `0700` temp directory (`0600` file mode) and are removed after upload, failure, or cancellation.
- No Accessibility permission is requested unless you opt into typing the remote path.

## Layout

```
.github/workflows/ci.yml   macOS CI workflow (tests, Release build, smoke test, snapshots, ditto zip)
Package.swift              PasteportCore Swift package (zero dependencies, macOS 14+)
project.yml                XcodeGen specification (generated .xcodeproj is gitignored)
Sources/PasteportCore/     Foundation-only models, validation, naming, escaping, SSH config/argv, pipeline
Tests/PasteportCoreTests/  Unit tests for PasteportCore
App/                       SwiftUI/AppKit menu-bar agent app
  Services/                Clipboard, Process runner, Carbon hotkey, Accessibility typer, SMAppService, UserDefaults
  MenuBar/                 NSStatusItem, NSPopover, template glyph renderer, PanelView
  HUD/                     Non-activating floating status HUD panel
  Settings/                Settings window, destination editor, hotkey recorder
  Snapshot/                Deterministic 2x offscreen snapshot renderer
  State/                   PasteportModel coordinator and neutral snapshot fixtures
  Assets.xcassets/         Generated AppIcon asset catalog
Tests/PasteportAppTests/   macOS NSPasteboard, Process SSH/SCP fixture, and UserDefaults tests
scripts/make_app_icon.py   Pillow-only icon generator
scripts/install.sh         Release build, sign, install, and launch script
docs/                      App icon and verified 2x README screenshots
```

## Tests

Verified on GitHub Actions `macos-26` (arm64, Xcode 26.6, Swift 6.3.3):

- `PasteportCoreTests` (49 tests, 0 failures): destination validation and flag-injection checks, clipboard priority classification, image filename generation and sanitization, POSIX shell escaping and newline stripping for typing, conservative bounded `~/.ssh/config` alias parsing, SSH/SCP argv arrays and IPv6 bracketing, MOTD-tolerant marker parsing, error classification, upload pipeline orchestration with temp cleanup, SCP percentage parsing, hotkey validation, and settings persistence models.
- `PasteportAppTests` (18 tests, 0 failures): isolated `NSPasteboard` priority order, multi-file materialization, folder rejection, PNG staging and cleanup, ImageIO thumbnail downscaling cap and TIFF-to-PNG streaming, split capture/stage API, plain-text/empty errors, user-facing copy free of draft version labels, `changeCount` write guard, `UserDefaults` persistence, live `NSPopover` downward expansion and top-edge pinning on initial open, resize, and reopen, and real `Foundation.Process` end-to-end runs against executable fake `ssh`/`scp` fixture scripts covering collision avoidance, host-key failure diagnostics, SCP failure cleanup, subprocess timeout termination, and prompt failure on missing executables.

Real remote SSH uploads against a live host were not run in CI (no SSH keys or Tailscale credentials are stored in the repository).

## Limitations

- Plain text alone is not uploaded.
- Folders copied in Finder are not supported (copy individual files or an image).
- Password-only SSH hosts fail because `ssh`/`scp` run with `BatchMode=yes` and `NumberOfPasswordPrompts=0`.
- The remote host is assumed to provide a POSIX `/bin/sh` with `mkdir`, `pwd -P`, `ln` (or `mv -n`), and `rm`.
- When `scp` runs without a TTY, it does not emit percentage lines; Pasteport shows an indeterminate progress bar with elapsed time and Cancel.
- Optional typing of the remote path requires Accessibility permission and is sensitive to rebuilds under ad-hoc signing.
- Remote reveal/open over SSH is out of scope.
- CI builds an unsigned/ad-hoc-signed artifact; it is not Developer ID signed or notarized.

## License

MIT. See [LICENSE](LICENSE).
