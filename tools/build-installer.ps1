# dist\ClangNotch-Setup-<version>.exe: the release build, the VC++ runtime DLLs it imports (from
# the Build Tools' redist folder, which may be shipped beside an app) and the icon, through Inno Setup 6.
# -Arch arm64 makes dist\ClangNotch-Setup-<version>-arm64.exe for Windows on ARM.
param([ValidateSet('x64', 'arm64')] [string]$Arch = 'x64')
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot)
& "$PSScriptRoot\build-release.ps1" -Arch $Arch
$scratch = if ($Arch -eq 'x64') { '.build-static' } else { ".build-static-$Arch" }
$exe = Get-ChildItem $scratch -Recurse -Filter ClangNotchWin.exe | Where-Object FullName -match '\\Products\\Release|\\release\\' | Select-Object -First 1

$stage = '.build-installer'
Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
New-Item -ItemType Directory $stage | Out-Null
Copy-Item $exe.FullName "$stage\ClangNotch.exe"

$objdump = Get-ChildItem "$env:LOCALAPPDATA\Programs\Swift\Toolchains" -Recurse -Filter llvm-objdump.exe | Select-Object -First 1
$imports = & $objdump.FullName -p $exe.FullName | Select-String 'DLL Name: (.+)$' | ForEach-Object { $_.Matches[0].Groups[1].Value.ToLower() }
$crt = Get-ChildItem "${env:ProgramFiles(x86)}\Microsoft Visual Studio\*\*\VC\Redist\MSVC\*\$Arch\Microsoft.VC14*.CRT" -Directory |
    Sort-Object FullName | Select-Object -Last 1
$shipped = Get-ChildItem $crt.FullName -Filter *.dll | Where-Object { $imports -contains $_.Name.ToLower() }
$shipped | Copy-Item -Destination $stage
"imports: $($imports -join ', ')"
"shipped: $(($shipped | ForEach-Object Name) -join ', ') from $($crt.FullName)"

$iscc = @("$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
$version = (Select-String -Path Sources\ClangNotchWin\AppVersion.swift -Pattern 'appVersion = "(.+)"').Matches[0].Groups[1].Value
& $iscc /Q "/DStage=$((Resolve-Path $stage).Path)" "/DArch=$Arch" "/DAppVersion=$version" installer\ClangNotch.iss
if ($LASTEXITCODE -ne 0) { throw "ISCC failed: $LASTEXITCODE" }
Get-ChildItem dist\*.exe | Sort-Object LastWriteTime | Select-Object -Last 1 | ForEach-Object { "{0} ({1:N1} MB)" -f $_.FullName, ($_.Length / 1MB) }
