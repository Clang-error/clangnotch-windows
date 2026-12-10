# Release build: the Swift runtime is linked into the exe, so it runs on a PC without Swift.
# Only Windows' own DLLs and the VC++ runtime (vcruntime140, msvcp140) are needed beside it.
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot)
swift build -c release --static-swift-stdlib --scratch-path .build-static
$exe = Get-ChildItem .build-static -Recurse -Filter ClangNotchWin.exe | Select-Object -First 1
"{0} ({1:N1} MB)" -f $exe.FullName, ($exe.Length / 1MB)
