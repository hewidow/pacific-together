# Run with Windows PowerShell: validates the release zip (-Installer) without touching an installed game or real saves.
param([Parameter(Mandatory)][string]$Installer, [Parameter(Mandatory)][string]$GameExe)
$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path "$PSScriptRoot\..").Path
$root = Join-Path $Repo ('local\launcher-package-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $root | Out-Null
$env:LOCALAPPDATA = Join-Path $root 'localappdata'
$env:APPDATA = Join-Path $root 'appdata'
function Check($ok, $name) { if (-not $ok) { throw "FAIL $name" }; Write-Output "PASS $name" }
# the release zip unpacks to one folder: the launcher next to install.ps1, the docs and game/
$unzipped = Join-Path $root 'unzipped'
New-Item -ItemType Directory -Path $unzipped | Out-Null
tar -x -f (Resolve-Path $Installer).Path -C $unzipped
if ($LASTEXITCODE) { throw 'unzip failed' }
$cache = (Get-ChildItem -Directory $unzipped | Select-Object -First 1).FullName
Check (-not ((tar -t -f (Resolve-Path $Installer).Path) -like '*\*')) 'zip paths use forward slashes'
foreach ($f in 'PacificTogether.exe', 'install.ps1', 'README.txt', 'GUIDE.md', 'CHANGELOG.md', 'i18n\zh-CN\README.txt', 'i18n\zh-CN\GUIDE.md', 'i18n\zh-CN\CHANGELOG.md', 'game\ue4ss\Mods\PacificTogether\version.txt', 'game\ue4ss\Mods\PacificTogetherNative\dlls\main.dll') {
    Check (Test-Path "$cache\$f") "package has $f"
}
foreach ($old in 'README.zh.txt', 'GUIDE.zh.md', 'CHANGELOG.zh.md') {
    Check (-not (Test-Path "$cache\$old")) "package root does not contain scattered $old"
}
$asm = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes("$cache\PacificTogether.exe"))
Check ($null -eq $asm.GetManifestResourceStream('payload.zip')) 'launcher carries no embedded payload'
$app = $asm.GetType('App', $true)
$flags = [Reflection.BindingFlags]'Static,NonPublic'
function Call($name, $params) {
    $values = @($params | ForEach-Object { $_.PSObject.BaseObject })
    $app.GetMethod($name, $flags).Invoke($null, [object[]]$values)
}

$bin = Join-Path $root 'launch-probe'
New-Item -ItemType Directory -Path $bin | Out-Null
$source = Join-Path $root 'Probe.cs'
[IO.File]::WriteAllText($source, 'class Probe { static void Main() { System.IO.File.WriteAllText("launch.txt", System.Environment.CurrentDirectory); } }')
& "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:exe "/out:$bin\PenDriverPro-Win64-Shipping.exe" $source
if ($LASTEXITCODE) { throw 'probe compiler failed' }
$info = Call 'GameStartInfo' @($bin, $false)
Check ($info.FileName -eq "$bin\PenDriverPro-Win64-Shipping.exe") 'direct launch selects the chosen copy'
Check ($info.WorkingDirectory -eq $bin) 'direct launch uses the game binary directory'
[Diagnostics.Process]::Start($info).WaitForExit()
Check ((Get-Content "$bin\launch.txt" -Raw) -eq $bin) 'selected executable actually runs in that directory'
$steam = Call 'SteamExe' @()
if ($steam) {
    $info = Call 'GameStartInfo' @($bin, $true)
    Check ($info.FileName -eq $steam -and $info.Arguments -eq '-applaunch 1458140') 'Steam mode builds the explicit app launch command'
}

