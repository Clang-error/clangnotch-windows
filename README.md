# ClangNotch for Windows

The Windows version of [ClangNotch](https://github.com/Clang-error/clangnotch): a pill at the top centre of the screen that shows what Claude Code, Codex and Gemini are doing.

Early work. Written in Swift; the agent parsers and rules come from the Mac app's `ClangNotch/Shared` through the `external/clangnotch` submodule.

## Build

Needs the Swift toolchain for Windows and the Visual Studio Build Tools (C++ tools, Windows 11 SDK).

```powershell
git clone --recurse-submodules <this repo>
swift build -c release          # development build, needs the Swift runtime on the PC
tools\build-release.ps1         # release build, Swift linked into the exe
tools\build-installer.ps1       # dist\ClangNotch-Setup-<version>.exe, needs Inno Setup 6
tools\build-installer.ps1 -Arch arm64   # dist\ClangNotch-Setup-<version>-arm64.exe for Windows on ARM
```

The ARM64 build is cross-compiled on an x64 PC and needs the Build Tools' "MSVC v143 ARM64/ARM64EC build tools" too. The x64 installer also runs on Windows 11 on ARM, emulated.

The installer is per user (`%LOCALAPPDATA%\Programs\ClangNotch`, no admin). The version is `AppVersion` in `installer\ClangNotch.iss`. Uninstalling runs `ClangNotch.exe --uninstall`, which takes the app's hooks out of Claude Code, Codex and Antigravity and turns off its login item, then deletes `%LOCALAPPDATA%\ClangNotch` and `%USERPROFILE%\.clangnotch`. `tools/make-ico.py` (on a Mac) makes `installer\ClangNotch.ico` from the Mac app's icon.

`--demo` runs through the states without an agent.
