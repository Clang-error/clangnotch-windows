# Release build: the Swift runtime is linked into the exe, so it runs on a PC without Swift.
# Only Windows' own DLLs and the VC++ runtime (vcruntime140, msvcp140) are needed beside it.
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot)
# Static FoundationNetworking asks for curl.lib; the SDK ships it as libcurl.lib, which needs
# zlib, brotli and the Windows libraries curl uses.
$static = Join-Path $env:SDKROOT 'usr\lib\swift_static\windows\x86_64'
$curl = @("/LIBPATH:$static", '/NODEFAULTLIB:curl.lib', 'libcurl.lib', 'zlibstatic.lib', 'brotlidec.lib', 'brotlicommon.lib',
    'ws2_32.lib', 'crypt32.lib', 'wldap32.lib', 'normaliz.lib', 'bcrypt.lib', 'secur32.lib', 'iphlpapi.lib') |
    ForEach-Object { '-Xlinker', $_ }
swift build -c release --static-swift-stdlib --scratch-path .build-static @curl
if ($LASTEXITCODE -ne 0) { throw "swift build failed: $LASTEXITCODE" }
$exe = Get-ChildItem .build-static -Recurse -Filter ClangNotchWin.exe | Where-Object FullName -match '\\Products\\Release' | Select-Object -First 1
"{0} ({1:N1} MB)" -f $exe.FullName, ($exe.Length / 1MB)