Check ((Get-FileHash $GameExe).Hash -eq '568BB63476C6DE5FC2B1878572A655DD631DD25BB44FE304E3D96A51F6B98F7E') 'supported game executable'
$game = Join-Path $root 'isolated-game'
$gameBin = Join-Path $game 'PenDriverPro\Binaries\Win64'
New-Item -ItemType Directory -Force $gameBin | Out-Null
Copy-Item -LiteralPath $GameExe -Destination "$gameBin\PenDriverPro-Win64-Shipping.exe"
$savedIn = Join-Path $env:LOCALAPPDATA 'PenDriverPro\Saved'
New-Item -ItemType Directory -Force $savedIn | Out-Null
Set-Content (Join-Path $savedIn 'probe.txt') 'save probe'
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$cache\install.ps1" -GameDir $game
if ($LASTEXITCODE) { throw 'isolated installation failed' }
$module = Join-Path $gameBin 'ue4ss\Mods\PacificTogether\Scripts\worldclock.lua'
Check (Test-Path $module) 'mod installs into the isolated copy'
$backups = @(Get-ChildItem (Join-Path $cache 'backup') -Filter 'PacificDrive-saves-backup-*.zip' -ErrorAction SilentlyContinue)
Check ($backups.Count -ge 1) 'save backup is written into backup next to the package'
$backupList = tar -t -f $backups[0].FullName
Check (($backupList -join "`n") -match 'probe\.txt') 'save backup contains the save data'
Remove-Item -LiteralPath $module
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$cache\install.ps1" -GameDir $game -Join '127.0.0.1:7777'
if ($LASTEXITCODE) { throw 'isolated repair failed' }
Check (Test-Path $module) 'same-version install repairs missing feature files'
Check ((Get-Content "$gameBin\ue4ss\Mods\PacificTogether\join.txt" -Raw) -eq '127.0.0.1:7777') 'direct-IP configuration is written to the selected copy'

