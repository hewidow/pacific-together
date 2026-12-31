# Zero-game closed-loop tests for co-op sync features (net.lua intent gating, guest breakables, plasma generator,
# Broadcast Transmitter, grab clusters, audio-log collectibles, reactive lockboxes) plus failing-mutation proofs.
# Compiles the repo's pinned UE4SS Lua interpreter once into local/lua-tests/lua.exe and runs the real shipping Lua
# modules inside an in-process Host + Guest(s) mock UE4/UE4SS runtime. No game install or Steam session needed.
param(
    [string]$Filter = "",
    [switch]$RebuildLua
)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path "$PSScriptRoot/..").Path
$out = Join-Path $repo 'local/lua-tests'
New-Item -ItemType Directory -Force $out | Out-Null
$luaExe = Join-Path $out 'lua.exe'

if ($RebuildLua -or -not (Test-Path $luaExe)) {
    $vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
    $vs = (& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath).Trim()
    if (-not $vs) { throw 'An installed Visual C++ toolchain is required to build local/lua-tests/lua.exe' }
    $luaSrc = Join-Path $repo 'native/RE-UE4SS/deps/first/LuaRaw'
    if (-not (Test-Path "$luaSrc/src")) {
        $commonDir = (& git -C $repo rev-parse --git-common-dir 2>$null)
        if ($commonDir) {
            $mainRepo = (Resolve-Path (Join-Path $commonDir '..')).Path
            $candidate = Join-Path $mainRepo 'native/RE-UE4SS/deps/first/LuaRaw'
            if (Test-Path "$candidate/src") { $luaSrc = $candidate }
        }
    }
    $sources = (Get-ChildItem "$luaSrc/src/*.c" | Where-Object Name -ne 'luac.c' | ForEach-Object { '"' + $_.FullName + '"' }) -join ' '
    $batch = @"
@echo off
set "PATH=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer;%PATH%"
call "$vs/VC/Auxiliary/Build/vcvars64.bat" >nul || exit /b 1
cd /d "$out"
cl /nologo /TC /O2 /I"$luaSrc/include" /Fe:lua.exe $sources || exit /b 1
"@
    $cmdPath = Join-Path $out 'build-lua.cmd'
    [IO.File]::WriteAllText($cmdPath, $batch, [Text.Encoding]::ASCII)
    & cmd /c "`"$cmdPath`""
    if ($LASTEXITCODE) { throw "Failed to build local Lua interpreter ($LASTEXITCODE)" }
}

$argsList = @("$PSScriptRoot/tests/test-sync.lua", $repo)
if ($Filter) { $argsList += $Filter }
& $luaExe @argsList
if ($LASTEXITCODE) { throw "Offline closed-loop Lua sync tests failed ($LASTEXITCODE)" }
