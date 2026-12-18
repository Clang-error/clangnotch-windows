<p align="center">
  <img src="https://raw.githubusercontent.com/Clang-error/clangnotch/main/assets/icon.png" width="128" alt="ClangNotch icon">
</p>

<h1 align="center">ClangNotch for Windows</h1>

<p align="center">
  English · <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  Your coding agents, live at the top of your screen.
</p>

---

The Windows version of [ClangNotch](https://github.com/Clang-error/clangnotch). It sits at the top centre of the screen like a notch and shows what Claude Code, Codex and Gemini are doing: which tool is running, whether a reply has finished, and whether one is waiting on you.

Early (0.2.3): it supports the Mac app's agent features so far.

## Mac and Windows

| Feature | Mac (original) | Windows |
|---|---|---|
| **Agents** | Supported | Partly |
| Claude Code, Codex, Gemini status | ✓ | ✓ |
| Done dropdown, go to the session's terminal | ✓ | ✓ |
| Answer permissions and questions, typed answers | ✓ | ✓ |
| Questions asked in chat | ✓ | ✓ |
| Risky and long commands marked before Allow | ✓ | ✓ |
| 5-hour and weekly limits with pace | ✓ | ✓ |
| Sessions list | ✓ | ✓ |
| Session view with steps and file changes | ✓ | ✗ |
| Agents tab: tokens and daily activity | ✓ | ✗ |
| Subagents in the notch | ✓ | ✓ |
| Waiting reminders and sounds | ✓ | ✓ |
| Sessions on SSH hosts | ✓ | ✗ |
| ClangNotch Mobile (iPhone) | ✓ | ✗ |
| **Tools** | Supported | Partly |
| Clipboard history, per-app volume, batteries, speed test and network, keyboard lock | ✓ | ✗ |
| Sidecar, display arrangement, tethering | ✓ | ✗ |
| Media player, AirPods, volume and brightness sliders | ✓ | ✗ |
| **Notch and app** | Supported | Partly |
| Liquid Glass | ✓ | ✓ |
| Other colours (wallpaper, eyedropper and more) | ✓ | Tint only |
| Pick the display | ✓ | ✓ |
| Hide over full-screen apps | ✓ | ✓ |
| Menu bar icon / tray icon | ✓ | ✓ |
| Launch at login, Korean and English | ✓ | ✓ |
| Updates itself | ✓ | ✓ |

## Install

Download from [Releases](../../releases):

- `ClangNotch-Setup-<version>.exe` for most PCs (x64)
- `ClangNotch-Setup-<version>-arm64.exe` for Windows on ARM (Snapdragon)

It installs for your account only, with no admin prompt. The installer isn't signed, so SmartScreen asks once: **More info → Run anyway**.

Requires Windows 10 1803 or later.

## Features

- Live status for Claude Code, Codex and Gemini (Antigravity CLI), read from `~/.claude/projects`, `~/.codex/sessions` and `~/.gemini`
- The closed notch shows the tool that's running in its wings, then Done when a session ends
- When a session ends, the first line of the reply and how long it took drop down, with a button to go to the terminal it runs in and OK to close it
- Answer permission requests and `AskUserQuestion` questions from the notch, choices or a typed answer. Codex app questions can be answered from it too (a setting)
- Risky commands (PowerShell and cmd included) are marked before you allow them, and a long command opens in full first
- A Claude session waiting on you (an MCP input, a background agent) drops down too
- A reply that ends with a question drops down as Needs reply and shows in the NEEDS YOU card (a setting)
- Open the notch for 5-hour and weekly limits for Claude, Codex and Gemini, with where each is heading by its reset, and the sessions list. Click a session to go to its terminal
- Liquid Glass or a plain tint behind the open notch and its dropdowns
- Hides over full-screen apps, or stays (a setting). Follows Windows' animation setting
- Tray icon with the session count, launch at login, and a settings window
- Korean on a Korean system, English on any other, or pick one in Settings
- Downloads a new version itself and installs it when you click **Restart to Update** (Settings → About, or the tray menu). Only installers signed with the project's key are installed

## Hooks and data

On first run the app adds its hooks to `~/.claude/settings.json` (backing up the original first) and, once Antigravity CLI has run on the PC, to `~/.gemini/config/hooks.json`. `~/.codex/hooks.json` gets one only while answering Codex questions from the notch is on. The hooks post to a socket in `%LOCALAPPDATA%\ClangNotch`, and turning an agent off in Settings takes its hooks out.

Uninstalling runs `ClangNotch.exe --uninstall`, which takes the hooks and the login item out, then deletes `%LOCALAPPDATA%\ClangNotch` and `%USERPROFILE%\.clangnotch`.

## Build

Written in Swift. The code that reads the agents' files and works out their state is the Mac app's `ClangNotch/Shared`, through the `external/clangnotch` submodule.

Needs the Swift toolchain for Windows and the Visual Studio Build Tools (C++ tools, Windows 11 SDK).

```powershell
git clone --recurse-submodules https://github.com/Clang-error/clangnotch-windows.git
cd clangnotch-windows
swift build -c release          # development build, needs the Swift runtime on the PC
tools\build-release.ps1         # release build, Swift linked into the exe
tools\build-installer.ps1       # dist\ClangNotch-Setup-<version>.exe, needs Inno Setup 6
tools\build-installer.ps1 -Arch arm64   # dist\ClangNotch-Setup-<version>-arm64.exe
```

The ARM64 build is cross-compiled on an x64 PC and also needs the Build Tools' "MSVC v143 ARM64/ARM64EC build tools". The version is set in `Sources/ClangNotchWin/AppVersion.swift`. Before a release, sign each installer on the Mac with `swift tools/sign-update.swift dist/*.exe` and upload the `.sig` files beside them: the app updates itself only to an installer signed with that key. `tools/make-ico.py` (on a Mac) makes `installer\ClangNotch.ico` from the Mac app's icon.

`--demo` runs through the states without an agent.

## License

[MIT](LICENSE)
