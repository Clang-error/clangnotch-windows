# Release build: the Swift runtime is linked into the exe, so it runs on a PC without Swift.
# Only Windows' own DLLs and the VC++ runtime (vcruntime140, msvcp140) are needed beside it.
# -Arch arm64 builds for Windows on ARM (needs the Build Tools' "MSVC ARM64/ARM64EC build tools").
param([ValidateSet('x64', 'arm64')] [string]$Arch = 'x64')
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot)
# Static FoundationNetworking asks for curl.lib; the SDK ships it as libcurl.lib, which needs
# zlib, brotli and the Windows libraries curl uses.
$swiftArch = @{ x64 = 'x86_64'; arm64 = 'aarch64' }[$Arch]
$static = Join-Path $env:SDKROOT "usr\lib\swift_static\windows\$swiftArch"
$curl = @("/LIBPATH:$static", '/NODEFAULTLIB:curl.lib', 'libcurl.lib', 'zlibstatic.lib', 'brotlidec.lib', 'brotlicommon.lib',
    'ws2_32.lib', 'crypt32.lib', 'wldap32.lib', 'normaliz.lib', 'bcrypt.lib', 'secur32.lib', 'iphlpapi.lib') |
    ForEach-Object { '-Xlinker', $_ }
# Swift Build, the default build system, ignores --triple and builds for the host; the native one
# cross-builds, but links the Swift runtime statically only when the compiler is told too.
$scratch, $target = if ($Arch -eq 'x64') { '.build-static', @() } else {
    ".build-static-$Arch", @('--build-system', 'native', '--triple', "$swiftArch-unknown-windows-msvc", '-Xswiftc', '-static-stdlib') }
swift build -c release --static-swift-stdlib --scratch-path $scratch @target @curl
if ($LASTEXITCODE -ne 0) { throw "swift build failed: $LASTEXITCODE" }
$exe = Get-ChildItem $scratch -Recurse -Filter ClangNotchWin.exe | Where-Object FullName -match '\\Products\\Release|\\release\\' | Select-Object -First 1
"{0} ({1:N1} MB)" -f $exe.FullName, ($exe.Length / 1MB)
