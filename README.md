# ClangNotch for Windows

The Windows version of [ClangNotch](https://github.com/Clang-error/clangnotch): a pill at the top centre of the screen that shows what Claude Code, Codex and Gemini are doing.

Early work. Written in Swift; the agent parsers and rules come from the Mac app's `ClangNotch/Shared` through the `external/clangnotch` submodule.

## Build

Needs the Swift toolchain for Windows and the Visual Studio Build Tools (C++ tools, Windows 11 SDK).

```powershell
git clone --recurse-submodules <this repo>
swift build -c release          # development build, needs the Swift runtime on the PC
tools\build-release.ps1         # release build, Swift linked into the exe
```

`--demo` runs through the states without an agent.
