# Zero-game closed-loop tests for guest upgrades, host ScanObject on lbadd, and wreck-part scan caching:
#   - core/net.lua intent protection for g.prog.upg / g.prog.lbadd
#   - world/progression.lua ScanObject hook inside g.prog.lbadd + bidirectional g.prog.upg player upgrades
#   - inventory/loot.lua kind P near/far timing regression fix
#   - Failing mutations: noscansync, noupgsync, nopartnear
param(
    [string]$Filter = "",
    [string]$LuaExe = "",
    [switch]$RebuildLua
)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path "$PSScriptRoot/..").Path
$out = Join-Path $repo 'local/lua-tests'
New-Item -ItemType Directory -Force $out | Out-Null

if ($LuaExe) {
    if (-not (Test-Path $LuaExe)) { throw "Specified -LuaExe not found: $LuaExe" }
    $luaBin = (Resolve-Path $LuaExe).Path
} else {
    $luaBin = Join-Path $out 'lua.exe'
    if ($RebuildLua -or -not (Test-Path $luaBin)) {
        $luaSrc = Join-Path $repo 'native/RE-UE4SS/deps/first/LuaRaw'
        if (-not (Test-Path (Join-Path $luaSrc 'src'))) {
            throw "Missing Lua source at $luaSrc (initialize submodule native/RE-UE4SS or pass -LuaExe <path-to-lua.exe>)"
        }
        $vcvars = $null
        $vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
        if (Test-Path $vswhere) {
            $vsRaw = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
            if ($vsRaw) {
                $cand = Join-Path ($vsRaw.Trim()) 'VC/Auxiliary/Build/vcvars64.bat'
                if (Test-Path $cand) { $vcvars = $cand }
            }
        }
        if (-not $vcvars) {
            $fallbacks = @(
                "${env:ProgramFiles(x86)}\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat",
                "${env:ProgramFiles(x86)}\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat",
                "${env:ProgramFiles(x86)}\Microsoft Visual Studio\2022\Professional\VC\Auxiliary\Build\vcvars64.bat",
                "${env:ProgramFiles(x86)}\Microsoft Visual Studio\2022\Enterprise\VC\Auxiliary\Build\vcvars64.bat",
                "${env:ProgramFiles}\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat",
                "${env:ProgramFiles}\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat",
                "${env:ProgramFiles}\Microsoft Visual Studio\2022\Professional\VC\Auxiliary\Build\vcvars64.bat",
                "${env:ProgramFiles}\Microsoft Visual Studio\2022\Enterprise\VC\Auxiliary\Build\vcvars64.bat"
            )
            foreach ($f in $fallbacks) {
                if (Test-Path $f) { $vcvars = $f; break }
            }
        }
        if (-not $vcvars) { throw 'An installed Visual C++ toolchain (vcvars64.bat) is required to build local/lua-tests/lua.exe' }
        $sources = (Get-ChildItem "$luaSrc/src/*.c" | Where-Object Name -ne 'luac.c' | ForEach-Object { '"' + $_.FullName + '"' }) -join ' '
        $batch = @"
@echo off
set "PATH=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer;%PATH%"
call "$vcvars" >nul || exit /b 1
cd /d "$out"
cl /nologo /TC /O2 /I"$luaSrc/include" /Fe:lua.exe $sources || exit /b 1
"@
        $cmdPath = Join-Path $out 'build-lua.cmd'
        [IO.File]::WriteAllText($cmdPath, $batch, [Text.Encoding]::ASCII)
        & cmd /c "`"$cmdPath`""
        if ($LASTEXITCODE) { throw "Failed to build local Lua interpreter ($LASTEXITCODE)" }
    }
}

$argsList = @("$PSScriptRoot/tests/test-prog-loot-sync.lua", $repo)
if ($Filter) { $argsList += $Filter }
& $luaBin @argsList
if ($LASTEXITCODE) { throw "Progression/loot closed-loop tests failed ($LASTEXITCODE)" }