# hotkeys: the launcher edits keybinds.txt in the installed mod (the game has no session here)
$scripts = Join-Path $gameBin 'ue4ss\Mods\PacificTogether\Scripts'
Check ((Get-Content "$scripts\common.lua" -Raw) -match 'function M\.keybind') 'installed mod exposes the key bind lookup'
Check ((Get-Content "$scripts\rescue.lua" -Raw) -match 'key\(common\.keybind\("rescue"\)') 'rescue menu uses the configured key'
Check ((Get-Content "$scripts\common.lua" -Raw) -match 'function M\.t\(') 'installed mod exposes the language lookup'
Check ((Get-Content "$scripts\common.lua" -Raw) -match 'language\.txt') 'installed mod reads language.txt'
$settingsDir = Join-Path $env:APPDATA 'PacificTogether'
New-Item -ItemType Directory -Force $settingsDir | Out-Null
@($game, '127.0.0.1:7777', 'host', 'direct') | Set-Content (Join-Path $settingsDir 'launcher.txt') -Encoding Ascii
$known = $app.GetMethod('BuildKnownKeys', $flags).Invoke($null, @())
Check ($known.ContainsKey('F9') -and $known.ContainsKey('MiddleMouseButton') -and $known.ContainsKey('Zero') -and $known.ContainsKey('Insert')) 'launcher knows UE key names'
$ctor = $app.GetConstructor([Reflection.BindingFlags]'Instance,NonPublic,Public', $null, [Type[]]@([int]), $null)
$hot = $ctor.Invoke([object[]]@(4))
$inst = [Reflection.BindingFlags]'Instance,NonPublic'
function Field($name) { $hot.GetType().GetField($name, $inst).GetValue($hot) }
function CheckHot($ok, $name) { if (-not $ok) { throw "FAIL $name" }; Write-Output "PASS $name" }
$rescue = Field 'rescueKey'
CheckHot ($rescue.Text -eq 'F9') 'hotkeys page shows default rescue key'
$problem = [object[]]@($null)
$rescue.Text = 'Bogus'
$bad = $hot.GetType().GetMethod('NormalizeHotkeys', $inst).Invoke($hot, $problem)
CheckHot ((-not $bad) -and ($problem[0] -match 'Unknown key')) 'unknown key is rejected'
$rescue.Text = 'F8'
$problem = [object[]]@($null)
$bad = $hot.GetType().GetMethod('NormalizeHotkeys', $inst).Invoke($hot, $problem)
CheckHot ((-not $bad) -and ($problem[0] -match 'used more than once')) 'duplicate key is rejected'
$rescue.Text = 'f7'
$problem = [object[]]@($null)
$ok = $hot.GetType().GetMethod('NormalizeHotkeys', $inst).Invoke($hot, $problem)
CheckHot ($ok -and $rescue.Text -eq 'F7') 'key names are canonicalized'
CheckHot ([bool]$hot.GetType().GetMethod('WriteKeybinds', $inst).Invoke($hot, $null)) 'keybinds are written into the installed mod'
$kb = Join-Path $gameBin 'ue4ss\Mods\PacificTogether\keybinds.txt'
CheckHot (Test-Path $kb) 'keybinds.txt exists'
CheckHot ((Get-Content $kb -Raw) -match 'rescue=F7') 'rescue key is saved'
$loaded = $hot.GetType().GetMethod('LoadKeybindsFile', $inst).Invoke($hot, $null)
CheckHot ($loaded[0] -eq 'F7' -and $loaded[2] -eq 'MiddleMouseButton' -and $loaded[3] -eq 'H') 'keybinds round-trip from disk'
$hot.GetType().GetMethod('SaveSettings', $inst).Invoke($hot, $null)
$saved = Get-Content (Join-Path $settingsDir 'launcher.txt')
CheckHot ($saved.Length -eq 9 -and $saved[4] -eq 'F7' -and $saved[7] -eq 'H' -and $saved[8] -eq 'en') 'launcher settings keep the key binds and language'
CheckHot ((Get-Content (Join-Path $gameBin 'ue4ss\Mods\PacificTogether\language.txt') -Raw).Trim() -eq 'en') 'language.txt is written into the installed mod'
$rescue.Text = 'F9'
$hot.GetType().GetMethod('LoadSettings', $inst).Invoke($hot, $null)
CheckHot ($rescue.Text -eq 'F7') 'reopening the launcher shows the saved key'
# older launcher.txt layouts still load (five key binds: the removed alternate slot is skipped)
@($game, '127.0.0.1:7777', 'host', 'direct', 'F9', 'F8', 'End', 'MiddleMouseButton', 'H', 'en') | Set-Content (Join-Path $settingsDir 'launcher.txt') -Encoding Ascii
$hot.GetType().GetMethod('LoadSettings', $inst).Invoke($hot, $null)
CheckHot ($rescue.Text -eq 'F9' -and (Field 'unstickKey').Text -eq 'F8' -and (Field 'pingKey').Text -eq 'MiddleMouseButton' -and (Field 'healKey').Text -eq 'H') 'old ten-line settings keep their keys'
@($game, '127.0.0.1:7777', 'host', 'direct', 'F9', 'F8', 'End', 'MiddleMouseButton', 'H') | Set-Content (Join-Path $settingsDir 'launcher.txt') -Encoding Ascii
$hot.GetType().GetMethod('LoadSettings', $inst).Invoke($hot, $null)
CheckHot ($rescue.Text -eq 'F9' -and (Field 'pingKey').Text -eq 'MiddleMouseButton') 'old nine-line settings without a language keep their keys'
@('rescue=F9', 'unstick=F8', 'unstick2=End', 'ping=MiddleMouseButton', 'heal=H') | Set-Content $kb -Encoding Ascii
$old = $hot.GetType().GetMethod('LoadKeybindsFile', $inst).Invoke($hot, $null)
CheckHot ($old.Length -eq 4 -and $old[0] -eq 'F9' -and $old[1] -eq 'F8' -and $old[2] -eq 'MiddleMouseButton' -and $old[3] -eq 'H') 'old keybinds.txt drops the removed alternate key'
# LimitsMarkdown formats Known issues as markdown headings in both languages (using i18n\zh-CN in Chinese)
$baseField = $app.GetField('baseDir', [Reflection.BindingFlags]'Static,NonPublic')
$origBase = $baseField.GetValue($null)
try {
    $baseField.SetValue($null, $cache)
    $limEn = $hot.GetType().GetMethod('LimitsMarkdown', $inst).Invoke($hot, $null)
    CheckHot ($limEn -match '^# Known limitations' -and $limEn -match '## Known issues') 'English LimitsMarkdown formats Known issues'
    $app.GetMethod('ForceLanguage', [Reflection.BindingFlags]'Static,Public').Invoke($null, @('zh'))
    $limZh = $hot.GetType().GetMethod('LimitsMarkdown', $inst).Invoke($hot, $null)
    CheckHot ($limZh -match '^# 已知限制' -and $limZh -match '## 已知问题') 'Chinese LimitsMarkdown reads i18n\zh-CN\README.txt and formats Known issues'
    $docZh = $hot.GetType().GetMethod('Doc', $inst).Invoke($hot, @('GUIDE.md', 'GUIDE.zh.md'))
    CheckHot ($docZh -match '# 测试者指南') 'Chinese Doc reads i18n\zh-CN\GUIDE.md'
} finally {
    $app.GetMethod('ForceLanguage', [Reflection.BindingFlags]'Static,Public').Invoke($null, @('en'))
    $baseField.SetValue($null, $origBase)
}
$hot.Dispose()
Write-Output "Results: $root"
