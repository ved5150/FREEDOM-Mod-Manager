# FREEDOM Mod Manager - a mod manager for Dirt Town
# A small local web app: this script is the server (127.0.0.1 only), ui\index.html is the window.
param([string]$Nxm = '', [switch]$NoWindow)

$ErrorActionPreference = 'Stop'
$AppName    = "FREEDOM Mod Manager"
$AppVersion = '1.8.7'
$AppDir     = $PSScriptRoot
$Root       = Split-Path -Parent $AppDir
$DataDir    = Join-Path $Root 'data'
if (-not (Test-Path -LiteralPath $DataDir)) { New-Item -ItemType Directory -Path $DataDir | Out-Null }
$LogFile    = Join-Path $DataDir 'fmm.log'
$Port       = 47821
$Games = [ordered]@{
  dirttown = @{ id = 'dirttown'; name = 'Dirt Town'; short = 'DIRT TOWN'; nexus = 'dirttown'; steam = '5275590'; process = 'dirttown'; kind = 'dirttown' }
  fs25     = @{ id = 'fs25'; name = 'Farming Simulator 25'; short = 'FS25'; nexus = 'farmingsimulator25'; steam = '2300320'; process = 'FarmingSimulator2025Game'; kind = 'fs'; modhub = 'fs2025' }
}
$script:Cur = $Games['dirttown']
$GameDomain = 'dirttown'
$SteamAppId = '5275590'
$LoaderNexusId = 87
$StartTime  = Get-Date

try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName Microsoft.VisualBasic
Add-Type -AssemblyName System.Web.Extensions
$Ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$Ser.MaxJsonLength = [int]::MaxValue
$Utf8 = New-Object System.Text.UTF8Encoding($false)
$Inv = [Globalization.CultureInfo]::InvariantCulture

# ------------------------------------------------------------------ basics
function Log([string]$m) {
  try {
    if ((Test-Path -LiteralPath $LogFile) -and (Get-Item -LiteralPath $LogFile).Length -gt 1MB) { Move-Item -LiteralPath $LogFile -Destination "$LogFile.old" -Force }
    [IO.File]::AppendAllText($LogFile, ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  ' + $m + "`r`n"), $Utf8)
  } catch {}
}

function ToJson($v) {
  if ($null -eq $v) { return 'null' }
  if ($v -is [string] -or $v -is [char]) { return $Ser.Serialize([string]$v) }
  if ($v -is [bool]) { if ($v) { return 'true' } else { return 'false' } }
  if ($v -is [datetime]) { return $Ser.Serialize($v.ToString('o')) }
  if ($v -is [int] -or $v -is [long] -or $v -is [double] -or $v -is [decimal] -or $v -is [single] -or $v -is [int16] -or $v -is [byte] -or $v -is [uint32] -or $v -is [uint64]) {
    $d = [double]$v
    if ([double]::IsNaN($d) -or [double]::IsInfinity($d)) { return 'null' }
    return $d.ToString('R', $Inv)
  }
  if ($v -is [System.Collections.IDictionary]) {
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($k in @($v.Keys)) { $parts.Add($Ser.Serialize([string]$k) + ':' + (ToJson $v[$k])) }
    return '{' + ($parts -join ',') + '}'
  }
  if ($v -is [System.Management.Automation.PSCustomObject]) {
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($p in $v.PSObject.Properties) { $parts.Add($Ser.Serialize([string]$p.Name) + ':' + (ToJson $p.Value)) }
    return '{' + ($parts -join ',') + '}'
  }
  if ($v -is [System.Collections.IEnumerable]) {
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($x in $v) { $parts.Add((ToJson $x)) }
    return '[' + ($parts -join ',') + ']'
  }
  return $Ser.Serialize([string]$v)
}

function FromJson([string]$t) { if (-not $t) { return $null }; return ,($Ser.DeserializeObject($t)) }

# value of key k in a dictionary, or $null (never unrolls arrays)
function G($d, [string]$k) {
  if ($null -ne $d -and ($d -is [hashtable] -or $d -is [System.Collections.Generic.Dictionary[string,object]]) -and $d.ContainsKey($k)) { return ,($d[$k]) }
  if ($d -is [System.Collections.IDictionary]) { foreach ($kk in $d.Keys) { if ($kk -eq $k) { return ,($d[$kk]) } } }
  return $null
}

function ToList($x) {
  $l = New-Object System.Collections.ArrayList
  if ($null -ne $x) {
    if ($x -is [string] -or $x -is [System.Collections.IDictionary]) { [void]$l.Add($x) }
    else { foreach ($i in $x) { [void]$l.Add($i) } }
  }
  return ,$l
}

function NewDict { return ,(New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)) }

function Load-JsonFile([string]$path) {
  if (Test-Path -LiteralPath $path) {
    try { $o = FromJson ([IO.File]::ReadAllText($path)); if ($o -is [System.Collections.IDictionary]) { return ,$o } }
    catch { Log "could not read $path : $($_.Exception.Message)" }
  }
  return ,(NewDict)
}

function Save-JsonFile([string]$path, $obj) {
  $tmp = "$path.tmp"
  [IO.File]::WriteAllText($tmp, (ToJson $obj), $Utf8)
  Move-Item -LiteralPath $tmp -Destination $path -Force
}

# ------------------------------------------------------------------ settings and state
$SettingsFile = Join-Path $DataDir 'settings.json'
$StateFile    = Join-Path $DataDir 'state.json'
$Settings = Load-JsonFile $SettingsFile
$defaults = @{ liveCheck = $true; shareCode = $true; game = 'dirttown'; fsFolder = ''; apiKey = ''; checkUpdates = $true; checkEvery = 60; autoInstallAll = $false; nxmHandler = $false; textSize = 100; gameFolder = ''; profileFolder = ''; downloadsFolder = '' }
foreach ($k in $defaults.Keys) { if (-not $Settings.ContainsKey($k)) { $Settings[$k] = $defaults[$k] } }

$State = Load-JsonFile $StateFile
foreach ($k in 'links', 'processed', 'profiles', 'dismissed') {
  $cur = G $State $k
  if (-not ($cur -is [System.Collections.IDictionary])) { $State[$k] = NewDict }
  else { $nd = NewDict; foreach ($kk in @($cur.Keys)) { $nd[$kk] = $cur[$kk] }; $State[$k] = $nd }
}
foreach ($k in 'pending', 'jobs', 'messages') { $State[$k] = ToList (G $State $k) }
if (-not $State.ContainsKey('lastUpdateCheck')) { $State['lastUpdateCheck'] = '' }
if (-not $State.ContainsKey('lastBuild')) { $State['lastBuild'] = '' }
if (-not $State.ContainsKey('firstRun')) { $State['firstRun'] = (Get-Date).ToString('o') }
$script:StateDirty = $true

function Save-State { try { Save-JsonFile $StateFile $State; $script:StateDirty = $false } catch { Log "save state: $($_.Exception.Message)" } }
function Save-Settings { try { Save-JsonFile $SettingsFile $Settings } catch { Log "save settings: $($_.Exception.Message)" } }

# ------------------------------------------------------------------ where things are
function Find-GameDir {
  $s = [string](G $Settings 'gameFolder')
  if ($s -and (Test-Path -LiteralPath (Join-Path $s 'dirttown.exe'))) { return $s }
  $p = Split-Path -Parent $Root
  if ($p -and (Test-Path -LiteralPath (Join-Path $p 'dirttown.exe'))) { return $p }
  $cands = New-Object System.Collections.ArrayList
  [void]$cands.Add((Join-Path ${env:ProgramFiles(x86)} 'Steam\steamapps\common\Dirt Town'))
  try {
    $steam = (Get-ItemProperty -Path 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction Stop).SteamPath
    if ($steam) {
      $steam = $steam -replace '/', '\'
      [void]$cands.Add((Join-Path $steam 'steamapps\common\Dirt Town'))
      $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
      if (Test-Path -LiteralPath $vdf) {
        foreach ($m in [regex]::Matches([IO.File]::ReadAllText($vdf), '"path"\s+"([^"]+)"')) {
          [void]$cands.Add((Join-Path ($m.Groups[1].Value -replace '\\\\', '\') 'steamapps\common\Dirt Town'))
        }
      }
    }
  } catch {}
  foreach ($c in $cands) { if (Test-Path -LiteralPath (Join-Path $c 'dirttown.exe')) { return $c } }
  return ''
}

function Find-ProfileDir {
  $s = [string](G $Settings 'profileFolder')
  if ($s -and (Test-Path -LiteralPath $s)) { return $s }
  $base = Join-Path $env:APPDATA 'Dirt Town'
  if (-not (Test-Path -LiteralPath $base)) { return '' }
  $best = ''; $bestT = [datetime]::MinValue
  foreach ($d in (Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue)) {
    if ($d.Name -notmatch '^\d+$') { continue }
    $t = $d.LastWriteTime
    $lg = Join-Path $d.FullName 'log'
    if (Test-Path -LiteralPath $lg) {
      $f = Get-ChildItem -LiteralPath $lg -Filter 'run.*.log' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
      if ($f) { $t = $f.LastWriteTime }
    }
    if ($t -gt $bestT) { $bestT = $t; $best = $d.FullName }
  }
  return $best
}

function Find-DownloadsDir {
  $s = [string](G $Settings 'downloadsFolder')
  if ($s -and (Test-Path -LiteralPath $s)) { return $s }
  try {
    $v = (Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -Name '{374DE290-123F-4565-9164-39C4925E467B}' -ErrorAction Stop).'{374DE290-123F-4565-9164-39C4925E467B}'
    if ($v) { $v = [Environment]::ExpandEnvironmentVariables($v); if (Test-Path -LiteralPath $v) { return $v } }
  } catch {}
  return (Join-Path $env:USERPROFILE 'Downloads')
}

function Refresh-Paths {
  $script:DlDir = Find-DownloadsDir
  $script:FsLog = ''; $script:FsOff = ''
  if ($script:Cur.kind -eq 'fs') {
    $root = Find-FsRoot
    $script:GameDir = $root; $script:ProfDir = ''; $script:ProfMods = ''; $script:ProfOff = ''; $script:ConfDir = ''
    $script:GameMods = Find-FsMods $root
    if ($script:GameMods) { $script:FsOff = Join-Path (Split-Path -Parent $script:GameMods) 'mods_disabled' }
    if ($root) { $script:FsLog = Join-Path $root 'log.txt' }
    return
  }
  $script:GameDir = Find-GameDir
  $script:ProfDir = Find-ProfileDir
  $script:DlDir   = Find-DownloadsDir
  $script:GameMods = if ($script:GameDir) { Join-Path $script:GameDir 'mods' } else { '' }
  $script:ProfMods = if ($script:ProfDir) { Join-Path $script:ProfDir 'mods' } else { '' }
  $script:ProfOff  = if ($script:ProfDir) { Join-Path $script:ProfDir 'mods_off' } else { '' }
  $script:ConfDir  = if ($script:GameDir) { Join-Path $script:GameDir 'mod_configs' } else { '' }
}

function Game-Running { return [bool](Get-Process -Name $script:Cur.process -ErrorAction SilentlyContinue) }

# ------------------------------------------------------------------ small parsers
function Parse-Toml([string]$text) {
  $r = @{}
  if (-not $text) { return $r }
  foreach ($line in ($text -split "`r?`n")) {
    $t = $line.Trim()
    if ($t.StartsWith('[')) { break }
    if ($t -match '^([A-Za-z0-9_\-]+)\s*=\s*(.+)$') {
      $k = $matches[1]; $val = $matches[2].Trim()
      if ($val -match '^"((?:[^"\\]|\\.)*)"') { $val = ($matches[1] -replace '\\"', '"') -replace '\\\\', '\' }
      elseif ($val -match "^'([^']*)'") { $val = $matches[1] }
      elseif ($val -match '^\[(.*)\]') { $inner = $matches[1]; $val = @([regex]::Matches($inner, '"([^"]*)"') | ForEach-Object { $_.Groups[1].Value }) }
      else { $val = ($val -replace '\s+#.*$', '').Trim() }
      $r[$k] = $val
    }
  }
  return $r
}

# "Cedar Creek 80 2.1 2026-12-07T12-52Z ONiS3SH8j", "Cab Screen-55-2-0-1796500000" -> name, id, version
function Parse-NexusName([string]$base) {
  # "<name> <id> <version> <time>": the id is the last number before the version (names can hold numbers too)
  if ($base -match '^(?<name>.+) (?<id>\d{1,7}) (?<ver>\S+) \d{4}-\d{2}-\d{2}T\d{2}-\d{2}Z') { return @{ name = ([string]$matches['name']).Trim(); id = [int]$matches['id']; version = [string]$matches['ver'] } }
  if ($base -match '^(?<name>.+?)[ -](?<id>\d+)[ -](?<ver>.+?)[ -](?<ts>\d{9,11}|\d{4}-\d{2}-\d{2}T\d{2}-\d{2}Z)') {
    $nm = [string]$matches['name']; $id = [int]$matches['id']; $ver = [string]$matches['ver']; $ts = [string]$matches['ts']
    if ($ts -match '^\d+$') { $ver = $ver -replace '-', '.' }
    return @{ name = $nm.Trim(); id = $id; version = $ver }
  }
  return $null
}

function Norm-Ver([string]$v) {
  if ($null -eq $v) { return '' }
  $v = $v.Trim().ToLowerInvariant()
  $v = $v -replace '^(version|ver\.?|v)\s*', ''
  return $v
}

# -1 a older than b, 0 same, 1 newer, $null when it cannot tell
function Compare-Ver([string]$a, [string]$b) {
  $na = Norm-Ver $a; $nb = Norm-Ver $b
  if (-not $na -or -not $nb) { return $null }
  if ($na -eq $nb) { return 0 }
  $pa = @([regex]::Matches($na, '\d+') | ForEach-Object { [long]$_.Value })
  $pb = @([regex]::Matches($nb, '\d+') | ForEach-Object { [long]$_.Value })
  if ($pa.Count -eq 0 -or $pb.Count -eq 0) { return $null }
  $n = [Math]::Max($pa.Count, $pb.Count)
  for ($i = 0; $i -lt $n; $i++) {
    $x = if ($i -lt $pa.Count) { $pa[$i] } else { 0 }
    $y = if ($i -lt $pb.Count) { $pb[$i] } else { 0 }
    if ($x -lt $y) { return -1 }
    if ($x -gt $y) { return 1 }
  }
  return $null
}

function Words([string]$s) {
  $s = ($s -creplace '([a-z])([A-Z])', '$1 $2').ToLowerInvariant()
  $set = @{}
  foreach ($w in ($s -split '[^a-z0-9]+')) { if ($w.Length -ge 2 -and $w -notin @('the', 'and', 'for', 'mod', 'mods', 'dirt', 'town', 'updated', 'with', 'of')) { $set[$w] = $true } }
  return $set
}

# "Cat D6 XE" -> d6xe, catd6 ... (so a mod called "Cat D6XE" still matches)
function Joined([string]$s) {
  $s = ($s -creplace '([a-z])([A-Z])', '$1 $2').ToLowerInvariant()
  $t = @($s -split '[^a-z0-9]+' | Where-Object { $_ })
  $set = @{}
  for ($i = 0; $i -lt $t.Count - 1; $i++) { $set[$t[$i] + $t[$i + 1]] = $true }
  return $set
}

function Safe-Name([string]$s) {
  $s = ($s -replace '[\\/:*?"<>|]', ' ').Trim().TrimEnd('.')
  $s = $s -replace '\s+', ' '
  if ($s.StartsWith('.') -or $s.StartsWith('_')) { $s = $s.TrimStart('.', '_') }
  if (-not $s) { $s = 'mod' }
  if ($s.Length -gt 60) { $s = $s.Substring(0, 60).Trim() }
  return $s
}

# ------------------------------------------------------------------ finding mods on disk
function Test-ModMarker([string]$dir) {
  if (Test-Path -LiteralPath (Join-Path $dir 'mod.toml')) { return $true }
  foreach ($s in 'override', 'sites', 'loader', 'official') { if (Test-Path -LiteralPath (Join-Path $dir $s) -PathType Container) { return $true } }
  $dll = Get-ChildItem -LiteralPath $dir -Filter '*.dll' -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'version.dll' } | Select-Object -First 1
  return [bool]$dll
}

function Find-ModDirs([string]$dir, [int]$depth = 0) {
  $out = New-Object System.Collections.ArrayList
  if (Test-ModMarker $dir) { [void]$out.Add($dir); return ,$out }
  if ($depth -ge 5) { return ,$out }
  foreach ($d in (Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue)) {
    if ($d.Name.StartsWith('.')) { continue }
    foreach ($x in (Find-ModDirs $d.FullName ($depth + 1))) { [void]$out.Add($x) }
  }
  return ,$out
}

function Read-ZipInfo([string]$zip) {
  $info = @{ dirs = (New-Object System.Collections.ArrayList); tomls = @{}; dll = $false; sites = $false; official = $false; readme = '' }
  $z = $null
  try {
    $z = [IO.Compression.ZipFile]::OpenRead($zip)
    $cands = @{}
    foreach ($e in $z.Entries) {
      $p = ($e.FullName -replace '\\', '/').TrimEnd('/')
      if (-not $p) { continue }
      $parts = $p.Split('/')
      $leaf = $parts[$parts.Length - 1]
      $parent = if ($parts.Length -gt 1) { ($parts[0..($parts.Length - 2)] -join '/') } else { '' }
      if ($e.FullName.EndsWith('/')) { $parent = $p; $leaf = '' }
      if ($leaf -ieq 'mod.toml') {
        $cands[$parent] = $true
        if (-not $info.tomls.ContainsKey($parent)) { $sr = New-Object IO.StreamReader($e.Open()); $info.tomls[$parent] = $sr.ReadToEnd(); $sr.Close() }
      } elseif ($leaf -like '*.dll' -and $leaf -ine 'version.dll') { $cands[$parent] = $true; $info.dll = $true }
      elseif ($leaf -like 'readme*' -and -not $info.readme) { $info.readme = $p }
      $segs = $parts.Length - 1; if ($leaf -eq '') { $segs = $parts.Length }
      for ($i = 0; $i -lt $segs; $i++) {
        $sg = $parts[$i].ToLowerInvariant()
        if ($sg -in @('override', 'sites', 'loader', 'official')) {
          $par = if ($i -gt 0) { ($parts[0..($i - 1)] -join '/') } else { '' }
          $cands[$par] = $true
          if ($sg -eq 'sites') { $info.sites = $true }
          if ($sg -eq 'official') { $info.official = $true }
        }
      }
    }
    $sorted = @($cands.Keys | Sort-Object { $_.Length })
    foreach ($c in $sorted) {
      $inside = $false
      foreach ($k in $info.dirs) { if ($k -eq '' -or $c.StartsWith($k + '/')) { $inside = $true; break } }
      if (-not $inside) { [void]$info.dirs.Add($c) }
    }
  } catch { Log "zip $zip : $($_.Exception.Message)" }
  finally { if ($z) { $z.Dispose() } }
  return $info
}

$script:SizeCache = @{}
function Get-DirSize([string]$path) {
  try {
    $it = Get-Item -LiteralPath $path
    if (-not $it.PSIsContainer) { return [long]$it.Length }
    $key = $path + '|' + $it.LastWriteTimeUtc.Ticks
    if ($script:SizeCache.ContainsKey($key)) { return $script:SizeCache[$key] }
    $sum = 0L
    foreach ($f in (Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue)) { $sum += $f.Length }
    $script:SizeCache[$key] = $sum
    return $sum
  } catch { return 0L }
}

# ------------------------------------------------------------------ the loader's log and the game's log
$script:LoaderLogCache = $null
# The game's own version, from dirttown.exe ("0.2.0-8bc760ee0dcf"). The loader's log only changes when the game
# starts with it, so after a Dirt Town update it still names the old build: this one is right at once.
$script:ExeBuild = @{ time = [datetime]::MinValue; version = ''; build = '' }
function Get-ExeBuild {
  $exe = if ($script:GameDir) { Join-Path $script:GameDir 'dirttown.exe' } else { '' }
  if (-not $exe -or -not (Test-Path -LiteralPath $exe)) { return @{ time = [datetime]::MinValue; version = ''; build = '' } }
  $t = (Get-Item -LiteralPath $exe).LastWriteTime
  if ($script:ExeBuild.time -ne $t) {
    $v = ''; $b = ''
    try { $pv = [string]([Diagnostics.FileVersionInfo]::GetVersionInfo($exe)).ProductVersion; if ($pv -match '^(\d+(?:\.\d+)+)[-+ ]([0-9a-f]{7,})') { $v = $matches[1]; $b = $matches[2] } } catch {}
    $script:ExeBuild = @{ time = $t; version = $v; build = $b }
  }
  return $script:ExeBuild
}

# the loader log's game version replaced by the exe's; logBuild keeps what the log said, stale = the game changed since
function Add-ExeBuild($r) {
  if (-not $r.ContainsKey('logBuild')) { $r['logBuild'] = [string]$r.build; $r['logGameVersion'] = [string]$r.gameVersion }
  $x = Get-ExeBuild
  if ($x.build) { $r.build = $x.build; $r.gameVersion = $x.version } else { $r.build = $r['logBuild']; $r.gameVersion = $r['logGameVersion'] }
  $r['stale'] = [bool]($x.build -and $r['logBuild'] -and $x.build -ne $r['logBuild'])
  if (-not $r.ContainsKey('logSteamBuild')) { $r['logSteamBuild'] = [string]$r.steamBuild }
  $r.steamBuild = $r['logSteamBuild']
  if ($r['stale'] -or -not $r.steamBuild) {
    # Steam's build number from the app manifest (steamapps\appmanifest_<app>.acf, two folders up from the game)
    $r.steamBuild = ''
    try {
      $acf = Join-Path (Split-Path -Parent (Split-Path -Parent $script:GameDir)) "appmanifest_$SteamAppId.acf"
      if (Test-Path -LiteralPath $acf) { $mb = [regex]::Match([IO.File]::ReadAllText($acf), '"buildid"\s+"(\d+)"'); if ($mb.Success) { $r.steamBuild = $mb.Groups[1].Value } }
    } catch {}
  }
  return $r
}

function Get-LoaderLog {
  $path = if ($script:GameMods) { Join-Path $script:GameMods 'modloader.log' } else { '' }
  # no log yet (the game has not started with the loader since): the same fields, empty, or the scan of the mods fails
  if (-not $path -or -not (Test-Path -LiteralPath $path)) { return Add-ExeBuild @{ found = $false; time = $null; text = ''; version = ''; gameVersion = ''; build = ''; branch = ''; steamBuild = ''; byMod = @{}; loaded = @{}; code = @{}; failed = @{}; blocked = @{}; unsupported = $false; trial = @{}; format1 = @{}; notices = (New-Object System.Collections.ArrayList) } }
  $t = (Get-Item -LiteralPath $path).LastWriteTime
  if ($script:LoaderLogCache -and $script:LoaderLogCache.time -eq $t) { return (Add-ExeBuild $script:LoaderLogCache) }
  $text = ''
  try {
    $fs = New-Object IO.FileStream($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    $sr = New-Object IO.StreamReader($fs); $text = $sr.ReadToEnd(); $sr.Close()
  } catch { Log "read loader log: $($_.Exception.Message)" }
  $r = @{ found = $true; time = $t; text = $text; version = ''; gameVersion = ''; build = ''; branch = ''; steamBuild = ''; byMod = @{}; loaded = @{}; code = @{}; failed = @{}; blocked = @{}; unsupported = $false; trial = @{}; format1 = @{}; notices = (New-Object System.Collections.ArrayList) }
  $lines = $text -split "`r?`n"
  for ($i = 0; $i -lt $lines.Length; $i++) {
    $l = $lines[$i]
    if ($l -match '^Dirt Town Mod Loader (\S+)') { $r.version = $matches[1].TrimEnd(',') ; continue }
    if ($l -match '^game: Dirt Town (\S+) ([0-9a-f]{7,}), Steam branch (\S+), Steam build (\d+)') { $r.gameVersion = $matches[1]; $r.build = $matches[2]; $r.branch = $matches[3]; $r.steamBuild = $matches[4]; continue }
    if ($l -match '^ready (.+)$') { $r.loaded[$matches[1].Trim()] = $true; continue }                       # loader 4.x
    if ($l -match '^official: (\S+) is current') { $r.loaded[$matches[1]] = $true; continue }              # loader 4.x
    if ($l -match '(?i)does not know this game build|^Unsupported build') {
      $r.unsupported = $true
      if ($l -match ':\s*(.+)$') { foreach ($n in ($matches[1] -split '[,|]')) { $n = $n.Trim(' ', '-', '.'); if ($n -and $n.Length -lt 80) { $r.blocked[$n] = $true } } }
      $j = $i + 1; while ($j -lt $lines.Length -and $lines[$j] -match '^\s+-\s*(.+)$') { $r.blocked[$matches[1].Trim()] = $true; $j++ }
      continue
    }
    if ($l -match '^mod folder (.+)$') { $leaf = ($matches[1].TrimEnd('/', '\') -split '[\\/]')[-1]; $r.loaded[$leaf] = $true; continue }
    if ($l -match '^code mod loaded: (.+)$') { $pp = $matches[1] -split '[\\/]'; if ($pp.Length -ge 2) { $r.code[$pp[$pp.Length - 2]] = $true }; continue }
    if ($l -match '^code mod FAILED to load[^:]*: (.+)$') { $pp = $matches[1] -split '[\\/]'; if ($pp.Length -ge 2) { $r.failed[$pp[$pp.Length - 2]] = $l }; continue }
    if ($l -match '^mod (.+?): (.+)$') {
      $n = $matches[1]; $msg = $matches[2]
      $keys = @($n); if ($n -match '^(.+?) v?[0-9][0-9A-Za-z.\-]*$') { $keys += $matches[1] }
      foreach ($k in $keys) { if (-not $r.byMod.ContainsKey($k)) { $r.byMod[$k] = New-Object System.Collections.ArrayList }; [void]$r.byMod[$k].Add($msg) }
      continue
    }
    if ($l -match '^notice for the player: (.+)$') {
      $sb = New-Object System.Collections.ArrayList; [void]$sb.Add($matches[1])
      $j = $i + 1
      while ($j -lt $lines.Length) {
        $x = $lines[$j]
        if ($x -match '^[A-Za-z_][A-Za-z_ ]{0,20}: ' -or $x -match '^(mod|code mod|mods|kit|luau|read|notice) ') { break }
        [void]$sb.Add($x); $j++
      }
      [void]$r.notices.Add((($sb -join "`n").Trim()))
      $i = $j - 1
    }
  }
  $nf = Join-Path $script:GameMods 'modloader_notices.txt'
  if (Test-Path -LiteralPath $nf) {
    try {
      foreach ($nl in [IO.File]::ReadAllLines($nf)) {
        $parts = @($nl -split '\|' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if ($parts.Count -lt 2) { continue }
        $head = $parts[0]; $rest = @($parts[1..($parts.Count - 1)])
        if ($head -eq 'format2') {
          foreach ($x in $rest) { $nm = ($x -split ':')[0].Trim(); $r.format1[$nm] = $true }
          $txt = 'Machines not added, made for the older format of the game''s mods (wait for an update of these mods): ' + (($rest | ForEach-Object { ($_ -split ':')[0].Trim() }) -join ', ')
        } elseif ($head -like 'trial*') {
          foreach ($x in $rest) { $nm = ($x -replace '\s*\(.*$', '').Trim(); $r.trial[$nm] = $true }
          $txt = 'Made for another version of Dirt Town, loaded on trial: ' + ($rest -join ', ')
        } elseif ($head -eq 'stuck') { $txt = 'The loader could not finish moving or updating these (a file was in use: restart the game): ' + ($rest -join ', ') }
        elseif ($head -eq 'moved') { $txt = 'The loader moved these mods to their new place: ' + ($rest -join ', ') }
        else { $txt = $head + ': ' + ($rest -join ', ') }
        if (-not $r.notices.Contains($txt)) { [void]$r.notices.Add($txt) }
      }
    } catch {}
  }
  if ($r.unsupported) { [void]$r.notices.Insert(0, 'The mod loader does not know this Dirt Town build yet: code mods and file edits are off until a loader update (Nexus mod 87). Machines in the game''s own format still work.') }
  $script:LoaderLogCache = $r
  return (Add-ExeBuild $r)
}

$script:RunLogCache = $null
function Get-RunLog {
  $empty = @{ found = $false; loaded = @{}; other = @(); text = ''; time = $null; path = '' }
  if (-not $script:ProfDir) { return $empty }
  $lg = Join-Path $script:ProfDir 'log'
  $f = Get-ChildItem -LiteralPath $lg -Filter 'run.*.log' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
  if (-not $f) { return $empty }
  if ($script:RunLogCache -and $script:RunLogCache.path -eq $f.FullName -and $script:RunLogCache.time -eq $f.LastWriteTime) { return $script:RunLogCache }
  $text = ''
  try { $fs = New-Object IO.FileStream($f.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite); $sr = New-Object IO.StreamReader($fs); $text = $sr.ReadToEnd(); $sr.Close() } catch {}
  $r = @{ found = $true; time = $f.LastWriteTime; path = $f.FullName; text = $text; loaded = @{}; other = (New-Object System.Collections.ArrayList) }
  foreach ($l in ($text -split "`r?`n")) {
    if ($l -match "^mod: loaded '([^']+)' (\S+) from (.+)$") {
      $r.loaded[$matches[1]] = $matches[2]
      $leaf = ($matches[3].TrimEnd('/', '\') -split '[\\/]')[-1]; $r.loaded[$leaf] = $matches[2]
    } elseif ($l -match '^mod: (.+)$') { [void]$r.other.Add($matches[1]) }
  }
  $script:RunLogCache = $r
  return $r
}

function Get-TurnedOff {
  $set = @{}
  if (-not $script:GameMods) { return $set }
  $f = Join-Path $script:GameMods '.data\loader_turned_off.txt'
  if (Test-Path -LiteralPath $f) { foreach ($l in [IO.File]::ReadAllLines($f)) { $w = ($l -split '[\s|,;]')[0].Trim(); if ($w) { $set[$w] = $l } } }
  return $set
}

# ------------------------------------------------------------------ Nexus
$script:Catalog = $null; $script:CatalogTime = [datetime]::MinValue; $script:CatalogError = ''; $script:GqlVariant = -1
$CatalogFile = Join-Path $DataDir 'nexus_cache.json'   # replaced per game by Select-Game
$script:CatalogById = @{}

function Invoke-Http([string]$method, [string]$url, [string]$body, $headers, [int]$timeout = 20000, [string]$contentType = 'application/json', [string]$accept = 'application/json') {
  $req = [Net.HttpWebRequest]::Create($url)
  $req.Method = $method
  $req.UserAgent = "FreedomsModManager/$AppVersion (Dirt Town mod manager)"
  $req.Timeout = $timeout; $req.ReadWriteTimeout = $timeout
  $req.Accept = $accept
  $req.AutomaticDecompression = [Net.DecompressionMethods]::GZip -bor [Net.DecompressionMethods]::Deflate
  if ($headers) { foreach ($k in $headers.Keys) { $req.Headers[$k] = [string]$headers[$k] } }
  if ($body) {
    $b = $Utf8.GetBytes($body); $req.ContentType = $contentType; $req.ContentLength = $b.Length
    $s = $req.GetRequestStream(); $s.Write($b, 0, $b.Length); $s.Close()
  }
  try { $resp = $req.GetResponse() }
  catch {
    $ex = $_.Exception
    while ($ex -and -not ($ex -is [Net.WebException])) { $ex = $ex.InnerException }
    if ($ex -and $ex.Response) {
      $code = [int]$ex.Response.StatusCode
      $t = ''; try { $sr0 = New-Object IO.StreamReader($ex.Response.GetResponseStream()); $t = $sr0.ReadToEnd(); $sr0.Close() } catch {}
      if ($t.Length -gt 300) { $t = $t.Substring(0, 300) }
      throw "HTTP $code $t"
    }
    throw
  }
  $sr = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
  $txt = $sr.ReadToEnd(); $sr.Close(); $resp.Close()
  return $txt
}

function Nexus-Headers {
  $h = @{ 'Application-Name' = 'FreedomsModManager'; 'Application-Version' = $AppVersion }
  $k = [string](G $Settings 'apiKey'); if ($k) { $h['apikey'] = $k }
  return $h
}

function Norm-Node($n) {
  $author = [string](G $n 'author')
  if (-not $author) { $u = G $n 'uploader'; if ($u) { $author = [string](G $u 'name') } }
  $pic = [string](G $n 'pictureUrl'); $th = [string](G $n 'thumbnailUrl'); if (-not $th) { $th = $pic }
  $dl = G $n 'downloads'; $en = G $n 'endorsements'
  return @{
    id = [int](G $n 'modId'); name = [string](G $n 'name'); summary = [string](G $n 'summary'); version = [string](G $n 'version')
    author = $author; downloads = $(if ($null -ne $dl) { [long]$dl } else { 0 }); endorsements = $(if ($null -ne $en) { [long]$en } else { 0 })
    picture = $pic; thumb = $th; updated = [string](G $n 'updatedAt'); created = [string](G $n 'createdAt')
  }
}

function Fetch-GraphQL {
  $full = 'modId name summary version author uploader { name } downloads endorsements pictureUrl thumbnailUrl updatedAt createdAt'
  $mini = 'modId name summary version downloads endorsements pictureUrl updatedAt'
  $variants = @(
    @{ f = 'gameDomainName'; fields = $full; sort = $true },
    @{ f = 'gameDomain'; fields = $full; sort = $true },
    @{ f = 'gameDomainName'; fields = $mini; sort = $false },
    @{ f = 'gameDomain'; fields = $mini; sort = $false }
  )
  $order = 0..3
  if ($script:GqlVariant -ge 0) { $order = @($script:GqlVariant) + @(0..3 | Where-Object { $_ -ne $script:GqlVariant }) }
  $lastErr = ''
  foreach ($vi in $order) {
    $v = $variants[$vi]
    $sort = if ($v.sort) { 'sort: [{ endorsements: { direction: DESC } }], ' } else { '' }
    $q = 'query ($d: String!, $o: Int, $c: Int) { mods(filter: { ' + $v.f + ': [{ value: $d, op: EQUALS }] }, ' + $sort + 'offset: $o, count: $c) { totalCount nodes { ' + $v.fields + ' } } }'
    $all = New-Object System.Collections.ArrayList
    $ok = $true
    for ($page = 0; $page -lt 20; $page++) {
      $body = ToJson @{ query = $q; variables = @{ d = $GameDomain; o = $page * 50; c = 50 } }
      try { $res = FromJson (Invoke-Http 'POST' 'https://api.nexusmods.com/v2/graphql' $body (Nexus-Headers)) }
      catch { $lastErr = $_.Exception.Message; $ok = $false; break }
      $errs = G $res 'errors'
      if ($errs) { $lastErr = [string](G $errs[0] 'message'); $ok = $false; break }
      $mods = G (G $res 'data') 'mods'
      $nodes = G $mods 'nodes'
      if (-not $nodes) { break }
      foreach ($n in $nodes) { [void]$all.Add((Norm-Node $n)) }
      $total = [int](G $mods 'totalCount')
      if ($all.Count -ge $total -or @($nodes).Count -lt 50) { break }
    }
    if ($ok -and $all.Count -gt 0) { $script:GqlVariant = $vi; return ,$all }
    if ($ok -and $all.Count -eq 0) { $lastErr = 'Nexus returned no mods for Dirt Town' }
    Log "nexus graphql variant $vi : $lastErr"
  }
  throw $lastErr
}

function Fetch-V1Lists {
  $seen = @{}; $all = New-Object System.Collections.ArrayList
  foreach ($feed in 'latest_updated', 'latest_added', 'trending') {
    $arr = FromJson (Invoke-Http 'GET' "https://api.nexusmods.com/v1/games/$GameDomain/mods/$feed.json" $null (Nexus-Headers))
    foreach ($m in $arr) {
      $id = [int](G $m 'mod_id'); if ($seen.ContainsKey($id)) { continue }; $seen[$id] = $true
      [void]$all.Add((V1-Node $m))
    }
  }
  return ,$all
}

function V1-Node($m) {
  $up = G $m 'updated_timestamp'; $cr = G $m 'created_timestamp'
  $toIso = { param($ts) if ($ts) { ([DateTimeOffset]::FromUnixTimeSeconds([long]$ts)).UtcDateTime.ToString('o') } else { '' } }
  return @{ id = [int](G $m 'mod_id'); name = [string](G $m 'name'); summary = [string](G $m 'summary'); version = [string](G $m 'version'); author = [string](G $m 'author')
    downloads = [long](G $m 'mod_downloads'); endorsements = [long](G $m 'endorsement_count'); picture = [string](G $m 'picture_url'); thumb = [string](G $m 'picture_url')
    updated = (& $toIso $up); created = (& $toIso $cr) }
}

function Set-Catalog($list) {
  $script:Catalog = $list; $script:CatalogById = @{}
  foreach ($n in $list) { $script:CatalogById[[int]$n.id] = $n }
}

function Load-CatalogCache {
  if (Test-Path -LiteralPath $CatalogFile) {
    try {
      $o = FromJson ([IO.File]::ReadAllText($CatalogFile))
      $list = New-Object System.Collections.ArrayList
      foreach ($n in (G $o 'mods')) { $h = @{}; foreach ($k in $n.Keys) { $h[$k] = $n[$k] }; [void]$list.Add($h) }
      Set-Catalog $list
      $script:CatalogTime = [datetime]::Parse([string](G $o 'time'), $Inv).AddHours(-1)   # stale: refresh soon
    } catch { Log "nexus cache: $($_.Exception.Message)" }
  }
}

function Refresh-Catalog([bool]$force) {
  if (-not $force -and $script:Catalog -and ((Get-Date) - $script:CatalogTime).TotalMinutes -lt 30) { return }
  $list = $null; $err = ''
  try { $list = Fetch-GraphQL } catch { $err = $_.Exception.Message }
  if (-not $list -and [string](G $Settings 'apiKey')) { try { $list = Fetch-V1Lists; $err = '' } catch { $err = "$err / $($_.Exception.Message)" } }
  if ($list) {
    Set-Catalog $list; $script:CatalogTime = Get-Date; $script:CatalogError = ''
    try { Save-JsonFile $CatalogFile @{ time = (Get-Date).ToString('o'); mods = $list } } catch {}
    Log "nexus: $($list.Count) mods"
  } else {
    $script:CatalogError = "Could not reach Nexus Mods: $err"; $script:CatalogTime = Get-Date
    Log $script:CatalogError
  }
}

function Find-NexusMatch($entry) {
  if (-not $script:Catalog) { return $null }
  if ($entry.name -match '(?i)format ?2|\bprobe\b') { return $null }   # home-made conversions and tests
  $a = Words ($entry.name + ' ' + ($entry.mods -join ' '))
  if ($a.Count -eq 0) { return $null }
  $best = $null; $bestScore = 0
  foreach ($n in $script:Catalog) {
    $b = Words $n.name
    if ($b.Count -eq 0) { continue }
    $bx = Joined $n.name
    $inter = 0
    foreach ($w in $a.Keys) {
      if ($b.ContainsKey($w) -or $bx.ContainsKey($w)) { $inter++; continue }
      foreach ($w2 in $b.Keys) { if ($w.Length -ge 4 -and $w2.Length -ge 4 -and ($w.StartsWith($w2) -or $w2.StartsWith($w))) { $inter++; break } }
    }
    if ($inter -eq 0) { continue }
    $score = $inter / [Math]::Min($a.Count, $b.Count)
    $okHit = ($inter -ge 2) -or (($a.Count -eq 1 -or $b.Count -eq 1) -and $inter -ge 1 -and (@($a.Keys | Where-Object { $_.Length -ge 4 }).Count -ge 1))
    if ($okHit -and $score -ge 0.75 -and $score -gt $bestScore) { $best = $n; $bestScore = $score }
  }
  return $best
}

# ------------------------------------------------------------------ Steam Workshop (browse only)
# No Steam key needed: the Workshop's browse page gives the item ids of a page (and the authors' names),
# GetPublishedFileDetails gives the rest. Subscribing happens in Steam itself (one click on the item's page).
$script:WsCache = @{}
$WsSorts = @{ trend = 'trend'; subscribers = 'totaluniquesubscribers'; recent = 'mostrecent'; updated = 'lastupdated' }

function Clean-BBCode([string]$t) {
  if (-not $t) { return '' }
  $t = [regex]::Replace($t, '\[url=[^\]]*\](.*?)\[/url\]', '$1', 'IgnoreCase, Singleline')
  $t = [regex]::Replace($t, '\[img\].*?\[/img\]', '', 'IgnoreCase, Singleline')
  $t = [regex]::Replace($t, '\[/?[a-z0-9*]+(=[^\]]*)?\]', '', 'IgnoreCase')
  $t = [regex]::Replace($t, '[ \t]+', ' ')
  $t = [regex]::Replace($t, '(\r?\n\s*){3,}', "`n`n")
  return $t.Trim()
}

function From-Unix($s) { try { return ([DateTimeOffset]::FromUnixTimeSeconds([long]$s)).UtcDateTime.ToString('o') } catch { return '' } }

function Api-Workshop($q) {
  if ($script:Cur.kind -ne 'dirttown') { return @{ ok = $false; error = 'The Steam Workshop tab is for Dirt Town.'; items = @() } }
  $text = ([string](G $q 'q')).Trim()
  $sort = [string](G $q 'sort'); if (-not $WsSorts.ContainsKey($sort)) { $sort = 'trend' }
  $type = [string](G $q 'type'); if ($type -notin @('all', 'mods', 'sites', 'worlds')) { $type = 'all' }
  $page = 1; [void][int]::TryParse([string](G $q 'p'), [ref]$page); if ($page -lt 1) { $page = 1 }
  $bs = if ($text) { 'textsearch' } else { $WsSorts[$sort] }
  $url = "https://steamcommunity.com/workshop/browse/?appid=$SteamAppId&section=readytouseitems&days=-1&browsesort=$bs&actualsort=$bs&p=$page"
  if ($text) { $url += '&searchtext=' + [Uri]::EscapeDataString($text) }
  # Workshop tags: Vehicle mod, Map (sites), Savefile (worlds: saves published since the 20 December 2026 update)
  if ($type -eq 'mods') { $url += '&requiredtags%5B%5D=Vehicle+mod' } elseif ($type -eq 'sites') { $url += '&requiredtags%5B%5D=Map' } elseif ($type -eq 'worlds') { $url += '&requiredtags%5B%5D=Savefile' }

  $hit = $script:WsCache[$url]
  if ($hit -and (G $q 'refresh') -ne '1' -and ((Get-Date) - $hit.time).TotalMinutes -lt 10) { return $hit.result }

  try { $html = Invoke-Http 'GET' $url $null $null 20000 'application/json' 'text/html' }
  catch { Log "workshop browse: $($_.Exception.Message)"; return @{ ok = $false; error = "Could not reach the Steam Workshop: $($_.Exception.Message)"; items = @() } }
  $ids = New-Object System.Collections.ArrayList
  foreach ($m in [regex]::Matches($html, 'sharedfiles/filedetails/\?id=(\d+)')) { if (-not $ids.Contains($m.Groups[1].Value)) { [void]$ids.Add($m.Groups[1].Value) } }
  $pages = 0; $mp = [regex]::Match($html, 'total_pages\\?":(\d+)'); if ($mp.Success) { $pages = [int]$mp.Groups[1].Value }
  $total = 0; $mt = [regex]::Match($html, 'total_count\\?":(\d+)'); if ($mt.Success) { $total = [int]$mt.Groups[1].Value }
  $names = @{}
  # creator_player_link_details: {"public_data":{"steamid":"...", ... "persona_name":"..."}} (escaped inside the page's script)
  foreach ($m in [regex]::Matches($html, 'steamid\\?":\\?"(\d+)\\?"[\s\S]{0,700}?persona_name\\?":\\?"((?:[^"\\]|\\+u[0-9a-fA-F]{4})*)\\?"')) {
    $nm = $m.Groups[2].Value -replace '\\+u([0-9a-fA-F]{4})', '\u$1'
    try { $nm = [regex]::Unescape($nm) } catch {}
    if (-not $names.ContainsKey($m.Groups[1].Value)) { $names[$m.Groups[1].Value] = $nm }
  }

  $items = New-Object System.Collections.ArrayList
  if ($ids.Count) {
    $form = "itemcount=$($ids.Count)"
    for ($i = 0; $i -lt $ids.Count; $i++) { $form += "&publishedfileids%5B$i%5D=$($ids[$i])" }
    try { $res = FromJson (Invoke-Http 'POST' 'https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/' $form $null 20000 'application/x-www-form-urlencoded') }
    catch { Log "workshop details: $($_.Exception.Message)"; return @{ ok = $false; error = "Could not get the Workshop item details from Steam: $($_.Exception.Message)"; items = @() } }
    $byId = @{}
    $details = G (G $res 'response') 'publishedfiledetails'
    foreach ($d in $details) { $byId[[string](G $d 'publishedfileid')] = $d }
    foreach ($id in $ids) {
      $d = $byId[$id]; if (-not $d -or [int](G $d 'result') -ne 1) { continue }
      $tags = New-Object System.Collections.ArrayList
      $dtags = G $d 'tags'
      foreach ($t in $dtags) { $tv = [string](G $t 'tag'); if ($tv) { [void]$tags.Add($tv) } }
      $creator = [string](G $d 'creator')
      $desc = Clean-BBCode ([string](G $d 'description'))
      [void]$items.Add(@{
        id = $id; name = [string](G $d 'title'); author = $(if ($names.ContainsKey($creator)) { $names[$creator] } else { '' })
        subs = [long](G $d 'subscriptions'); favs = [long](G $d 'favorited'); size = [long](G $d 'file_size')
        created = (From-Unix (G $d 'time_created')); updated = (From-Unix (G $d 'time_updated'))
        thumb = [string](G $d 'preview_url'); tags = $tags
        kind = $(if ($tags -contains 'Vehicle mod') { 'mod' } elseif ($tags -contains 'Savefile') { 'world' } else { 'site' })
        summary = $(if ($desc.Length -gt 220) { $desc.Substring(0, 220).TrimEnd() + '...' } else { $desc })
        description = $(if ($desc.Length -gt 4000) { $desc.Substring(0, 4000) + '...' } else { $desc })
      })
    }
  }
  $result = @{ ok = $true; items = $items; page = $page; pages = $pages; total = $total; error = '' }
  $script:WsCache[$url] = @{ time = Get-Date; result = $result }
  if ($script:WsCache.Count -gt 60) { $script:WsCache = @{} }
  return $result
}

# ------------------------------------------------------------------ GIANTS ModHub (Farming Simulator 25)
# Reads the public ModHub pages on farming-simulator.com, one page per click (cached 10 minutes).
# Its robots.txt asks robots not to use the site search (searchMod=), so FREEDOM never does:
# the search box only filters the mods already loaded. Downloads come from GIANTS' own CDN.
$script:MhCache = @{}
$ModHubSite = 'https://www.farming-simulator.com'

function Get-ModHubHtml([string]$url, [bool]$force) {
  $hit = $script:MhCache[$url]
  if ($hit -and -not $force -and ((Get-Date) - $hit.time).TotalMinutes -lt 10) { return $hit.html }
  $html = Invoke-Http 'GET' $url $null $null 20000 'application/json' 'text/html'
  $script:MhCache[$url] = @{ time = Get-Date; html = $html }
  if ($script:MhCache.Count -gt 80) { $script:MhCache = @{} }
  return $html
}

function Html-Text([string]$s) {
  if (-not $s) { return '' }
  $s = [regex]::Replace($s, '<br\s*/?>', "`n", 'IgnoreCase')
  $s = [regex]::Replace($s, '<[^>]+>', '')
  $s = [Net.WebUtility]::HtmlDecode($s)
  $s = [regex]::Replace($s, '[ \t]+', ' ')
  $s = [regex]::Replace($s, ' ?\n ?', "`n")
  $s = [regex]::Replace($s, '\n{3,}', "`n`n")
  return $s.Trim()
}

function Api-ModHub($q) {
  $title = [string]$script:Cur['modhub']
  if (-not $title) { return @{ ok = $false; error = 'ModHub is for Farming Simulator 25.'; items = @() } }
  $filter = [string](G $q 'filter'); if ($filter -notmatch '^[A-Za-z0-9_]{1,40}$') { $filter = 'latest' }
  $page = 0; [void][int]::TryParse([string](G $q 'p'), [ref]$page); if ($page -lt 0) { $page = 0 }
  $url = "$ModHubSite/mods.php?title=$title&filter=$filter&page=$page"
  try { $html = Get-ModHubHtml $url ((G $q 'refresh') -eq '1') }
  catch { Log "modhub list: $($_.Exception.Message)"; return @{ ok = $false; error = "Could not reach ModHub: $($_.Exception.Message)"; items = @() } }
  $items = New-Object System.Collections.ArrayList
  foreach ($m in [regex]::Matches($html, '<div class="mod-item">([\s\S]*?)MORE INFO</a>')) {
    $b = $m.Groups[1].Value
    $id = [regex]::Match($b, 'mod_id=(\d+)').Groups[1].Value; if (-not $id) { continue }
    $full = ([regex]::Matches($b, 'class="icon-star"')).Count; $half = ([regex]::Matches($b, 'class="icon-star half"')).Count
    [void]$items.Add(@{
      id = $id
      name = (Html-Text ([regex]::Match($b, '<h4>([\s\S]*?)</h4>').Groups[1].Value))
      author = (Html-Text ([regex]::Match($b, 'By:\s*([^<]+)<').Groups[1].Value))
      thumb = [regex]::Match($b, '<img src="([^"]+)"').Groups[1].Value
      label = (Html-Text ([regex]::Match($b, 'mod-label[^"]*">([^<]+)<').Groups[1].Value)).TrimEnd('!')
      rating = ($full + 0.5 * $half)
      votes = (Html-Text ([regex]::Match($b, 'mod-item__rating-num">[^(]*\(([^)]*)\)').Groups[1].Value))
    })
  }
  $pages = 1
  foreach ($pm in [regex]::Matches($html, "filter=$filter&(?:amp;)?page=(\d+)")) { $n = [int]$pm.Groups[1].Value + 1; if ($n -gt $pages) { $pages = $n } }
  return @{ ok = $true; items = $items; page = $page; pages = $pages; filter = $filter; error = '' }
}

function Get-ModHubMod([string]$id, [bool]$force) {
  $title = [string]$script:Cur['modhub']
  $html = Get-ModHubHtml "$ModHubSite/mod.php?mod_id=$id&title=$title" $force
  $info = @{}
  foreach ($r in [regex]::Matches($html, '<div class="table-cell"><b>([^<]+)</b></div>\s*<div class="table-cell">([\s\S]*?)</div>')) { $info[$r.Groups[1].Value.Trim()] = Html-Text $r.Groups[2].Value }
  $desc = [regex]::Match($html, 'medium-12 large-8 columns">\s*<div class="top-line">([\s\S]*?)</div>').Groups[1].Value
  $dl = ''
  $box = [regex]::Match($html, 'download-box[\s\S]*?href="(https://cdn\d*\.giants-software\.com/modHub/storage/[^"]+\.zip)"')
  if ($box.Success) { $dl = $box.Groups[1].Value }
  $req = New-Object System.Collections.ArrayList
  $ri = $html.IndexOf('Required Mods:</h2>')
  if ($ri -ge 0) {
    $re = $html.IndexOf('<h2', $ri + 20); if ($re -lt 0) { $re = [Math]::Min($html.Length, $ri + 6000) }
    $blk = $html.Substring($ri, $re - $ri)
    foreach ($a in [regex]::Matches($blk, 'href="(https://cdn\d*\.giants-software\.com/modHub/storage/[^"]+\.zip)">([^<]+)</a>\s*(?:\(By:\s*([^)]*)\))?')) {
      $file = [IO.Path]::GetFileName($a.Groups[1].Value)
      [void]$req.Add(@{ url = $a.Groups[1].Value; name = (Html-Text $a.Groups[2].Value); author = (Html-Text $a.Groups[3].Value); file = $file; key = 'f:' + (Fs-Name $file) })
    }
  }
  $shots = New-Object System.Collections.ArrayList
  foreach ($s in [regex]::Matches($html, "https://cdn\d*\.giants-software\.com/modHub/storage/0*$id/screenshot\d+\.jpg")) { if (-not $shots.Contains($s.Value)) { [void]$shots.Add($s.Value) } }
  $file = [string]$info['Filename']; if (-not $file -and $dl) { $file = [IO.Path]::GetFileName($dl) }
  return @{
    id = $id; name = (Html-Text ([regex]::Match($html, '<h2 class="column title-label">([\s\S]*?)</h2>').Groups[1].Value))
    author = [string]$info['Author']; category = [string]$info['Category']; version = [string]$info['Version']
    size = [string]$info['Size']; released = [string]$info['Released']; platform = [string]$info['Platform']; manufacturer = [string]$info['Manufacturer']
    file = $file; key = $(if ($file) { 'f:' + (Fs-Name $file) } else { '' }); download = $dl
    description = (Html-Text $desc); required = $req; screenshots = $shots
    page = "$ModHubSite/mod.php?mod_id=$id&title=$title"
  }
}

function Api-ModHubMod($q) {
  if (-not [string]$script:Cur['modhub']) { return @{ ok = $false; error = 'ModHub is for Farming Simulator 25.' } }
  $id = [string](G $q 'id'); if ($id -notmatch '^\d{1,9}$') { throw 'No ModHub mod id.' }
  try { $m = Get-ModHubMod $id ((G $q 'refresh') -eq '1') }
  catch { Log "modhub mod $id : $($_.Exception.Message)"; return @{ ok = $false; error = "Could not reach ModHub: $($_.Exception.Message)" } }
  return @{ ok = $true; mod = $m }
}

function Api-ModHubInstall([string]$id, [bool]$withRequired) {
  if ($script:Cur.kind -ne 'fs' -or -not [string]$script:Cur['modhub']) { throw 'ModHub installs are for Farming Simulator 25.' }
  if ($id -notmatch '^\d{1,9}$') { throw 'No ModHub mod id.' }
  if (-not $script:GameMods) { throw 'The Farming Simulator 25 folder was not found (Documents\My Games\FarmingSimulator2025). Start the game once, or set it in Settings.' }
  if (-not $script:DlDir) { throw 'Your Downloads folder was not found: set it in Settings.' }
  $m = Get-ModHubMod $id $false
  if (-not $m.download -or $m.file -notmatch '^[A-Za-z0-9_.\-]+\.zip$') { throw "ModHub has no PC download for $($m.name) (it may be console-only)." }
  # GIANTS only serves the files to a web browser, so the download happens on the ModHub page itself (like Nexus manual
  # downloads): FREEDOM waits for the zip in the Downloads folder and installs it.
  $todo = New-Object System.Collections.ArrayList
  [void]$todo.Add(@{ name = $m.name; file = $m.file; version = $m.version; key = $m.key; id = $id })
  $have = @{}; foreach ($e in (Get-Mods $true)) { $have[$e.key] = $true }
  if ($withRequired) { foreach ($r in $m.required) { if (-not $have.ContainsKey($r.key) -and $r.file -match '^[A-Za-z0-9_.\-]+\.zip$') { [void]$todo.Add(@{ name = $r.name; file = $r.file; version = ''; key = $r.key; id = '' }) } } }
  if (-not $State.ContainsKey('modhub')) { $State['modhub'] = @{} }
  foreach ($t in $todo) {
    $base = [IO.Path]::GetFileNameWithoutExtension($t.file)
    for ($i = $State['pending'].Count - 1; $i -ge 0; $i--) {
      if ([string](G $State['pending'][$i] 'modhubFile') -ne $base) { continue }
      # pressed INSTALL again while waiting: the new wait replaces the old one in DOWNLOADS
      $oj = [string](G $State['pending'][$i] 'job')
      for ($k = $State['jobs'].Count - 1; $k -ge 0; $k--) { if ((G $State['jobs'][$k] 'id') -eq $oj -and (G $State['jobs'][$k] 'state') -eq 'waiting') { $State['jobs'].RemoveAt($k) } }
      $State['pending'].RemoveAt($i)
    }
    $job = New-Job $t.name "Waiting for $($t.file): press DOWNLOAD on the ModHub page" 'waiting'; $job['modhub'] = $t.id
    [void]$State['pending'].Add(@{ id = 0; modhubFile = $base; modhubId = $t.id; modhubVersion = $t.version; since = (Get-Date).ToString('o'); job = $job['id']; game = $script:Cur.id })
    if ($t.id) { $State['modhub'][$t.key] = @{ id = $t.id; version = $t.version; file = $t.file; time = (Get-Date).ToString('o') } }
  }
  $script:StateDirty = $true
  Start-Process $m.page
  $more = ''; if ($todo.Count -gt 1) { $more = " It also needs $($todo.Count - 1) more mod(s): download those from the Required Mods list on the same page." }
  return @{ ok = $true; opened = $true; message = "Opened $($m.name) on ModHub. Press DOWNLOAD there: FREEDOM installs it by itself when the download finishes.$more" }
}

# a zip from ModHub that FREEDOM is waiting for: "FS25_Name.zip", or "FS25_Name (1).zip" when the browser renamed it
function Find-ModHubPending($f) {
  foreach ($p in $State['pending']) {
    $b = [string](G $p 'modhubFile'); if (-not $b) { continue }
    $pg = [string](G $p 'game'); if ($pg -and $pg -ne $script:Cur.id) { continue }
    if ($f.Extension -ine '.zip') { continue }
    if ($f.BaseName -ne $b -and $f.BaseName -notmatch ('^' + [regex]::Escape($b) + ' ?\(\d+\)$')) { continue }
    if ($f.LastWriteTime -le [datetime]::Parse([string](G $p 'since'), $Inv).AddMinutes(-1)) { continue }
    return $p
  }
  return $null
}

# ------------------------------------------------------------------ the installed mods
$script:Mods = $null; $script:ScanKey = ''; $script:ScanTime = [datetime]::MinValue

function New-Entry([string]$key, [string]$where, [string]$path, [string]$folder) {
  return @{ key = $key; where = $where; path = $path; folder = $folder; name = $folder; enabled = $true; zip = $false; core = $false
    mods = (New-Object System.Collections.ArrayList); version = ''; author = ''; description = ''; needsLoader = ''; tags = (New-Object System.Collections.ArrayList)
    size = 0L; nexusId = 0; nexusVersion = ''; linked = $false; status = 'unknown'; statusText = ''; nexus = ''; nexusText = ''; match = $null
    configs = (New-Object System.Collections.ArrayList); readme = ''; mtime = '' ; game = @() }
}

function Add-Tag($e, [string]$t) { if (-not $e.tags.Contains($t)) { [void]$e.tags.Add($t) } }

function Add-NexusInfo($list) {
  foreach ($e in $list) {
    $lk = G $State['links'] $e.key
    if ($lk) {
      $lid = [int](G $lk 'id')
      if ($lid -gt 0 -and $script:CatalogById.Count -and -not $script:CatalogById.ContainsKey($lid)) {
        # versions before 1.8.6 could read the wrong number from the file name: read it again
        $px = Parse-NexusName ([IO.Path]::GetFileNameWithoutExtension([string](G $lk 'file')))
        if ($px -and $px.id -ne $lid -and $script:CatalogById.ContainsKey([int]$px.id)) { $lid = [int]$px.id; $lk['id'] = $lid; $lk['version'] = $px.version; $script:StateDirty = $true }
      }
      if ($lid -gt 0) { $e.nexusId = $lid; $e.linked = $true; $v = [string](G $lk 'version'); if ($v) { $e.nexusVersion = $v } }
      elseif ($lid -lt 0) { $e.nexusId = 0 }   # the player said: not this one
    } elseif ($e.nexusId -gt 0) { $e.linked = $true }
    if ($e.core) { $e.linked = $true }
    if ($e.where -eq 'workshop') { $e.nexus = 'workshop'; $e.nexusText = 'Steam Workshop'; continue }
    if ($e['modhubId'] -and $e.nexusId -le 0) { $e.nexus = 'modhub'; $e.nexusText = 'GIANTS ModHub'; continue }
    $cat = if ($e.nexusId -gt 0) { $script:CatalogById[[int]$e.nexusId] } else { $null }
    if ($e.nexusId -gt 0) {
      if ($cat) {
        $have = if ($e.nexusVersion) { $e.nexusVersion } else { $e.version }
        $cmp = Compare-Ver $have $cat.version
        if ($cmp -eq -1) { $e.nexus = 'update'; $e.nexusText = "Update: $($cat.version)" }
        elseif ($cmp -eq 0 -or $cmp -eq 1) { $e.nexus = 'ok'; $e.nexusText = 'Up to date' }
        else { $e.nexus = 'linked'; $e.nexusText = "Nexus has $($cat.version)" }
      } else { $e.nexus = 'linked'; $e.nexusText = 'On Nexus' }
    } else {
      $e.nexus = 'none'; $e.nexusText = 'Not from Nexus'
      $lk2 = G $State['links'] $e.key
      if (-not ($lk2 -and [int](G $lk2 'id') -lt 0)) {
        $m = Find-NexusMatch $e
        if ($m) { $e.match = @{ id = $m.id; name = $m.name; author = $m.author } }
      }
    }
  }
}

function Get-Requires([string]$text) {
  $out = New-Object System.Collections.ArrayList
  foreach ($m in [regex]::Matches($text, '(?ms)^\s*\[\[requires\]\](.*?)(?=^\s*\[|\z)')) {
    $blk = $m.Groups[1].Value
    $v = [regex]::Match($blk, '(?m)^\s*(id|mod|name)\s*=\s*"([^"]+)"')
    if ($v.Success) { [void]$out.Add($v.Groups[2].Value) }
  }
  foreach ($m in [regex]::Matches($text, '(?m)^\s*requires\s*=\s*\[(.*?)\]')) { foreach ($q in [regex]::Matches($m.Groups[1].Value, '"([^"]+)"')) { [void]$out.Add($q.Groups[1].Value) } }
  return ,$out
}

function Find-WorkshopDir {
  $cands = New-Object System.Collections.ArrayList
  if ($script:GameDir) { [void]$cands.Add((Join-Path (Split-Path -Parent (Split-Path -Parent $script:GameDir)) "workshop\content\$SteamAppId")) }
  try {
    $steam = ((Get-ItemProperty -Path 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction Stop).SteamPath) -replace '/', '\'
    [void]$cands.Add((Join-Path $steam "steamapps\workshop\content\$SteamAppId"))
    $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) { foreach ($m in [regex]::Matches([IO.File]::ReadAllText($vdf), '"path"\s+"([^"]+)"')) { [void]$cands.Add((Join-Path ($m.Groups[1].Value -replace '\\\\', '\') "steamapps\workshop\content\$SteamAppId")) } }
  } catch {}
  foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
  return ''
}

function Read-Head([string]$file, [int]$max = 4096) {
  # the first bytes of a file (Workshop sites can be 16 MB: only the top is needed)
  try {
    $fs = New-Object IO.FileStream($file, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try { $buf = New-Object byte[] ([Math]::Min($max, [int]$fs.Length)); [void]$fs.Read($buf, 0, $buf.Length); return [Text.Encoding]::UTF8.GetString($buf) } finally { $fs.Close() }
  } catch { return '' }
}

function Get-WorkshopItemId([string]$dir) {
  # workshop.toml of a published mod: item = <Steam Workshop id>
  $wt = Join-Path $dir 'workshop.toml'
  if (Test-Path -LiteralPath $wt) {
    $m = [regex]::Match((Read-Head $wt), '(?m)^\s*item\s*=\s*"?(\d+)"?')
    if ($m.Success) { return $m.Groups[1].Value }
  }
  # a Workshop mod put in place from a friend's pack (FREEDOM writes .fmm-workshop with its id)
  $fw = Join-Path $dir '.fmm-workshop'
  if (Test-Path -LiteralPath $fw) { $t = (Read-Head $fw 64).Trim(); if ($t -match '^\d+$') { return $t } }
  return ''
}

# files that differ between two copies of the same mod without the mod being different
$script:NoiseFiles = @('installed.stamp', '.modloader', '.fmm-workshop')

# a profile mod the Dirt Town Mod Loader made from a loader mod's official\ folder (it writes .modloader in it).
# Returns the loader mod's folder name in <game>\mods, '' when it can not be read, $null when it is no such copy.
function Get-LoaderSource([string]$dir) {
  $f = Join-Path $dir '.modloader'
  if (-not (Test-Path -LiteralPath $f)) { return $null }
  $first = @((Read-Head $f 2048) -split "`n")[0]
  $m = [regex]::Match($first, '(?i)[/\\]mods[/\\]([^/\\]+)[/\\]')
  if ($m.Success) { return $m.Groups[1].Value } else { return '' }
}

# Since the December 13 update (build 25c710534b58) the game copies each Workshop item into the profile:
#   mods  -> <profile>\workshop-mods\<item>\  (plus installed.stamp), loaded from there
#   sites -> <profile>\workshop\<item>\       (workshop.toml + <site>.toml, no mod.toml)
# Steam's own download stays in steamapps\workshop\content\<app>\<item>\. All of these belong to the game: read only.
function Get-WorkshopMods {
  $out = New-Object System.Collections.ArrayList
  if ($script:Cur.kind -ne 'dirttown') { return ,$out }
  $wd = Find-WorkshopDir
  $script:WorkshopDir = $wd
  $wm = if ($script:ProfDir) { Join-Path $script:ProfDir 'workshop-mods' } else { '' }
  $ws = if ($script:ProfDir) { Join-Path $script:ProfDir 'workshop' } else { '' }
  $rlog = Get-RunLog
  $ids = [ordered]@{}
  foreach ($root in @($wd, $wm, $ws)) {
    if (-not $root -or -not (Test-Path -LiteralPath $root)) { continue }
    foreach ($d in (Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) { if ($d.Name -match '^\d+$') { $ids[$d.Name] = $true } }
  }
  foreach ($id in $ids.Keys) {
    $steamCopy = if ($wd) { Join-Path $wd $id } else { '' }; if ($steamCopy -and -not (Test-Path -LiteralPath $steamCopy)) { $steamCopy = '' }
    $gameCopy  = if ($wm) { Join-Path $wm $id } else { '' };  if ($gameCopy -and -not (Test-Path -LiteralPath $gameCopy)) { $gameCopy = '' }
    $siteCopy  = if ($ws) { Join-Path $ws $id } else { '' };  if ($siteCopy -and -not (Test-Path -LiteralPath $siteCopy)) { $siteCopy = '' }

    # a mod: mod.toml in the game's copy or in Steam's download
    $tf = ''
    foreach ($c in @($gameCopy, $steamCopy)) { if ($c -and (Test-Path -LiteralPath (Join-Path $c 'mod.toml'))) { $tf = Join-Path $c 'mod.toml'; break } }
    if ($tf) {
      $path = Split-Path -Parent $tf
      $ttext = [IO.File]::ReadAllText($tf); $t = Parse-Toml $ttext
      $e = New-Entry ('w:' + $id) 'workshop' $path $id
      $e['modId'] = $(if ($t['id']) { [string]$t['id'] } else { $id }); $e['requires'] = @(Get-Requires $ttext)
      $e.name = $(if ($t['name']) { [string]$t['name'] } else { "Workshop item $id" })
      if ($t['version']) { $e.version = [string]$t['version'] }
      if ($t['author']) { $e.author = [string]$t['author'] }
      if ($t['description']) { $e.description = [string]$t['description'] }
      [void]$e.mods.Add($e['modId'])
      Add-Tag $e 'STEAM WORKSHOP'; Add-Tag $e 'OFFICIAL FORMAT'
      if (Get-ChildItem -LiteralPath $path -Filter '*.luau' -File -ErrorAction SilentlyContinue | Select-Object -First 1) { Add-Tag $e 'SCRIPTS' }
      $e.size = Get-DirSize $path
      $e.mtime = (Get-Item -LiteralPath $path).LastWriteTime.ToString('o')
      $steamVer = ''
      if ($steamCopy -and $gameCopy -and (Test-Path -LiteralPath (Join-Path $steamCopy 'mod.toml'))) { $steamVer = [string](Parse-Toml (Read-Head (Join-Path $steamCopy 'mod.toml')))['version'] }
      $mid = [string]$e['modId']
      if (-not $steamCopy) { $e.status = 'warn'; $e.statusText = 'no longer subscribed on Steam: this is the game''s leftover copy' }
      elseif (-not $gameCopy) { $e.status = 'new'; $e.statusText = 'subscribed: the game copies it in at its next start' }
      elseif ($steamVer -and $steamVer -ne $e.version) { $e.status = 'new'; $e.statusText = "updated on Steam ($steamVer): the game copies the new version at its next start" }
      elseif ($rlog.loaded.ContainsKey($mid) -or $rlog.loaded.ContainsKey($id)) { $e.status = 'ok'; $e.statusText = 'loaded (from the Steam Workshop)' }
      else {
        $why = @($rlog.other | Where-Object { $_ -like "*'$mid'*" -or $_ -like "*$id*" }) | Select-Object -First 1
        if ($why) { $e.status = 'error'; $e.statusText = 'not loaded: ' + $why }
        elseif ($rlog.found) { $e.status = 'unknown'; $e.statusText = 'not seen at the last game start' }
        else { $e.status = 'unknown'; $e.statusText = 'the game has not started yet' }
      }
      $e['workshopId'] = $id; $e['workshopItem'] = $id
      $e['steamCopy'] = $steamCopy; $e['gameCopy'] = $gameCopy
      [void]$out.Add($e)
      continue
    }

    # a site: workshop.toml and <site>.toml, no mod.toml
    $sd = if ($siteCopy) { $siteCopy } else { $steamCopy }
    if (-not $sd -or -not (Test-Path -LiteralPath (Join-Path $sd 'workshop.toml'))) { continue }
    $st = Get-ChildItem -LiteralPath $sd -Filter '*.toml' -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'workshop.toml' } | Select-Object -First 1
    $e = New-Entry ('w:' + $id) 'workshop' $sd $id
    $e['site'] = $true; $e['workshopId'] = $id; $e['workshopItem'] = $id
    $head = if ($st) { Parse-Toml (Read-Head $st.FullName) } else { @{} }
    $e.name = $(if ($head['name']) { [string]$head['name'] } elseif ($st) { $st.BaseName } else { "Workshop site $id" })
    $au = Parse-Toml (Read-Head (Join-Path $sd 'workshop.toml')); if ($au['author']) { $e.author = [string]$au['author'] }
    Add-Tag $e 'STEAM WORKSHOP'; Add-Tag $e 'SITE'
    $e.size = Get-DirSize $sd
    $e.mtime = (Get-Item -LiteralPath $sd).LastWriteTime.ToString('o')
    if (-not $steamCopy) { $e.status = 'warn'; $e.statusText = 'site no longer subscribed on Steam: this is the game''s leftover copy' }
    elseif (-not $siteCopy) { $e.status = 'new'; $e.statusText = 'site subscribed: the game copies it in at its next start' }
    else { $e.status = 'ok'; $e.statusText = 'a site: pick it in the game''s sites list' }
    [void]$out.Add($e)
  }
  return ,$out
}

function Scan-Mods {
  $list = New-Object System.Collections.ArrayList
  $llog = Get-LoaderLog
  $rlog = Get-RunLog
  $off = Get-TurnedOff

  # the loader itself
  $core = New-Entry 'core:loader' 'core' $script:GameDir 'Dirt Town Mod Loader'
  $core.core = $true; $core.name = 'Dirt Town Mod Loader'
  $dll = if ($script:GameDir) { Join-Path $script:GameDir 'version.dll' } else { '' }
  if ($dll -and (Test-Path -LiteralPath $dll)) {
    $fv = [Diagnostics.FileVersionInfo]::GetVersionInfo($dll)
    $core.version = if ($llog.version) { $llog.version } else { [string]$fv.ProductVersion }
    $core.status = 'ok'; $core.statusText = if ($llog.found) { 'on (version.dll next to dirttown.exe)' } else { 'installed, the game has not started with it yet' }
    if ($llog.stale) { $core.status = 'warn'; $core.statusText = "Dirt Town updated to build $($llog.build) since the loader last ran (on $($llog.logBuild)). Start the game once: the loader then says what still loads. Mods that change game files may need a loader update (Nexus mod 87)." }
  } else { $core.status = 'error'; $core.statusText = 'not installed: mods made for it will not load' }
  $core.nexusId = $LoaderNexusId; $core.description = 'Loads the mods in the game''s mods folder. FREEDOM Mod Manager works with it and never changes the game''s files.'
  [void]$list.Add($core)

  # game folder: mods\<folder> and mods\<name>.zip ("_" in front = switched off)
  if ($script:GameMods -and (Test-Path -LiteralPath $script:GameMods)) {
    foreach ($it in (Get-ChildItem -LiteralPath $script:GameMods -Force -ErrorAction SilentlyContinue)) {
      if ($it.Name.StartsWith('.')) { continue }
      if (-not $it.PSIsContainer -and $it.Extension -ne '.zip') { continue }
      $enabled = -not $it.Name.StartsWith('_')
      $clean = $it.Name.TrimStart('_')
      $e = New-Entry ('g:' + $clean) 'game' $it.FullName $clean
      $e.enabled = $enabled; $e.zip = -not $it.PSIsContainer; $e.mtime = $it.LastWriteTime.ToString('o')
      $tomls = @{}
      $offNames = New-Object System.Collections.ArrayList
      if ($e.zip) {
        $zi = Read-ZipInfo $it.FullName
        foreach ($d in $zi.dirs) { $nm = if ($d -eq '') { [IO.Path]::GetFileNameWithoutExtension($clean) } else { ($d -split '/')[-1] }; [void]$e.mods.Add($nm); if ($zi.tomls.ContainsKey($d)) { $tomls[$nm] = $zi.tomls[$d] } }
        if ($zi.dll) { Add-Tag $e 'CODE' }
        if ($zi.sites) { Add-Tag $e 'MAP' }
        if ($zi.official) { Add-Tag $e 'MACHINES' }
        $base = [IO.Path]::GetFileNameWithoutExtension($clean)
      } else {
        foreach ($d in (Find-ModDirs $it.FullName)) {
          $nm = Split-Path -Leaf $d
          [void]$e.mods.Add($nm)
          $tf = Join-Path $d 'mod.toml'
          if (Test-Path -LiteralPath $tf) { try { $tomls[$nm] = [IO.File]::ReadAllText($tf) } catch {} }
          if (Get-ChildItem -LiteralPath $d -Filter '*.dll' -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'version.dll' } | Select-Object -First 1) { Add-Tag $e 'CODE' }
          if (Test-Path -LiteralPath (Join-Path $d 'sites')) { Add-Tag $e 'MAP' }
          if (Test-Path -LiteralPath (Join-Path $d 'official')) { Add-Tag $e 'MACHINES'; foreach ($od in (Get-ChildItem -LiteralPath (Join-Path $d 'official') -Directory -ErrorAction SilentlyContinue)) { [void]$offNames.Add($od.Name); foreach ($od2 in (Get-ChildItem -LiteralPath $od.FullName -Directory -ErrorAction SilentlyContinue)) { [void]$offNames.Add($od2.Name) } } }
          if (-not $e.readme) { $rm = Get-ChildItem -LiteralPath $d -Filter 'README*' -File -ErrorAction SilentlyContinue | Select-Object -First 1; if ($rm) { $e.readme = $rm.FullName } }
        }
        if (-not $e.readme) { $rm = Get-ChildItem -LiteralPath $it.FullName -Filter 'README*' -File -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 1; if ($rm) { $e.readme = $rm.FullName } }
        $base = $clean
      }
      if ($e.mods.Count -eq 0) { continue }   # not a mod (empty or something else)
      $first = $null
      foreach ($nm in $e.mods) { if ($tomls.ContainsKey($nm)) { $first = Parse-Toml $tomls[$nm]; break } }
      $nx = Parse-NexusName $base
      if ($first) {
        if ($first['version']) { $e.version = [string]$first['version'] }
        if ($first['author']) { $e.author = [string]$first['author'] }
        if ($first['description']) { $e.description = [string]$first['description'] }
        if ($first['loader']) { $e.needsLoader = [string]$first['loader'] }
        if ($first['game']) { $e.game = @($first['game']) }
        foreach ($nm in $e.mods) { if ($tomls.ContainsKey($nm) -and $tomls[$nm] -match '\[\[catalog\]\]') { Add-Tag $e 'MACHINES' } }
      }
      if ($e.mods.Count -gt 1 -and $nx) { $e.name = $nx.name }
      elseif ($first -and $first['name']) { $e.name = [string]$first['name'] }
      elseif ($nx) { $e.name = $nx.name }
      if ($nx) { $e.nexusId = $nx.id; $e.nexusVersion = $nx.version; if (-not $e.version) { $e.version = $nx.version } }
      if ($tomls.Count -gt 0 -and -not $e.tags.Contains('CODE')) { Add-Tag $e 'GAME FILES' }
      $e.size = Get-DirSize $it.FullName

      # how it went at the last game start
      $lines = New-Object System.Collections.ArrayList
      foreach ($nm in @($e.mods) + @($e.name)) { if ($nm -and $llog.byMod.ContainsKey($nm)) { foreach ($x in $llog.byMod[$nm]) { [void]$lines.Add($x) } } }
      foreach ($nm in $e.mods) { if ($llog.format1.ContainsKey($nm)) { [void]$lines.Add('not copied (older format)') }; if ($llog.trial.ContainsKey($nm)) { [void]$lines.Add('loaded on trial') } }
      $blocked = $llog.unsupported -and (@($e.mods | Where-Object { $llog.blocked.ContainsKey($_) }).Count -gt 0 -or $llog.blocked.ContainsKey($e.name) -or ($e.tags.Contains('CODE') -and $llog.blocked.Count -eq 0))
      $failed = @($e.mods | Where-Object { $llog.failed.ContainsKey($_) })
      $turned = @($e.mods | Where-Object { $off.ContainsKey($_) })
      $notLoaded = @($lines | Where-Object { $_ -match 'not loaded' })
      $wasLoaded = @(@($e.mods) + @($offNames) | Where-Object { $llog.loaded.ContainsKey($_) }).Count -gt 0
      $code = @($e.mods | Where-Object { $llog.code.ContainsKey($_) }).Count -gt 0
      $newer = $llog.found -and $it.LastWriteTime -gt $llog.time
      if (-not $enabled) { $e.status = 'off'; $e.statusText = 'switched off' }
      elseif ($blocked) { $e.status = 'error'; $e.statusText = 'off until the mod loader supports this Dirt Town build (look for a loader update, Nexus mod 87)' }
      elseif ($failed.Count) { $e.status = 'error'; $e.statusText = 'its code did not load: ' + ($llog.failed[$failed[0]] -replace '^code mod ', '') }
      elseif ($turned.Count) { $e.status = 'error'; $e.statusText = 'turned off by the loader after the game stopped with it (a new version gets another try)' }
      elseif ($notLoaded.Count -and -not $newer) { $e.status = 'error'; $e.statusText = 'not loaded: ' + $notLoaded[0] }
      elseif (@($lines | Where-Object { $_ -match 'not copied' }).Count -and -not $newer) { $e.status = 'warn'; $e.statusText = 'its machines are not added: they are made for the older format of the game''s mods (wait for an update of the mod)' }
      elseif (@($lines | Where-Object { $_ -match 'on trial' }).Count -and -not $newer) { $e.status = 'warn'; $e.statusText = 'made for another version of Dirt Town: loaded on trial' }
      elseif ($newer) { $e.status = 'new'; $e.statusText = 'loads at the next game start' }
      elseif ($code) { $e.status = 'ok'; $e.statusText = 'loaded (code)' }
      elseif ($wasLoaded) { $e.status = 'ok'; $e.statusText = 'loaded' }
      elseif (-not $llog.found) { $e.status = 'unknown'; $e.statusText = 'the game has not started with the loader yet' }
      else { $e.status = 'unknown'; $e.statusText = 'not seen at the last game start' }
      if ($llog.stale -and $enabled -and $e.status -ne 'new') { $e.status = 'unknown'; $e.statusText = 'Dirt Town updated since the last game start: start the game to see if this still loads' }
      if (-not $e.zip -and (Test-Path -LiteralPath (Join-Path $it.FullName 'installed.stamp'))) {
        $e.status = 'warn'; $e.statusText = 'a Steam Workshop mod in the mod loader''s folder, where the game does not load it (an older FREEDOM put it here from a friend''s pack). Subscribe to it in Steam, or install the pack again: FREEDOM now puts it in the right place.'
      }

      if ($script:ConfDir) { foreach ($nm in $e.mods) { $cf = Join-Path $script:ConfDir ($nm + '.ini'); if (Test-Path -LiteralPath $cf) { [void]$e.configs.Add($nm + '.ini') } } }
      [void]$list.Add($e)
    }
  }

  # the game's own mods (format 2) in the profile: mods\<id> on, mods_off\<id> off.
  # Copies the mod loader makes from a loader mod's official\ folder (.modloader in them) are shown as part of
  # that loader mod, not as mods of their own: they come and go with it.
  $loaderCopies = New-Object System.Collections.ArrayList
  foreach ($pair in @(@($script:ProfMods, $true), @($script:ProfOff, $false))) {
    $dir = $pair[0]; $on = $pair[1]
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
    foreach ($d in (Get-ChildItem -LiteralPath $dir -Directory -Force -ErrorAction SilentlyContinue)) {
      if ($d.Name.StartsWith('.') -or $d.Name -eq 'mod_loader') { continue }
      $tf = Join-Path $d.FullName 'mod.toml'
      if (-not (Test-Path -LiteralPath $tf)) { continue }
      $ttext = [IO.File]::ReadAllText($tf)
      $t = Parse-Toml $ttext
      $e = New-Entry ('p:' + $d.Name) 'profile' $d.FullName $d.Name
      $e['modId'] = $(if ($t['id']) { [string]$t['id'] } else { $d.Name }); $e['requires'] = @(Get-Requires $ttext)
      $e['workshopItem'] = Get-WorkshopItemId $d.FullName
      $e.enabled = $on; $e.mtime = $d.LastWriteTime.ToString('o')
      [void]$e.mods.Add($d.Name)
      if ($t['name']) { $e.name = [string]$t['name'] }
      if ($t['version']) { $e.version = [string]$t['version'] }
      if ($t['author']) { $e.author = [string]$t['author'] }
      if ($t['description']) { $e.description = [string]$t['description'] }
      Add-Tag $e 'MACHINES'; Add-Tag $e 'OFFICIAL FORMAT'
      if (Get-ChildItem -LiteralPath $d.FullName -Filter '*.luau' -File -ErrorAction SilentlyContinue | Select-Object -First 1) { Add-Tag $e 'SCRIPTS' }
      $e.size = Get-DirSize $d.FullName
      $id = [string]$t['id']
      $newer = $rlog.found -and $d.LastWriteTime -gt $rlog.time
      if (-not $on) { $e.status = 'off'; $e.statusText = 'switched off' }
      elseif ($newer) { $e.status = 'new'; $e.statusText = 'loads at the next game start' }
      elseif ($rlog.loaded.ContainsKey($d.Name) -or ($id -and $rlog.loaded.ContainsKey($id))) { $e.status = 'ok'; $e.statusText = 'loaded' }
      else {
        $why = @($rlog.other | Where-Object { $_ -like "*$($d.Name)*" -or ($id -and $_ -like "*'$id'*") }) | Select-Object -First 1
        if ($why) { $e.status = 'error'; $e.statusText = 'not loaded: ' + $why }
        elseif ($rlog.found) { $e.status = 'unknown'; $e.statusText = 'not seen at the last game start' }
        else { $e.status = 'unknown'; $e.statusText = 'the game has not started yet' }
      }
      $lsrc = Get-LoaderSource $d.FullName
      if ($null -ne $lsrc) { $e['loaderSource'] = $lsrc; [void]$loaderCopies.Add($e); continue }
      [void]$list.Add($e)
    }
  }
  foreach ($c in $loaderCopies) {
    $src = $null
    if ($c['loaderSource']) { foreach ($g in $list) { if ($g.where -eq 'game' -and [string]$g.folder -ieq [string]$c['loaderSource']) { $src = $g; break } } }
    if ($src) {
      if (-not $src.Contains('copies')) { $src['copies'] = New-Object System.Collections.ArrayList }
      [void]$src['copies'].Add(@{ folder = $c.folder; modId = [string]$c['modId']; name = $c.name; path = $c.path; status = $c.status; statusText = $c.statusText; enabled = $c.enabled })
      continue
    }
    # its loader mod is gone: the loader turns such a copy off at the next game start
    $c.status = 'warn'; $c.statusText = "made by the mod loader from '$($c['loaderSource'])', which is not installed any more: the loader turns it off at the next game start (or uninstall it)"
    [void]$list.Add($c)
  }

  # Steam Workshop items (game 0.2.0 build 3c3449b46d64 and later): read only here, Steam and the game own them
  foreach ($w in (Get-WorkshopMods)) { [void]$list.Add($w) }

  # the same mod from Nexus and from the Steam Workshop: the game gets two copies with the same id
  foreach ($w in @($list | Where-Object { $_.where -eq 'workshop' -and -not $_['site'] })) {
    foreach ($e in $list) {
      if ($e.where -ne 'profile' -or -not $e.enabled) { continue }
      $sameItem = $e['workshopItem'] -and $e['workshopItem'] -eq $w['workshopItem']
      $sameId = $e['modId'] -and $e['modId'] -ieq $w['modId']
      if (-not ($sameItem -or $sameId)) { continue }
      $e['duplicateOf'] = $w.key; $w['duplicateOf'] = $e.key
      $e.status = 'warn'; $e.statusText = "also subscribed on the Steam Workshop ($($w.name)): the game gets two copies of '$($e['modId'])'. Uninstall this one or unsubscribe on Steam"
      $w.status = 'warn'; $w.statusText = "also installed from Nexus ($($e.name)): the game gets two copies of '$($w['modId'])'. Unsubscribe on Steam or uninstall the Nexus copy"
    }
  }

  # what the game's own mods need ([[requires]]) and the 256 MB limit
  $have = @{}
  foreach ($e in $list) { if ($e.where -in @('profile', 'workshop') -and $e.enabled) { $have[[string]$e.folder] = $true; if ($e.Contains('modId')) { $have[[string]$e['modId']] = $true } } }
  foreach ($e in $list) { if ($e.enabled -and $e.Contains('copies')) { foreach ($c in $e['copies']) { if ($c.enabled) { $have[[string]$c.folder] = $true; if ($c.modId) { $have[$c.modId] = $true } } } } }
  foreach ($e in $list) {
    if ($e.where -notin @('profile', 'workshop') -or -not $e.enabled) { continue }
    $miss = @(@($e['requires']) | Where-Object { $_ -and -not $have.ContainsKey($_) })
    if ($miss.Count -and $e.status -notin @('error')) { $e.status = 'warn'; $e.statusText = 'needs ' + ($miss -join ', ') + ', which you do not have on (get it from the Steam Workshop or Nexus)' }
    if ($e.size -gt 256MB) { $e.status = 'warn'; $e.statusText = "bigger than the game's limit of 256 MB for a mod ($([Math]::Round($e.size / 1MB)) MB): the game may refuse it" }
  }

  Add-NexusInfo $list
  $script:Mods = $list; $script:ScanTime = Get-Date
  return ,$list
}

function Scan-Key {
  $parts = New-Object System.Collections.ArrayList
  $ll = if ($script:GameMods) { Join-Path $script:GameMods 'modloader.log' } else { '' }
  $wsDirs = @()
  if ($script:Cur.kind -eq 'dirttown') {
    if ($script:ProfDir) { $wsDirs = @((Join-Path $script:ProfDir 'workshop-mods'), (Join-Path $script:ProfDir 'workshop')) }
    if ($script:WorkshopDir) { $wsDirs += $script:WorkshopDir }
  }
  foreach ($p in @($script:GameMods, $script:ProfMods, $script:ProfOff, $ll) + $wsDirs) {
    if ($p -and (Test-Path -LiteralPath $p)) { [void]$parts.Add((Get-Item -LiteralPath $p).LastWriteTimeUtc.Ticks) }
  }
  foreach ($p in @($script:FsOff, $script:FsLog)) { if ($p -and (Test-Path -LiteralPath $p)) { [void]$parts.Add((Get-Item -LiteralPath $p).LastWriteTimeUtc.Ticks) } }
  if ($script:Cur.kind -eq 'dirttown') { $rl = Get-RunLog; if ($rl.time) { [void]$parts.Add($rl.time.Ticks) } }
  [void]$parts.Add($script:CatalogTime.Ticks)
  return ($parts -join '.')
}

function Get-Mods([bool]$force) {
  $k = Scan-Key
  if ($force -or -not $script:Mods -or $k -ne $script:ScanKey -or ((Get-Date) - $script:ScanTime).TotalSeconds -gt 60) {
    $script:ScanKey = $k
    try { if ($script:Cur.kind -eq 'fs') { [void](Scan-FsMods) } else { [void](Scan-Mods) } } catch { Log "scan: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
  }
  return ,$script:Mods
}

# ------------------------------------------------------------------ Farming Simulator 25
function Find-FsRoot {
  $s = [string](G $Settings 'fsFolder')
  if ($s -and (Test-Path -LiteralPath $s)) { return $s }
  $docs = [Environment]::GetFolderPath('MyDocuments')
  foreach ($c in @((Join-Path $docs 'My Games\FarmingSimulator2025'), (Join-Path $env:USERPROFILE 'OneDrive\Documents\My Games\FarmingSimulator2025'), (Join-Path $env:USERPROFILE 'Documents\My Games\FarmingSimulator2025'))) {
    if ($c -and (Test-Path -LiteralPath $c)) { return $c }
  }
  return ''
}

function Find-FsMods([string]$root) {
  if (-not $root) { return '' }
  $gs = Join-Path $root 'gameSettings.xml'
  if (Test-Path -LiteralPath $gs) {
    try {
      [xml]$x = [IO.File]::ReadAllText($gs)
      $o = $x.gameSettings.modsDirectoryOverride
      if ($o -and ([string]$o.active) -match '^(?i)true$' -and [string]$o.directory) {
        $d = ([string]$o.directory) -replace '/', '\'
        if (Test-Path -LiteralPath $d) { return $d.TrimEnd('\') }
      }
    } catch { Log "gameSettings.xml: $($_.Exception.Message)" }
  }
  return (Join-Path $root 'mods')
}

# FS25 only loads mods whose file name is letters, numbers and _
function Fs-Name([string]$s) {
  $s = [IO.Path]::GetFileNameWithoutExtension($s)
  $s = ($s -replace '[^A-Za-z0-9_]', '_') -replace '_+', '_'
  $s = $s.Trim('_')
  if (-not $s) { $s = 'FS25_mod' }
  if ($s -match '^\d') { $s = 'FS25_' + $s }
  return $s
}

function Read-ModDesc([string]$path) {
  # returns @{ ok; xml text or $null; nested (zip inside / folder inside) }
  $r = @{ ok = $false; text = ''; nested = $false }
  try {
    if ((Get-Item -LiteralPath $path).PSIsContainer) {
      $f = Join-Path $path 'modDesc.xml'
      if (Test-Path -LiteralPath $f) { $r.text = [IO.File]::ReadAllText($f); $r.ok = $true }
      elseif (Get-ChildItem -LiteralPath $path -Recurse -Depth 2 -Include 'modDesc.xml', '*.zip' -File -ErrorAction SilentlyContinue | Select-Object -First 1) { $r.nested = $true }
    } else {
      $z = [IO.Compression.ZipFile]::OpenRead($path)
      try {
        $e = $z.Entries | Where-Object { $_.FullName -ieq 'modDesc.xml' } | Select-Object -First 1
        if ($e) { $sr = New-Object IO.StreamReader($e.Open()); $r.text = $sr.ReadToEnd(); $sr.Close(); $r.ok = $true }
        elseif ($z.Entries | Where-Object { $_.FullName -match '(?i)(^|/)modDesc\.xml$|\.zip$' } | Select-Object -First 1) { $r.nested = $true }
      } finally { $z.Dispose() }
    }
  } catch { Log "modDesc $path : $($_.Exception.Message)" }
  return $r
}

function Xml-Lang($node) {
  if ($null -eq $node) { return '' }
  if ($node -is [string]) { return $node.Trim() }
  foreach ($l in 'en', 'de', 'fr') { $v = $node.$l; if ($v) { if ($v -is [string]) { return $v.Trim() } elseif ($v.'#cdata-section') { return ([string]$v.'#cdata-section').Trim() } else { return ([string]$v.InnerText).Trim() } } }
  return ([string]$node.InnerText).Trim()
}

$script:FsLogCache = $null
function Get-FsLog {
  $empty = @{ found = $false; available = @{}; errors = @{}; time = $null; text = '' }
  if (-not $script:FsLog -or -not (Test-Path -LiteralPath $script:FsLog)) { return $empty }
  $t = (Get-Item -LiteralPath $script:FsLog).LastWriteTime
  if ($script:FsLogCache -and $script:FsLogCache.time -eq $t) { return $script:FsLogCache }
  $text = ''
  try { $fs = New-Object IO.FileStream($script:FsLog, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite); $sr = New-Object IO.StreamReader($fs); $text = $sr.ReadToEnd(); $sr.Close() } catch {}
  $r = @{ found = $true; time = $t; text = $text; available = @{}; errors = @{} }
  foreach ($l in ($text -split "`r?`n")) {
    if ($l -match 'Available mod: .*\(Version: ([^)]*)\)\s+(\S+)') { $r.available[$matches[2]] = $matches[1]; continue }
    if ($l -match '^\s*(Error|Warning).*?mods[\\/]([A-Za-z0-9_]+)(\.zip)?[\\/]') {
      $kind = $matches[1]; $n = $matches[2]
      if (-not $r.errors.ContainsKey($n) -or $kind -eq 'Error') { $r.errors[$n] = $l.Trim() }
    }
  }
  $script:FsLogCache = $r
  return $r
}

function Scan-FsMods {
  $list = New-Object System.Collections.ArrayList
  $flog = Get-FsLog
  foreach ($pair in @(@($script:GameMods, $true), @($script:FsOff, $false))) {
    $dir = $pair[0]; $on = $pair[1]
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
    foreach ($it in (Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
      if ($it.Name.StartsWith('.')) { continue }
      if (-not $it.PSIsContainer -and $it.Extension -ne '.zip') { continue }
      $base = if ($it.PSIsContainer) { $it.Name } else { [IO.Path]::GetFileNameWithoutExtension($it.Name) }
      $e = New-Entry ('f:' + $base) 'fs' $it.FullName $it.Name
      $e.enabled = $on; $e.zip = -not $it.PSIsContainer; $e.mtime = $it.LastWriteTime.ToString('o')
      [void]$e.mods.Add($base)
      $e.name = $base
      $md = Read-ModDesc $it.FullName
      if ($md.ok) {
        try {
          [xml]$x = $md.text
          $d = $x.modDesc
          $tt = Xml-Lang $d.title; if ($tt) { $e.name = $tt }
          if ($d.version) { $e.version = ([string]$d.version).Trim() }
          if ($d.author) { $e.author = ([string]$d.author).Trim() }
          $ds = (Xml-Lang $d.description) -replace '\[/?[a-z]+\]', '' -replace '\s+', ' '
          if ($ds.Length -gt 500) { $ds = $ds.Substring(0, 500) + '...' }
          $e.description = $ds.Trim()
          if ($d.maps) { Add-Tag $e 'MAP' }
          if ($d.storeItems) { Add-Tag $e 'STORE ITEMS' }
          if ($d.extraSourceFiles) { Add-Tag $e 'SCRIPTS' }
        } catch { Log "modDesc xml $($it.Name): $($_.Exception.Message)" }
      }
      if (-not $e.zip) { Add-Tag $e 'FOLDER' }
      $e.size = Get-DirSize $it.FullName
      $newer = $flog.found -and $it.LastWriteTime -gt $flog.time
      if (-not $on) { $e.status = 'off'; $e.statusText = 'switched off (moved out of the mods folder)' }
      elseif (-not $md.ok -and $md.nested) { $e.status = 'error'; $e.statusText = 'the game cannot read it: the real mod is inside another zip or folder. Uninstall it and install the download again with FREEDOM, which unpacks it right.' }
      elseif (-not $md.ok) { $e.status = 'error'; $e.statusText = 'not a Farming Simulator mod: there is no modDesc.xml in it' }
      elseif ($base -notmatch '^[A-Za-z0-9_]+$') { $e.status = 'warn'; $e.statusText = "the game skips this file: its name may only have letters, numbers and _ (rename it to $(Fs-Name $base))" }
      elseif ($flog.errors.ContainsKey($base) -and -not $newer) { $e.status = 'error'; $e.statusText = 'the game reported a problem: ' + $flog.errors[$base] }
      elseif ($newer) { $e.status = 'new'; $e.statusText = 'the game sees it at its next start' }
      elseif ($flog.available.ContainsKey($base)) { $e.status = 'ok'; $e.statusText = 'found by the game: switch it on for a savegame in the game''s mod selection' }
      elseif ($flog.found) { $e.status = 'unknown'; $e.statusText = 'not seen at the last game start' }
      else { $e.status = 'unknown'; $e.statusText = 'the game has not started yet' }
      $nx = Parse-NexusName $base
      if ($nx) { $e.nexusId = $nx.id; $e.nexusVersion = $nx.version }
      $mh = G (G $State 'modhub') $e.key
      if ($mh -and [string](G $mh 'id')) { $e['modhubId'] = [string](G $mh 'id'); $e['modhubVersion'] = [string](G $mh 'version') }
      [void]$list.Add($e)
    }
  }
  Add-NexusInfo $list
  $script:Mods = $list; $script:ScanTime = Get-Date
  return ,$list
}

function Install-FsFile([string]$file, [int]$nexusId, [string]$nexusVersion, $job) {
  if (-not $script:GameMods) { throw 'The Farming Simulator 25 folder was not found (Documents\My Games\FarmingSimulator2025). Start the game once, or set it in Settings.' }
  New-Item -ItemType Directory -Path $script:GameMods -Force | Out-Null
  $fname = [IO.Path]::GetFileName($file)
  $base = [IO.Path]::GetFileNameWithoutExtension($file)
  $nx = Parse-NexusName $base
  if ($nexusId -le 0 -and $nx) { $nexusId = $nx.id }
  if (-not $nexusVersion -and $nx) { $nexusVersion = $nx.version }
  $found = New-Object System.Collections.ArrayList   # @{ path; name; isZip }
  $work = Join-Path $DataDir ('work\' + [guid]::NewGuid().ToString('N').Substring(0, 8))
  try {
    Set-Job $job 'installing' "Unpacking $fname"
    $direct = $false
    if ([IO.Path]::GetExtension($file) -ieq '.zip') { $md = Read-ModDesc $file; if ($md.ok) { $direct = $true } }
    if ($direct) {
      $nm = if ($nx) { $nx.name } else { $base }
      [void]$found.Add(@{ path = $file; name = (Fs-Name $nm); isZip = $true })
    } else {
      Expand-Archive2 $file $work
      foreach ($z in (Get-ChildItem -LiteralPath $work -Recurse -Filter '*.zip' -File)) { $md = Read-ModDesc $z.FullName; if ($md.ok) { [void]$found.Add(@{ path = $z.FullName; name = (Fs-Name $z.Name); isZip = $true }) } }
      foreach ($m in (Get-ChildItem -LiteralPath $work -Recurse -Filter 'modDesc.xml' -File)) {
        $d = $m.Directory.FullName
        $nm = if ($d -eq $work) { $(if ($nx) { $nx.name } else { $base }) } else { Split-Path -Leaf $d }
        [void]$found.Add(@{ path = $d; name = (Fs-Name $nm); isZip = $false })
      }
    }
    if ($found.Count -eq 0) { throw "No Farming Simulator 25 mod was found in $fname (no modDesc.xml in it)." }
    $done = New-Object System.Collections.ArrayList
    foreach ($f in $found) {
      $target = Join-Path $script:GameMods ($f.name + '.zip')
      $offTarget = if ($script:FsOff) { Join-Path $script:FsOff ($f.name + '.zip') } else { '' }
      if ((Game-Running) -and ((Test-Path -LiteralPath $target) -or ($offTarget -and (Test-Path -LiteralPath $offTarget)))) { return @{ ok = $false; deferred = $true; message = 'Farming Simulator 25 is using the old version: the update is put in place when the game closes.' } }
      if ($offTarget -and (Test-Path -LiteralPath $offTarget)) { Remove-ToBin $offTarget; $target = $offTarget }
      elseif (Test-Path -LiteralPath $target) { Remove-ToBin $target }
      $oldDir = Join-Path $script:GameMods $f.name; if (Test-Path -LiteralPath $oldDir) { Remove-ToBin $oldDir }
      if ($f.isZip) { Copy-Item -LiteralPath $f.path -Destination $target -Force }
      else { [IO.Compression.ZipFile]::CreateFromDirectory($f.path, $target, [IO.Compression.CompressionLevel]::Optimal, $false) }
      $State['links']['f:' + $f.name] = @{ id = $nexusId; version = $nexusVersion; file = $fname; installed = (Get-Date).ToString('o') }
      [void]$done.Add($f.name)
    }
    $script:StateDirty = $true; $script:Mods = $null
    return @{ ok = $true; message = 'Installed ' + ($done -join ', ') + '. In Farming Simulator 25, pick your savegame and switch it on in the mod list.' }
  } finally { try { if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force } } catch {} }
}

function Select-Game([string]$id) {
  if (-not $Games.Contains($id)) { $id = 'dirttown' }
  $script:Cur = $Games[$id]
  $script:GameDomain = $script:Cur.nexus; $script:SteamAppId = $script:Cur.steam
  $script:CatalogFile = Join-Path $DataDir $(if ($id -eq 'dirttown') { 'nexus_cache.json' } else { "nexus_cache_$id.json" })
  $script:Catalog = $null; $script:CatalogById = @{}; $script:CatalogTime = [datetime]::MinValue; $script:CatalogError = ''; $script:GqlVariant = -1
  $script:Mods = $null; $script:ScanKey = ''
  Refresh-Paths
}

function Find-Entry([string]$key) { foreach ($e in (Get-Mods $false)) { if ($e.key -eq $key) { return $e } }; return $null }

# ------------------------------------------------------------------ messages and jobs
function Add-Message([string]$id, [string]$level, [string]$title, [string]$text) {
  foreach ($m in $State['messages']) { if ((G $m 'id') -eq $id) { return } }
  [void]$State['messages'].Insert(0, @{ id = $id; level = $level; title = $title; text = $text; time = (Get-Date).ToString('o') })
  while ($State['messages'].Count -gt 20) { $State['messages'].RemoveAt($State['messages'].Count - 1) }
  $script:StateDirty = $true
}

$script:JobN = 0
function New-Job([string]$title, [string]$detail, [string]$st) {
  $script:JobN++
  $j = @{ game = $script:Cur.id; id = ('j' + [DateTime]::Now.Ticks + $script:JobN); title = $title; detail = $detail; state = $st; progress = 0; time = (Get-Date).ToString('o'); nexusId = 0; file = '' }
  [void]$State['jobs'].Insert(0, $j)
  while ($State['jobs'].Count -gt 40) { $State['jobs'].RemoveAt($State['jobs'].Count - 1) }
  $script:StateDirty = $true
  return $j
}
function Set-Job($j, [string]$st, [string]$detail) {
  if ($null -eq $j) { return }
  $j['state'] = $st; if ($detail) { $j['detail'] = $detail }; $j['time'] = (Get-Date).ToString('o')
  $script:StateDirty = $true
}

# ------------------------------------------------------------------ install / uninstall / switch
function Test-GameOwned([string]$path) {
  # Steam's Workshop downloads and the game's own copies of them (workshop, workshop-mods): never moved or deleted here
  if (-not $path) { return $false }
  $full = [IO.Path]::GetFullPath($path).TrimEnd('\') + '\'
  $owned = New-Object System.Collections.ArrayList
  if ($script:WorkshopDir) { [void]$owned.Add($script:WorkshopDir) }
  if ($script:ProfDir) { [void]$owned.Add((Join-Path $script:ProfDir 'workshop-mods')); [void]$owned.Add((Join-Path $script:ProfDir 'workshop')) }
  foreach ($o in $owned) { $of = [IO.Path]::GetFullPath($o).TrimEnd('\') + '\'; if ($full.StartsWith($of, [StringComparison]::OrdinalIgnoreCase) -or $full -ieq $of) { return $true } }
  return $false
}

function Remove-ToBin([string]$path) {
  if (-not (Test-Path -LiteralPath $path)) { return }
  if (Test-GameOwned $path) { Log "refused to remove $path : it belongs to Steam / the game (Workshop)"; throw 'That is a Steam Workshop folder: Steam and the game manage it. Unsubscribe on Steam to remove it.' }
  if ((Get-Item -LiteralPath $path).PSIsContainer) {
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($path, [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
  } else {
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($path, [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
  }
}

function Copy-Dir([string]$from, [string]$to) {
  if (-not (Test-Path -LiteralPath $to)) { New-Item -ItemType Directory -Path $to -Force | Out-Null }
  foreach ($it in (Get-ChildItem -LiteralPath $from -Force)) {
    $dest = Join-Path $to $it.Name
    if ($it.PSIsContainer) { Copy-Dir $it.FullName $dest } else { Copy-Item -LiteralPath $it.FullName -Destination $dest -Force }
  }
}

function Expand-Archive2([string]$file, [string]$to) {
  New-Item -ItemType Directory -Path $to -Force | Out-Null
  $ext = [IO.Path]::GetExtension($file).ToLowerInvariant()
  if ($ext -eq '.zip') {
    try { [IO.Compression.ZipFile]::ExtractToDirectory($file, $to); return } catch { Log "zip extract failed, trying tar: $($_.Exception.Message)" }
  }
  $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
  if (Test-Path -LiteralPath $tar) {
    $p = Start-Process -FilePath $tar -ArgumentList @('-xf', "`"$file`"", '-C', "`"$to`"") -NoNewWindow -Wait -PassThru
    if ($p.ExitCode -eq 0 -and (Get-ChildItem -LiteralPath $to -Force | Select-Object -First 1)) { return }
  }
  foreach ($z in @((Join-Path $env:ProgramFiles '7-Zip\7z.exe'), (Join-Path ${env:ProgramFiles(x86)} '7-Zip\7z.exe'))) {
    if (Test-Path -LiteralPath $z) {
      $p = Start-Process -FilePath $z -ArgumentList @('x', '-y', "-o`"$to`"", "`"$file`"") -NoNewWindow -Wait -PassThru
      if ($p.ExitCode -eq 0) { return }
    }
  }
  throw "Could not unpack $([IO.Path]::GetFileName($file)). For .rar and .7z files, Windows 11's own tar or 7-Zip is needed."
}

function Is-LoaderPackage([string]$root) {
  $v = Join-Path $root 'version.dll'
  if (-not (Test-Path -LiteralPath $v)) { return $false }
  $fi = [Diagnostics.FileVersionInfo]::GetVersionInfo($v)
  return (([string]$fi.ProductName + ' ' + [string]$fi.FileDescription) -match 'mod loader')
}

# installs one downloaded archive. Returns @{ ok; message; deferred }
function Install-File([string]$file, [int]$nexusId, [string]$nexusVersion, $job) {
  if ($script:Cur.kind -eq 'fs') { return Install-FsFile $file $nexusId $nexusVersion $job }
  if (-not $script:GameDir) { throw 'Dirt Town was not found. Set its folder in Settings.' }
  $fname = [IO.Path]::GetFileName($file)
  $base = [IO.Path]::GetFileNameWithoutExtension($file)
  $nx = Parse-NexusName $base
  if ($nexusId -le 0 -and $nx) { $nexusId = $nx.id }
  if (-not $nexusVersion -and $nx) { $nexusVersion = $nx.version }
  $work = Join-Path $DataDir ('work\' + [guid]::NewGuid().ToString('N').Substring(0, 8))
  try {
    Set-Job $job 'installing' "Unpacking $fname"
    Expand-Archive2 $file $work
    # unwrap a single top folder that holds everything
    $root = $work
    while ($true) {
      $kids = @(Get-ChildItem -LiteralPath $root -Force)
      if ($kids.Count -eq 1 -and $kids[0].PSIsContainer -and -not (Test-ModMarker $root) -and $kids[0].Name -ne 'mods') { $root = $kids[0].FullName } else { break }
    }

    # a pack of mods made by a host with "Pack mods for friends"
    if (Test-Path -LiteralPath (Join-Path $root 'fmm-pack.json')) {
      if (Game-Running) { return @{ ok = $false; deferred = $true; message = 'The host''s mods are put in place when Dirt Town closes.' } }
      if (-not $script:ProfMods) { throw 'The Dirt Town profile folder was not found. Start the game once, then try again.' }
      # only the host's loader mods: the player's own go aside, untouched, until Back to my mods
      [void](Enter-HostMode @{} $false)
      $mods = Get-Mods $true
      $done = New-Object System.Collections.ArrayList
      $notes = New-Object System.Collections.ArrayList
      $skip = @{}
      # which Nexus mod each folder came from (packs from 1.8.4 on), so versions compare like the host's
      $packLinks = @{}; $pj = $null
      try {
        $pj = FromJson ([IO.File]::ReadAllText((Join-Path $root 'fmm-pack.json')))
        $pitems = G $pj 'items'
        foreach ($pi in @($pitems)) { $nid = [int](G $pi 'nexusId'); if ($nid -gt 0 -and $nid -ne $LoaderNexusId) { $packLinks[([string](G $pi 'where')) + '|' + (Safe-Name ([string](G $pi 'folder')))] = @{ id = $nid; version = [string](G $pi 'nexusVersion'); file = ''; installed = (Get-Date).ToString('o') } } }
      } catch { Log "pack list: $($_.Exception.Message)" }

      # Steam Workshop mods: workshop\<id> (1.8.3 and later), or game\<id> with the game's installed.stamp (packs from 1.8.2 and before)
      $wsDirs = New-Object System.Collections.ArrayList
      $wsRoot = Join-Path $root 'workshop'
      if (Test-Path -LiteralPath $wsRoot) { foreach ($d in (Get-ChildItem -LiteralPath $wsRoot -Directory -Force)) { [void]$wsDirs.Add($d) } }
      $gRoot = Join-Path $root 'game'
      if (Test-Path -LiteralPath $gRoot) {
        foreach ($d in (Get-ChildItem -LiteralPath $gRoot -Directory -Force)) {
          if ((Test-Path -LiteralPath (Join-Path $d.FullName 'mod.toml')) -and ((Test-Path -LiteralPath (Join-Path $d.FullName 'installed.stamp')) -or $d.Name -match '^\d+$')) { [void]$wsDirs.Add($d); $skip[$d.FullName] = $true }
        }
      }
      $subscribe = New-Object System.Collections.ArrayList
      foreach ($d in $wsDirs) {
        $t = Parse-Toml ([IO.File]::ReadAllText((Join-Path $d.FullName 'mod.toml')))
        $wid = if ($d.Name -match '^\d+$') { $d.Name } else { Get-WorkshopItemId $d.FullName }
        $mid = if ($t['id']) { [string]$t['id'] } else { $d.Name }
        $label = if ($t['name']) { [string]$t['name'] } else { $mid }
        # an old pack put it in the mod loader's folder, where the game does not load it: take it out
        $wrong = Join-Path $script:GameMods $d.Name
        if ($script:GameMods -and (Test-Path -LiteralPath (Join-Path $wrong 'installed.stamp'))) { Remove-ToBin $wrong }
        $sub = $null
        if ($wid) { $sub = $mods | Where-Object { $_.where -eq 'workshop' -and -not $_['site'] -and [string]$_['workshopItem'] -eq $wid -and $_['steamCopy'] } | Select-Object -First 1 }
        if ($sub) {
          # subscribed: a copy from an earlier pack would give the game the same mod twice
          $old = @($mods | Where-Object { $_.where -eq 'profile' -and [string]$_['workshopItem'] -eq $wid })
          foreach ($o in $old) { if (Test-Path -LiteralPath $o.path) { Remove-ToBin $o.path } }
          [void]$notes.Add("$label is already on through your Steam Workshop subscription$(if ($old.Count) { ' (the copy from an earlier pack went to the Recycle Bin)' }).")
          continue
        }
        foreach ($e in $mods) { if ($e.where -eq 'profile' -and (($wid -and [string]$e['workshopItem'] -eq $wid) -or ([string]$e['modId'] -ieq $mid))) { Remove-ToBin $e.path } }
        $dst = Join-Path $script:ProfMods (Safe-Name $mid)
        if (Test-Path -LiteralPath $dst) { Remove-ToBin $dst }
        Copy-Dir $d.FullName $dst
        $st = Join-Path $dst 'installed.stamp'; if (Test-Path -LiteralPath $st) { Remove-Item -LiteralPath $st -Force }
        if ($wid) { [IO.File]::WriteAllText((Join-Path $dst '.fmm-workshop'), $wid, $Utf8); [void]$subscribe.Add($label) }
        [void]$done.Add($label)
      }
      if ($subscribe.Count) { [void]$notes.Add('From the Steam Workshop: ' + ($subscribe -join ', ') + '. Subscribing to them in Steam keeps them updated (then uninstall the copy here).') }

      # names of the loader mods there will be, to tell which of the loader's own copies it makes again
      $loaderMods = @{}
      foreach ($e in $mods) { if ($e.where -eq 'game') { $loaderMods[[string]$e.folder] = $true } }
      if (Test-Path -LiteralPath $gRoot) { foreach ($d in (Get-ChildItem -LiteralPath $gRoot -Force)) { if (-not $skip.ContainsKey($d.FullName)) { $loaderMods[$d.Name] = $true } } }

      foreach ($pair in @(@('game', $script:GameMods), @('profile', $script:ProfMods))) {
        $src = Join-Path $root $pair[0]; $dstDir = $pair[1]
        if (-not (Test-Path -LiteralPath $src)) { continue }
        if (-not $dstDir) { throw 'The Dirt Town game folder was not found. Set it in Settings, then try again.' }
        New-Item -ItemType Directory -Path $dstDir -Force | Out-Null
        foreach ($it in (Get-ChildItem -LiteralPath $src -Force)) {
          if ($skip.ContainsKey($it.FullName)) { continue }
          if ($pair[0] -eq 'game' -and (Test-LoaderFiles $it.FullName)) { [void]$notes.Add("Left out $($it.Name): it is an old copy of the mod loader's files, not a mod."); continue }
          $nm = Safe-Name $it.Name
          if (-not $it.PSIsContainer) { $nm = $it.Name }
          if ($pair[0] -eq 'profile' -and $it.PSIsContainer) {
            # a copy the mod loader made from a loader mod: the loader makes it itself (and turns off a copy without its loader mod)
            $lsrc = Get-LoaderSource $it.FullName
            if ($null -ne $lsrc) {
              if (-not ($lsrc -and $loaderMods.ContainsKey($lsrc))) { [void]$notes.Add("$nm comes from the host's loader mod$(if ($lsrc) { " '$lsrc'" }), which is not in this pack: install it from Nexus and the mod loader adds $nm.") }
              continue
            }
          }
          $subNames = @(); if ($it.PSIsContainer) { $subNames = @(Find-ModDirs $it.FullName | ForEach-Object { Split-Path -Leaf $_ }) }
          foreach ($e in $mods) {
            if ($e.core) { continue }
            $same = ($e.folder -ieq $nm)
            if ($pair[0] -eq 'game' -and $e.where -eq 'game') { foreach ($n in $subNames) { if ($e.mods.Contains($n)) { $same = $true } } }
            if ($same -and (($pair[0] -eq 'profile') -eq ($e.where -eq 'profile')) -and (Test-Path -LiteralPath $e.path)) { Remove-ToBin $e.path; [void]$State['links'].Remove($e.key) }
          }
          $dst = Join-Path $dstDir $nm
          if (Test-Path -LiteralPath $dst) { Remove-ToBin $dst }
          if ($it.PSIsContainer) { Copy-Dir $it.FullName $dst } else { Copy-Item -LiteralPath $it.FullName -Destination $dst -Force }
          $lk = $packLinks[$pair[0] + '|' + $nm]
          if ($lk) { $State['links'][$(if ($pair[0] -eq 'profile') { 'p:' } else { 'g:' }) + $nm] = $lk; $script:StateDirty = $true }
          [void]$done.Add($nm)
        }
      }
      $script:Mods = $null
      # another version of the mod loader can still make a difference
      if ($pj -and [int](G $pj 'v') -ge 2) {
        $hl = [string](G $pj 'loader')
        if ($hl) {
          $ml = ''; $mdll = Join-Path $script:GameDir 'version.dll'; if (Test-Path -LiteralPath $mdll) { $ml = [string](Get-LoaderVersionOf $mdll) }
          if ((Compare-Ver $hl $ml) -ne 0) { [void]$notes.Add("The host uses Dirt Town Mod Loader $hl, you have $(if ($ml) { $ml } else { 'none' }): use the same one (Compare has a button for it).") }
        }
      }
      if ((Get-HostMode).mine) { [void]$notes.Add('Your own loader mods are kept aside: press Back to my mods (MULTIPLAYER) when you are done.') }
      [void]$notes.Add('Start Dirt Town again before you join: the mod loader puts these in at game start.')
      $msg = if ($done.Count) { 'Installed the host''s mods: ' + ($done -join ', ') + '.' } else { 'Nothing new to install from the host''s pack.' }
      if ($notes.Count) { $msg += ' ' + ($notes -join ' ') }
      return @{ ok = $true; message = $msg }
    }

    # the mod loader itself
    if ($nexusId -eq $LoaderNexusId -or (Is-LoaderPackage $root)) {
      if (Game-Running) { return @{ ok = $false; deferred = $true; message = 'The loader is replaced when Dirt Town closes.' } }
      $old = Join-Path $script:GameDir 'version.dll'
      if (Test-Path -LiteralPath $old) {
        $bk = Join-Path $DataDir 'loader_backup'; New-Item -ItemType Directory -Path $bk -Force | Out-Null
        Copy-Item -LiteralPath $old -Destination (Join-Path $bk ('version.dll.' + (Get-Date).ToString('yyyyMMdd-HHmmss'))) -Force
      }
      Copy-Dir $root $script:GameDir
      $State['links']['core:loader'] = @{ id = $LoaderNexusId; version = $nexusVersion; file = $fname; installed = (Get-Date).ToString('o') }
      $script:StateDirty = $true
      $cl = Remove-OldLoaders
      $State['loaderSeen'] = [string](Get-LoaderVersionOf $old)
      $msg = "Installed the mod loader $nexusVersion. The version it replaced is kept for a roll-back in FREEDOM Mod Manager\data\loader_backup."
      if ($cl.removed.Count) { $msg += " Moved $($cl.removed.Count) old copy/copies of the loader to the Recycle Bin: " + ($cl.removed -join ', ') + '.' }
      return @{ ok = $true; message = $msg }
    }

    # sort what is inside: the game's own format 2 mods go to the profile, the rest to the game's mods folder
    $f2 = New-Object System.Collections.ArrayList
    $lm = New-Object System.Collections.ArrayList
    foreach ($d in (Find-ModDirs $root)) {
      $tf = Join-Path $d 'mod.toml'
      $isF2 = $false
      if (Test-Path -LiteralPath $tf) {
        $t = Parse-Toml ([IO.File]::ReadAllText($tf))
        if ([string]$t['format'] -eq '2') {
          $hasLoaderStuff = (Get-ChildItem -LiteralPath $d -Filter '*.dll' -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'version.dll' }) -or (Test-Path -LiteralPath (Join-Path $d 'override')) -or (Test-Path -LiteralPath (Join-Path $d 'official'))
          if (-not $hasLoaderStuff) { $isF2 = $true }
        }
      }
      if ($isF2) { [void]$f2.Add($d) } else { [void]$lm.Add($d) }
    }
    if ($f2.Count -eq 0 -and $lm.Count -eq 0) { throw "No Dirt Town mod was found in $fname (no mod.toml, code or game files in it)." }

    $hasDll = $false
    foreach ($d in $lm) { if (Get-ChildItem -LiteralPath $d -Filter '*.dll' -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1) { $hasDll = $true } }
    $mods = Get-Mods $true
    if ((Game-Running) -and $hasDll) {
      $replacing = $false
      foreach ($d in $lm) { $nm = Split-Path -Leaf $d; foreach ($e in $mods) { if ($e.where -eq 'game' -and $e.mods.Contains($nm)) { $replacing = $true } } }
      if ($replacing) { return @{ ok = $false; deferred = $true; message = 'This mod''s code is running: it is put in place when Dirt Town closes. Its settings are kept.' } }
    }

    $done = New-Object System.Collections.ArrayList
    $linkInfo = @{ id = $nexusId; version = $nexusVersion; file = $fname; installed = (Get-Date).ToString('o') }

    if ($lm.Count -gt 0) {
      # name of the folder in mods\
      $display = ''
      if ($nx) { $display = $nx.name }
      if (-not $display -and $nexusId -gt 0 -and $script:CatalogById.ContainsKey($nexusId)) { $display = $script:CatalogById[$nexusId].name }
      if (-not $display) { $tf = Join-Path $lm[0] 'mod.toml'; if (Test-Path -LiteralPath $tf) { $display = [string](Parse-Toml ([IO.File]::ReadAllText($tf)))['name'] } }
      if (-not $display) { $display = $base }
      $folder = Safe-Name $display
      $names = @($lm | ForEach-Object { Split-Path -Leaf $_ })
      # older copies of the same mod (same mod folder names, or the same Nexus mod) go to the Recycle Bin
      $wasOff = $false
      foreach ($e in $mods) {
        if ($e.where -ne 'game') { continue }
        $same = ($e.folder -ieq $folder) -or ($nexusId -gt 0 -and $e.nexusId -eq $nexusId)
        foreach ($n in $names) { if ($e.mods.Contains($n)) { $same = $true } }
        if ($same) { if (-not $e.enabled) { $wasOff = $true }; Remove-ToBin $e.path; $State['links'].Remove($e.key) | Out-Null }
      }
      $targetName = if ($wasOff) { '_' + $folder } else { $folder }
      $target = Join-Path $script:GameMods $targetName
      if (Test-Path -LiteralPath $target) { Remove-ToBin $target }
      New-Item -ItemType Directory -Path $target -Force | Out-Null
      foreach ($d in $lm) {
        if ($d -eq $root) { Copy-Dir $d $target } else { Copy-Dir $d (Join-Path $target (Split-Path -Leaf $d)) }
      }
      foreach ($rm in (Get-ChildItem -LiteralPath $root -Filter 'README*' -File -ErrorAction SilentlyContinue)) { Copy-Item -LiteralPath $rm.FullName -Destination (Join-Path $target $rm.Name) -Force }
      $State['links']['g:' + $folder] = $linkInfo
      [void]$done.Add($folder)
    }

    foreach ($d in $f2) {
      if (-not $script:ProfMods) { throw 'The Dirt Town profile folder (AppData\Roaming\Dirt Town\<number>) was not found. Start the game once, or set it in Settings.' }
      $t = Parse-Toml ([IO.File]::ReadAllText((Join-Path $d 'mod.toml')))
      $id = [string]$t['id']; if (-not $id) { $id = Split-Path -Leaf $d }
      $id = Safe-Name $id
      $target = Join-Path $script:ProfMods $id
      $offTarget = Join-Path $script:ProfOff $id
      $wasOff = Test-Path -LiteralPath $offTarget
      if (Test-Path -LiteralPath $target) { Remove-ToBin $target }
      if ($wasOff) { Remove-ToBin $offTarget; $target = $offTarget }
      Copy-Dir $d $target
      $State['links']['p:' + $id] = $linkInfo
      [void]$done.Add([string]$(if ($t['name']) { $t['name'] } else { $id }))
    }
    $script:StateDirty = $true
    $script:Mods = $null
    $msg = 'Installed ' + ($done -join ', ') + '.'
    if (Game-Running) { $msg += ' It loads the next time Dirt Town starts.' }
    return @{ ok = $true; message = $msg }
  } finally {
    try { if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force } } catch {}
  }
}

function Run-Install([string]$file, [int]$nexusId, [string]$nexusVersion, $job) {
  try {
    $r = Install-File $file $nexusId $nexusVersion $job
    if ($r.deferred) { Set-Job $job 'deferred' $r.message; $job['file'] = $file; $job['nexusId'] = $nexusId; $job['version'] = $nexusVersion }
    elseif ($r.ok) { Set-Job $job 'done' $r.message }
    Log "install $file : $($r.message)"
    return $r
  } catch {
    $m = $_.Exception.Message
    Set-Job $job 'failed' $m
    Log "install $file FAILED: $m $($_.InvocationInfo.PositionMessage)"
    return @{ ok = $false; message = $m }
  }
}

function Set-Enabled($e, [bool]$on) {
  if ($e.core) { throw 'The mod loader cannot be switched off here.' }
  if ($e.where -eq 'workshop' -or (Test-GameOwned $e.path)) { throw 'Steam Workshop items are managed by Steam and the game: unsubscribe on Steam to turn one off or remove it.' }
  if ($e.enabled -eq $on) { return }
  if ($e.where -eq 'fs') {
    $dest = if ($on) { Join-Path $script:GameMods (Split-Path -Leaf $e.path) } else { Join-Path $script:FsOff (Split-Path -Leaf $e.path) }
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    if (Test-Path -LiteralPath $dest) { throw "There is already a mod called $(Split-Path -Leaf $dest) there." }
    try { Move-Item -LiteralPath $e.path -Destination $dest } catch { if (Game-Running) { throw 'Close Farming Simulator 25 first: the game is using this mod.' } else { throw } }
  } elseif ($e.where -eq 'game') {
    $leaf = Split-Path -Leaf $e.path
    $parent = Split-Path -Parent $e.path
    $newName = if ($on) { $leaf.TrimStart('_') } else { '_' + $leaf }
    if (Test-Path -LiteralPath (Join-Path $parent $newName)) { throw "There is already a mod called $newName in the mods folder." }
    try { Rename-Item -LiteralPath $e.path -NewName $newName } catch { if (Game-Running) { throw 'Close Dirt Town first: the game is using this mod''s files.' } else { throw } }
  } else {
    $dest = if ($on) { Join-Path $script:ProfMods $e.folder } else { Join-Path $script:ProfOff $e.folder }
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    if (Test-Path -LiteralPath $dest) { throw "There is already a mod called $($e.folder) there." }
    try { Move-Item -LiteralPath $e.path -Destination $dest } catch { if (Game-Running) { throw 'Close Dirt Town first: the game is using this mod''s files.' } else { throw } }
  }
  $script:Mods = $null
}

# ------------------------------------------------------------------ mod settings files (mod_configs\*.ini)
function Read-Ini([string]$file) {
  $path = Join-Path $script:ConfDir $file
  $items = New-Object System.Collections.ArrayList
  $title = ''
  if (-not (Test-Path -LiteralPath $path)) { return @{ file = $file; title = ''; items = $items } }
  $lines = [IO.File]::ReadAllLines($path)
  $help = New-Object System.Collections.ArrayList
  $first = $true
  foreach ($l in $lines) {
    $t = $l.Trim()
    if ($t -eq '') { $help.Clear(); $first = $false; continue }
    if ($t.StartsWith('#') -or $t.StartsWith(';')) {
      $c = $t.TrimStart('#', ';').Trim()
      if ($first -and -not $title -and $c) { $title = $c }
      if (-not $first) { [void]$help.Add($c) }
      continue
    }
    $first = $false
    if ($t -match '^([^=\[]+?)\s*=\s*(.*)$') { [void]$items.Add(@{ name = $matches[1].Trim(); value = $matches[2].Trim(); help = (($help | Where-Object { $_ }) -join ' ') }) }
    $help.Clear()
  }
  return @{ file = $file; title = $title; items = $items }
}

function Write-IniValue([string]$file, [string]$name, [string]$value) {
  if ($file -notmatch '^[^\\/:*?"<>|]+\.ini$') { throw 'Bad file name.' }
  if ($value -match "[`r`n]") { throw 'One line only.' }
  $path = Join-Path $script:ConfDir $file
  if (-not (Test-Path -LiteralPath $path)) { throw "$file is not there." }
  $raw = [IO.File]::ReadAllText($path)
  $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
  $lines = New-Object System.Collections.ArrayList
  foreach ($x in ($raw -split "`r?`n")) { [void]$lines.Add($x) }
  $done = $false
  for ($i = 0; $i -lt $lines.Count; $i++) {
    $t = $lines[$i].Trim()
    if ($t.StartsWith('#') -or $t.StartsWith(';')) { continue }
    if ($t -match '^([^=\[]+?)\s*=') { if ($matches[1].Trim() -eq $name) { $lines[$i] = "$name = $value"; $done = $true; break } }
  }
  if (-not $done) { throw "No setting called $name in $file." }
  $bom = $false; $bytes = [IO.File]::ReadAllBytes($path); if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $bom = $true }
  [IO.File]::WriteAllText($path, ($lines -join $nl), (New-Object System.Text.UTF8Encoding($bom)))
}

# ------------------------------------------------------------------ Nexus links (nxm://) and downloads
$script:Transfers = New-Object System.Collections.ArrayList

function Start-Transfer([string]$url, [string]$dest, $job, [int]$nexusId, [string]$ver) {
  $sync = [hashtable]::Synchronized(@{ done = $false; error = ''; got = 0L; total = 0L })
  $ps = [powershell]::Create()
  [void]$ps.AddScript({
      param($url, $dest, $sync, $ua)
      try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $req = [Net.HttpWebRequest]::Create($url); $req.UserAgent = $ua; $req.Timeout = 30000; $req.ReadWriteTimeout = 60000
        $resp = $req.GetResponse(); $sync.total = $resp.ContentLength
        $in = $resp.GetResponseStream(); $tmp = $dest + '.part'; $out = [IO.File]::Create($tmp)
        $buf = New-Object byte[] 262144
        while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) { $out.Write($buf, 0, $n); $sync.got += $n }
        $out.Close(); $in.Close(); $resp.Close()
        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force }
        Move-Item -LiteralPath $tmp -Destination $dest
      } catch { $sync.error = $_.Exception.Message } finally { $sync.done = $true }
    }).AddArgument($url).AddArgument($dest).AddArgument($sync).AddArgument("FreedomsModManager/$AppVersion")
  $h = $ps.BeginInvoke()
  [void]$script:Transfers.Add(@{ ps = $ps; handle = $h; sync = $sync; job = $job; dest = $dest; nexusId = $nexusId; ver = $ver })
}

function Handle-Nxm([string]$url) {
  Log "nxm link: $($url -replace 'key=[^&]+', 'key=...')"
  if ($url -notmatch '^nxm://([^/]+)/mods/(\d+)/files/(\d+)\??(.*)$') { throw 'Not a Nexus Mods download link.' }
  $dom = $matches[1]; $mid = [int]$matches[2]; $fid = [int]$matches[3]; $qs = $matches[4]
  if ($dom -ne $GameDomain) {
    $other = $null; foreach ($g in $Games.Values) { if ($g.nexus -eq $dom) { $other = $g } }
    if (-not $other) { throw "That link is for a game FREEDOM does not manage ($dom)." }
    Select-Game $other.id; $Settings['game'] = $other.id; Save-Settings
  }
  $job = New-Job "Nexus mod $mid" 'Getting the download from Nexus' 'downloading'
  $job['nexusId'] = $mid
  if ($script:CatalogById.ContainsKey($mid)) { $job['title'] = $script:CatalogById[$mid].name }
  if (-not [string](G $Settings 'apiKey')) { Set-Job $job 'failed' 'Mod Manager Download needs your Nexus API key: paste it in Settings (or use Manual download on Nexus instead).'; return }
  $key = ''; $exp = ''
  foreach ($kv in ($qs -split '&')) { $p = $kv -split '=', 2; if ($p[0] -eq 'key') { $key = [Uri]::UnescapeDataString($p[1]) }; if ($p[0] -eq 'expires') { $exp = $p[1] } }
  try {
    $fname = "nexus-$mid-$fid.zip"; $ver = ''
    try {
      $fi = FromJson (Invoke-Http 'GET' "https://api.nexusmods.com/v1/games/$GameDomain/mods/$mid/files/$fid.json" $null (Nexus-Headers))
      $fn = [string](G $fi 'file_name'); if ($fn) { $fname = $fn }
      $ver = [string](G $fi 'version')
    } catch { Log "nxm file info: $($_.Exception.Message)" }
    $q = ''; if ($key) { $q = "?key=$([Uri]::EscapeDataString($key))&expires=$exp" }
    $links = FromJson (Invoke-Http 'GET' "https://api.nexusmods.com/v1/games/$GameDomain/mods/$mid/files/$fid/download_link.json$q" $null (Nexus-Headers))
    $uri = [string](G $links[0] 'URI')
    if (-not $uri) { throw 'Nexus gave no download address.' }
    $dir = Join-Path $DataDir 'downloads'; New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $dest = Join-Path $dir (Safe-Name $fname)
    if (-not [IO.Path]::GetExtension($dest)) { $dest += '.zip' }
    $job['file'] = $dest
    Start-Transfer $uri $dest $job $mid $ver
  } catch { Set-Job $job 'failed' ("Download failed: " + $_.Exception.Message) }
}

$script:Seen = @{}
function Check-Downloads {
  # transfers started from nxm links
  for ($i = $script:Transfers.Count - 1; $i -ge 0; $i--) {
    $t = $script:Transfers[$i]
    if ($t.sync.total -gt 0) { $t.job['progress'] = [int](100 * $t.sync.got / $t.sync.total) }
    if ($t.sync.done) {
      try { $t.ps.EndInvoke($t.handle) | Out-Null } catch {}
      $t.ps.Dispose(); $script:Transfers.RemoveAt($i)
      if ($t.sync.error) { Set-Job $t.job 'failed' ("Download failed: " + $t.sync.error) }
      else { [void](Run-Install $t.dest $t.nexusId $t.ver $t.job) }
    }
  }
  # files saved by the browser into Downloads
  if (-not $script:DlDir -or -not (Test-Path -LiteralPath $script:DlDir)) { return }
  $pending = $State['pending']
  $auto = [bool](G $Settings 'autoInstallAll')
  if ($pending.Count -eq 0 -and -not $auto) { return }
  $since = $StartTime.AddMinutes(-1)
  foreach ($p in $pending) { $ps0 = [datetime]::Parse([string](G $p 'since'), $Inv).AddMinutes(-1); if ($ps0 -lt $since) { $since = $ps0 } }
  $files = @(Get-ChildItem -LiteralPath $script:DlDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.zip', '.rar', '.7z') -and $_.LastWriteTime -gt $since })
  foreach ($f in $files) {
    $pk = $f.FullName + '|' + $f.Length + '|' + $f.LastWriteTimeUtc.Ticks
    if ($State['processed'].ContainsKey($pk)) { continue }
    $mhp = Find-ModHubPending $f
    if ($mhp) {
      $prev = $script:Seen[$f.FullName]; $script:Seen[$f.FullName] = $f.Length
      if ($null -eq $prev -or $prev -ne $f.Length) { continue }
      try { $fs = [IO.File]::Open($f.FullName, 'Open', 'Read', 'None'); $fs.Close() } catch { continue }
      $State['processed'][$pk] = (Get-Date).ToString('o')
      $jid = [string](G $mhp 'job'); $job = $null; foreach ($j in $State['jobs']) { if ((G $j 'id') -eq $jid) { $job = $j } }
      [void]$pending.Remove($mhp)
      if (-not $job) { $job = New-Job $f.Name '' 'installing' }
      $src = $f.FullName
      $want = [string](G $mhp 'modhubFile')
      if ($f.BaseName -ne $want) {
        # the browser added " (1)": install it under the mod's real name, or the game would not know it
        $dir = Join-Path $DataDir 'work\modhub'; New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $src = Join-Path $dir ($want + '.zip'); Copy-Item -LiteralPath $f.FullName -Destination $src -Force
      }
      $job['file'] = $src
      [void](Run-Install $src 0 ([string](G $mhp 'modhubVersion')) $job)
      $script:StateDirty = $true
      continue
    }
    $nx = Parse-NexusName $f.BaseName
    if (-not $nx) { continue }
    $match = $null
    foreach ($p in $pending) { $pg = [string](G $p 'game'); if ($pg -and $pg -ne $script:Cur.id) { continue }; if ([int](G $p 'id') -eq $nx.id -and $f.LastWriteTime -gt [datetime]::Parse([string](G $p 'since'), $Inv).AddMinutes(-1)) { $match = $p } }
    if (-not $match -and -not ($auto -and $script:CatalogById.ContainsKey($nx.id) -and $f.LastWriteTime -gt $StartTime)) { continue }
    # wait until the browser has finished writing it
    $prev = $script:Seen[$f.FullName]
    $script:Seen[$f.FullName] = $f.Length
    if ($null -eq $prev -or $prev -ne $f.Length) { continue }
    try { $fs = [IO.File]::Open($f.FullName, 'Open', 'Read', 'None'); $fs.Close() } catch { continue }
    $State['processed'][$pk] = (Get-Date).ToString('o')
    $job = $null
    if ($match) {
      $jid = [string](G $match 'job')
      foreach ($j in $State['jobs']) { if ((G $j 'id') -eq $jid) { $job = $j } }
      [void]$pending.Remove($match)
    }
    if (-not $job) { $job = New-Job $nx.name '' 'installing'; $job['nexusId'] = $nx.id }
    $job['title'] = $nx.name; $job['file'] = $f.FullName
    [void](Run-Install $f.FullName $nx.id $nx.version $job)
    $script:StateDirty = $true
  }
  # forget old waits (2 hours)
  for ($i = $pending.Count - 1; $i -ge 0; $i--) {
    $p = $pending[$i]
    if (((Get-Date) - [datetime]::Parse([string](G $p 'since'), $Inv)).TotalHours -gt 2) {
      $jid = [string](G $p 'job'); foreach ($j in $State['jobs']) { if ((G $j 'id') -eq $jid -and (G $j 'state') -eq 'waiting') { Set-Job $j 'failed' 'No download arrived within 2 hours. Press INSTALL again to retry.' } }
      $pending.RemoveAt($i); $script:StateDirty = $true
    }
  }
}

function Run-Deferred {
  if (Game-Running) { return }
  foreach ($j in @($State['jobs'])) {
    $jg = [string](G $j 'game'); if ($jg -and $jg -ne $script:Cur.id) { continue }
    if ((G $j 'state') -eq 'deferred') {
      $f = [string](G $j 'file')
      if ($f -and (Test-Path -LiteralPath $f)) { [void](Run-Install $f ([int](G $j 'nexusId')) ([string](G $j 'version')) $j) }
      else { Set-Job $j 'failed' 'The downloaded file is gone.' }
    }
  }
}

function Find-InDownloads([int]$id) {
  $best = $null
  foreach ($dir in @($script:DlDir, (Join-Path $DataDir 'downloads'))) {
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
    foreach ($f in (Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.zip', '.rar', '.7z') })) {
      $nx = Parse-NexusName $f.BaseName
      if ($nx -and $nx.id -eq $id) { if (-not $best -or $f.LastWriteTime -gt $best.LastWriteTime) { $best = $f } }
    }
  }
  return $best
}

function Check-Updates {
  Refresh-Catalog $true
  $State['lastUpdateCheck'] = (Get-Date).ToString('o'); $script:StateDirty = $true
  $mods = Get-Mods $true
  $ups = @($mods | Where-Object { $_.nexus -eq 'update' })
  if ($ups.Count -gt 0) {
    $names = ($ups | ForEach-Object { $_.name }) -join ', '
    Add-Message ('updates-' + (($ups | ForEach-Object { "$($_.nexusId)" }) -join '-') + '-' + (Get-Date).ToString('yyyyMMdd')) 'info' "Updates on Nexus ($($ups.Count))" "New versions: $names. Open INSTALLED and press UPDATE."
  }
}

# ------------------------------------------------------------------ Nexus link handler (registry, this Windows user only)
function Set-NxmHandler([bool]$on) {
  $k = 'HKCU:\Software\Classes\nxm'
  $cmd = "`"$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -ExecutionPolicy Bypass -File `"$AppDir\fmm.ps1`" -Nxm `"%1`""
  if ($on) {
    $prev = ''
    try { $prev = (Get-ItemProperty -Path "$k\shell\open\command" -ErrorAction Stop).'(default)' } catch {}
    if ($prev -and $prev -ne $cmd) { $State['nxmPrevious'] = $prev; $script:StateDirty = $true }
    New-Item -Path "$k\shell\open\command" -Force | Out-Null
    Set-ItemProperty -Path $k -Name '(default)' -Value 'URL:NXM Protocol'
    Set-ItemProperty -Path $k -Name 'URL Protocol' -Value ''
    Set-ItemProperty -Path "$k\shell\open\command" -Name '(default)' -Value $cmd
  } else {
    $prev = [string](G $State 'nxmPrevious')
    if ($prev) { Set-ItemProperty -Path "$k\shell\open\command" -Name '(default)' -Value $prev }
    else {
      try { $cur = (Get-ItemProperty -Path "$k\shell\open\command" -ErrorAction Stop).'(default)'; if ($cur -eq $cmd) { Remove-Item -Path $k -Recurse -Force } } catch {}
    }
  }
}

# ------------------------------------------------------------------ multiplayer: share my mods / match a host
$script:HashCache = @{}
function Get-ContentHash([string]$path) {
  try {
    $it = Get-Item -LiteralPath $path
    $files = New-Object System.Collections.ArrayList
    if ($it.PSIsContainer) {
      $base = $it.FullName.TrimEnd('\') + '\'
      foreach ($f in (Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue)) { if ($f.Name -in $script:NoiseFiles -and $f.DirectoryName.TrimEnd('\') -eq $it.FullName.TrimEnd('\')) { continue }; [void]$files.Add(@{ rel = $f.FullName.Substring($base.Length).Replace('\', '/').ToLowerInvariant(); full = $f.FullName; len = $f.Length; t = $f.LastWriteTimeUtc.Ticks }) }
    } else { [void]$files.Add(@{ rel = $it.Name.ToLowerInvariant(); full = $it.FullName; len = $it.Length; t = $it.LastWriteTimeUtc.Ticks }) }
    $sorted = @($files | Sort-Object { $_.rel })
    $key = $path + '|' + (($sorted | ForEach-Object { "$($_.rel):$($_.len):$($_.t)" }) -join '|')
    if ($script:HashCache.ContainsKey($key)) { return $script:HashCache[$key] }
    $sha = [Security.Cryptography.SHA1]::Create()
    $buf = New-Object byte[] 1048576
    foreach ($f in $sorted) {
      $nb = $Utf8.GetBytes($f.rel + "`n"); [void]$sha.TransformBlock($nb, 0, $nb.Length, $null, 0)
      $fs = New-Object IO.FileStream($f.full, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
      try { while (($n = $fs.Read($buf, 0, $buf.Length)) -gt 0) { [void]$sha.TransformBlock($buf, 0, $n, $null, 0) } } finally { $fs.Close() }
    }
    [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
    $h = (($sha.Hash[0..5] | ForEach-Object { $_.ToString('x2') }) -join '')
    $script:HashCache[$key] = $h
    return $h
  } catch { Log "hash $path : $($_.Exception.Message)"; return '' }
}

function Pack-Code([string]$s) {
  $b = $Utf8.GetBytes($s); $ms = New-Object IO.MemoryStream
  $ds = New-Object IO.Compression.DeflateStream($ms, [IO.Compression.CompressionMode]::Compress)
  $ds.Write($b, 0, $b.Length); $ds.Close()
  return 'FMM1-' + [Convert]::ToBase64String($ms.ToArray()).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function Unpack-Code([string]$c) {
  $c = ($c -replace '\s', '')
  $i = $c.IndexOf('FMM1-')
  if ($i -lt 0) { throw 'That is not a FREEDOM Mod Manager code (it starts with FMM1-).' }
  $c = $c.Substring($i + 5).Replace('-', '+').Replace('_', '/')
  while ($c.Length % 4) { $c += '=' }
  try {
    $ms = New-Object IO.MemoryStream(, [Convert]::FromBase64String($c))
    $ds = New-Object IO.Compression.DeflateStream($ms, [IO.Compression.CompressionMode]::Decompress)
    $sr = New-Object IO.StreamReader($ds, [Text.Encoding]::UTF8); $t = $sr.ReadToEnd(); $sr.Close()
  } catch { throw 'The code is cut off or broken: copy all of it again.' }
  $o = FromJson $t
  if (-not ($o -is [System.Collections.IDictionary])) { throw 'The code is broken.' }
  return ,$o
}

# Joining is checked in two ways. Mods in the game's own format (profile and Workshop) are synced by the game: it gets
# the host's and turns the player's own off for that session. The game's own data files are only compared, and a
# difference is "your game data differs from the host's". Loader mods change those files (through the loader), so they
# are what has to match: an override folder or [[site_edit]]. (Seen 2026-12-16: updating mods that only add files did
# not change the game's data stamp.)
function Test-ChangesData($e) {
  if ($e.where -ne 'game') { return $false }
  if ($e.zip) { return $false }
  foreach ($d in (Find-ModDirs $e.path)) {
    if (Test-Path -LiteralPath (Join-Path $d 'override')) { return $true }
    $tf = Join-Path $d 'mod.toml'
    if ((Test-Path -LiteralPath $tf) -and [IO.File]::ReadAllText($tf) -match '(?m)^\s*\[\[site_edit\]\]') { return $true }
  }
  return $false
}

function Api-Share {
  $llog = Get-LoaderLog
  $mods = Get-Mods $true
  $list = New-Object System.Collections.ArrayList
  foreach ($e in $mods) {
    if ($e.core -or -not $e.enabled -or $e['site']) { continue }
    if ($e.where -eq 'game' -and (Test-LoaderFiles $e.path)) { continue }   # old loader files, not a mod
    $sid = [int]$e.nexusId; if ($sid -le 0 -and $e.match) { $sid = [int]$e.match.id }
    if ($sid -eq $LoaderNexusId) { $sid = 0 }   # a mod linked to the loader's page by mistake
    $hm = @{ n = $e.name; i = $sid; v = $(if ($e.nexusVersion) { $e.nexusVersion } else { [string]$e.version }); k = $e.key; w = $(if ($e.where -in @('profile', 'workshop')) { 'p' } else { 'g' }); m = @($e.mods); h = (Get-ContentHash $e.path); x = [int]($sid -le 0) }
    if ($e['workshopItem']) { $hm['ws'] = [string]$e['workshopItem'] }
    if (Test-ChangesData $e) { $hm['d'] = 1 }
    if ($e.where -eq 'profile') { $src = Get-LoaderSource $e.path; if ($null -ne $src) { $hm['lc'] = $src } }   # made by the mod loader from a loader mod
    [void]$list.Add($hm)
  }
  $myLoader = $llog.version
  $ldll = if ($script:GameDir) { Join-Path $script:GameDir 'version.dll' } else { '' }
  if ($ldll -and (Test-Path -LiteralPath $ldll)) { $dv = Get-LoaderVersionOf $ldll; if ($dv) { $myLoader = [string]$dv } }
  $obj = @{ a = $AppVersion; g = $llog.build; gv = $llog.gameVersion; l = $myLoader; t = (Get-Date).ToString('yyyy-MM-dd HH:mm'); s = (Get-DataStamp); mods = $list }
  return @{ ok = $true; code = (Pack-Code (ToJson $obj)); count = $list.Count; game = "$($llog.gameVersion) $($llog.build)"; loader = $myLoader }
}

# the local mod for one of the host's mods. $used: keys already matched to another of the host's mods
# (one Nexus download can be two mods: a loader part in <game>\mods and a game part in the profile)
function Find-Local($mods, $hm, $used) {
  if (-not $used) { $used = @{} }
  $id = [int](G $hm 'i'); $key = [string](G $hm 'k'); $w = [string](G $hm 'w')
  $names = @(G $hm 'm')
  $free = @($mods | Where-Object { -not $_.core -and -not $used.ContainsKey($_.key) })
  $isP = { param($e) $e.where -in @('profile', 'workshop') }
  $sameSide = @($free | Where-Object { ($w -eq 'p') -eq (& $isP $_) })
  # same folder on the same side first: the surest match
  foreach ($e in $sameSide) { if ($e.key -ieq $key) { return $e } }
  if ($id -gt 0) {
    foreach ($set in @($sameSide, $free)) {
      foreach ($e in $set) { if ($e.nexusId -eq $id) { return $e } }
      foreach ($e in $set) { if ($e.nexusId -le 0 -and $e.match -and [int]$e.match.id -eq $id) { return $e } }
    }
  }
  # a Steam Workshop mod: the subscription first, then a copy of it from a friend's pack
  $ws = [string](G $hm 'ws')
  if ($ws) {
    foreach ($e in $free) { if ($e.where -eq 'workshop' -and -not $e['site'] -and [string]$e['workshopItem'] -eq $ws) { return $e } }
    foreach ($e in $free) { if ($e.where -eq 'profile' -and [string]$e['workshopItem'] -eq $ws) { return $e } }
  }
  foreach ($e in $free) { if ($e.key -ieq $key) { return $e } }
  foreach ($e in $sameSide) {
    if ($e['site']) { continue }
    foreach ($n in $names) { if ($n -and $e.mods.Contains([string]$n)) { return $e } }
  }
  return $null
}

function Api-Match([string]$code) {
  $h = Unpack-Code $code
  Refresh-Catalog $false
  $llog = Get-LoaderLog
  $mods = Get-Mods $true
  $items = New-Object System.Collections.ArrayList
  $used = @{}
  $hostGame = [string](G $h 'g'); $hostLoader = [string](G $h 'l')
  $top = New-Object System.Collections.ArrayList
  if ($hostGame -and $llog.build -and $hostGame -ne $llog.build) { [void]$top.Add(@{ bad = $true; text = "The host's game is build $hostGame, yours is $($llog.build). Everyone needs the same game version: update Dirt Town in Steam (or switch to the same Steam branch)." }) }
  elseif ($hostGame) { [void]$top.Add(@{ bad = $false; text = "Same game version as the host ($([string](G $h 'gv')) $hostGame)." }) }
  if ($hostLoader) {
    # the loader next to dirttown.exe now (its log only changes at the next game start)
    $myLoader = $llog.version
    $ldll = if ($script:GameDir) { Join-Path $script:GameDir 'version.dll' } else { '' }
    if ($ldll -and (Test-Path -LiteralPath $ldll)) { $dv = Get-LoaderVersionOf $ldll; if ($dv) { $myLoader = [string]$dv } } elseif ($ldll) { $myLoader = '' }
    if (-not $myLoader) { [void]$top.Add(@{ bad = $true; text = "The host uses Dirt Town Mod Loader $hostLoader and you have none."; loader = $hostLoader }) }
    elseif ((Compare-Ver $hostLoader $myLoader) -ne 0) { [void]$top.Add(@{ bad = $true; text = "The host uses Dirt Town Mod Loader $hostLoader, you have $myLoader. Use the same version."; loader = $hostLoader }) }
    else { [void]$top.Add(@{ bad = $false; text = "Same mod loader as the host ($hostLoader)." }) }
  }
  $hostStamp = [string](G $h 's'); $myStamp = if ($hostStamp) { Get-DataStamp } else { '' }
  if ($hostStamp -and $myStamp) {
    if ($hostStamp -eq $myStamp) { [void]$top.Add(@{ bad = $false; text = 'Your game data is the same as the host''s: Dirt Town should let you join.' }) }
    else { [void]$top.Add(@{ bad = $true; text = 'Your game data is not the same as the host''s: Dirt Town will say "your game data differs". Fix the mods marked "can stop you joining", or install the host''s pack.' }) }
  }
  foreach ($hm in (G $h 'mods')) {
    $id = [int](G $hm 'i')
    if ($id -eq $LoaderNexusId) {
      # the loader is checked above; a mod folder with the loader's Nexus number is an old loader copy or a wrong link
      if ([string](G $hm 'k') -match '(?i)^g:_?mod_loader$') { continue }
      $id = 0; $hm['i'] = 0
    }
    if ($id -le 0) { $g = Find-NexusMatch @{ name = [string](G $hm 'n'); mods = @(G $hm 'm') }; if ($g) { $id = [int]$g.id; $hm['i'] = $id } }
    $e = Find-Local $mods $hm $used
    $hv = [string](G $hm 'v')
    $ws = [string](G $hm 'ws'); $lc = G $hm 'lc'
    $it = @{ name = [string](G $hm 'n'); nexusId = $id; hostVersion = $hv; localVersion = ''; key = ''; state = 'ok'; text = 'Same as the host'; strict = ([string](G $hm 'w') -eq 'p'); workshopId = $ws }
    if (-not $e -and $ws) {
      $it.state = 'missing'; $it.text = 'A Steam Workshop mod you are not subscribed to. Subscribe to it in Steam (the game copies it in at its next start), or install the host''s pack.'
    } elseif (-not $e -and $null -ne $lc) {
      $srcE = $null; if ($lc) { $srcE = $mods | Where-Object { $_.where -eq 'game' -and $_.enabled -and [string]$_.folder -ieq [string]$lc } | Select-Object -First 1 }
      $hmNames = G $hm 'm'; $hmNames = @($hmNames)
      $made = $srcE -and $srcE.Contains('copies') -and @($srcE['copies'] | Where-Object { $hmNames -contains $_.folder -or $hmNames -contains $_.modId }).Count -gt 0
      if ($made) { $it.state = 'ok'; $it.text = "Made by the mod loader from '$lc'" }
      elseif ($srcE) { $it.state = 'auto'; $it.text = "The mod loader makes this from the loader mod '$lc' when the game starts." }
      else { $it.state = 'missing'; $it.text = "The mod loader makes this from the host's loader mod$(if ($lc) { " '$lc'" }). Install that one (it is in this list) and start the game once." }
    } elseif (-not $e -and [string](G $hm 'w') -eq 'p') {
      $it.state = 'missing'; $it.text = 'One of the game''s own mods the host has and you do not. The game is meant to bring it along when you join; if it says your game data differs, install the host''s pack.'
    } elseif (-not $e) {
      $it.state = 'missing'
      $it.text = if ($id -gt 0) { "You do not have it. Install version $hv from Nexus." } else { 'You do not have it, and it is not on Nexus: ask the host to press ''Pack mods for friends'' and send you the zip, then press Install the host''s pack.' }
    } else {
      $used[$e.key] = $true
      $lv = if ($e.nexusVersion) { $e.nexusVersion } else { [string]$e.version }
      $it.localVersion = $lv; $it.key = $e.key
      if ($e.nexusId -gt 0 -and $id -le 0) { $it.nexusId = $e.nexusId }
      $c = Compare-Ver $lv $hv
      if (-not $e.enabled) { $it.state = 'off'; $it.text = 'You have it, but it is switched off.' }
      elseif ($lv -ne $hv -and $c -ne 0) {
        $it.state = 'version'
        $it.text = if ($c -eq 1) { "You have version $lv, the host has ${hv}: the host should update it (or you install $hv)." } else { "You have version $lv, the host has $hv. Update it." }
      } else {
        $hh = [string](G $hm 'h')
        if ($hh) { $mine = Get-ContentHash $e.path; if ($mine -and $mine -ne $hh) { $it.state = 'files'; $it.text = 'Same version, but the files are not the same (changed or a different download). Reinstall it, or copy the host''s files.' } }
      }
    }
    if ([string](G $hm 'w') -eq 'p') {
      if ($it.state -notin @('ok', 'auto')) { $it.state = 'auto'; $it.text = 'The game takes care of this one: it gets the host''s copy when you join.' }
    } elseif ($it.state -ne 'ok' -and ([int](G $hm 'd') -eq 1 -or ($e -and (Test-ChangesData $e)))) {
      $it.blocks = $true; $it.text = 'Can stop you joining: it changes the game''s files. ' + $it.text
    }
    [void]$items.Add($it)
  }
  foreach ($e in $mods) {
    if ($e.core -or -not $e.enabled -or $used.ContainsKey($e.key) -or $e['site']) { continue }
    # a copy the mod loader makes from a loader mod comes and goes with that loader mod
    if ($e.where -eq 'profile' -and $null -ne (Get-LoaderSource $e.path)) { continue }
    $lv = if ($e.nexusVersion) { $e.nexusVersion } else { [string]$e.version }
    if ($e.where -in @('profile', 'workshop')) {
      [void]$items.Add(@{ name = $e.name; nexusId = $e.nexusId; hostVersion = ''; localVersion = $lv; key = ''; state = 'auto'; strict = $true; text = 'Only you have this one. The game turns it off by itself while you play with the host.' })
      continue
    }
    $blocks = Test-ChangesData $e
    [void]$items.Add(@{ name = $e.name; nexusId = $e.nexusId; hostVersion = ''; localVersion = $lv; key = $e.key; state = 'extra'; strict = $false; blocks = $blocks
        text = $(if ($blocks) { 'Can stop you joining: it changes the game''s files. ' } else { '' }) + 'The host does not have it. Switch it off to play exactly like the host.' })
  }
  $bad = @($items | Where-Object { $_.state -notin @('ok', 'auto') }).Count + @($top | Where-Object { $_.bad }).Count
  return @{ ok = $true; items = $items; top = $top; problems = $bad; blocking = @($items | Where-Object { $_['blocks'] }).Count; hostCount = @(G $h 'mods').Count; made = [string](G $h 't') }
}

# an old copy of the mod loader's own files (mods\mod_loader with loader\version.dll): not a mod, never packed or installed from a pack
function Test-LoaderFiles([string]$path) {
  if (-not (Test-Path -LiteralPath $path -PathType Container)) { return $false }
  if ((Split-Path -Leaf $path).TrimStart('_') -ieq 'mod_loader') { return $true }
  foreach ($c in @($path, (Join-Path $path 'loader'))) { if (Test-Path -LiteralPath (Join-Path $c 'version.dll')) { if (Is-LoaderPackage $c) { return $true } } }
  return $false
}

# a zip with forward slashes in its names (ZipFile.CreateFromDirectory on Windows PowerShell 5.1 writes backslashes)
function New-ZipFromDir([string]$dir, [string]$out) {
  $base = (Get-Item -LiteralPath $dir).FullName.TrimEnd('\') + '\'
  $fs = New-Object IO.FileStream($out, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite)
  try {
    $zip = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create)
    try {
      foreach ($f in (Get-ChildItem -LiteralPath $dir -Recurse -File -Force)) {
        $rel = $f.FullName.Substring($base.Length).Replace('\', '/')
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f.FullName, $rel, [IO.Compression.CompressionLevel]::Optimal)
      }
    } finally { $zip.Dispose() }
  } finally { $fs.Dispose() }
}

# pack layout (fmm-pack.json v 2):
#   game\<folder>       mods for the Dirt Town Mod Loader  -> <game>\mods
#   profile\<folder>    the game's own mods                -> <profile>\mods
#   workshop\<item id>  Steam Workshop mods (without the game's installed.stamp) -> <profile>\mods\<mod id>
# Copies the loader makes from a loader mod's official\ folder are left out: the loader makes them again from the loader mod.
function Api-Pack {
  $mods = Get-Mods $true
  $sel = New-Object System.Collections.ArrayList
  foreach ($e in $mods) {
    if ($e.core -or -not $e.enabled -or $e['site']) { continue }
    if ($e.where -eq 'profile' -and $null -ne (Get-LoaderSource $e.path)) { continue }
    if ($e.where -eq 'game' -and (Test-LoaderFiles $e.path)) { continue }   # an old copy of the mod loader itself, not a mod
    [void]$sel.Add($e)
  }
  if ($sel.Count -eq 0) { return @{ ok = $true; message = 'You have no mods on: nothing to pack.' } }
  if (-not $script:DlDir -or -not (Test-Path -LiteralPath $script:DlDir)) { throw 'Your Downloads folder was not found.' }
  $work = Join-Path $DataDir ('work\pack-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
  try {
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    $items = New-Object System.Collections.ArrayList
    $nWs = 0; $nNx = 0
    foreach ($e in $sel) {
      if ($e.where -eq 'workshop') {
        $sub = 'workshop'; $folder = [string]$e['workshopItem']; $nWs++
      } else {
        $sub = if ($e.where -eq 'profile') { 'profile' } else { 'game' }; $folder = $e.folder
      }
      if ($e.nexusId -gt 0) { $nNx++ }
      $dst = Join-Path (Join-Path $work $sub) $folder
      New-Item -ItemType Directory -Path (Split-Path -Parent $dst) -Force | Out-Null
      if ($e.zip) { Copy-Item -LiteralPath $e.path -Destination $dst -Force } else { Copy-Dir $e.path $dst }
      if ($sub -eq 'workshop') { foreach ($nf in $script:NoiseFiles) { $p = Join-Path $dst $nf; if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force } } }
      [void]$items.Add(@{ name = $e.name; where = $sub; folder = $folder; nexusId = [int]$e.nexusId; nexusVersion = [string]$e.nexusVersion; workshopId = [string]$e['workshopItem']; modId = [string]$e['modId']; version = [string]$e.version })
    }
    $names = @($sel | ForEach-Object { $_.name })
    $ldll = if ($script:GameDir) { Join-Path $script:GameDir 'version.dll' } else { '' }
    $lver = if ($ldll -and (Test-Path -LiteralPath $ldll)) { [string](Get-LoaderVersionOf $ldll) } else { '' }
    [IO.File]::WriteAllText((Join-Path $work 'fmm-pack.json'), (ToJson @{ v = 2; loader = $lver; made = (Get-Date).ToString('o'); by = "$AppName $AppVersion"; mods = $names; items = $items }), $Utf8)
    [IO.File]::WriteAllText((Join-Path $work 'HOW TO INSTALL.txt'), "Mods shared from a friend's Dirt Town.`r`nIn FREEDOM Mod Manager $AppVersion or newer: MULTIPLAYER > paste the host's code > Compare > press 'Install the host's pack' and pick this file.`r`nOr: INSTALLED > Install from file. Or drop this zip on the manager's window.`r`nSteam Workshop mods are in it too (folder workshop): subscribing to them in Steam works as well, and keeps them updated.`r`n", $Utf8)
    $out = Join-Path $script:DlDir ('Dirt Town mods from a friend ' + (Get-Date).ToString('yyyy-MM-dd HHmm') + '.zip')
    if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force }
    New-ZipFromDir $work $out
    $size = (Get-Item -LiteralPath $out).Length
    Open-Path $out $true
    $mb = [Math]::Round($size / 1MB, 1)
    $msg = "Packed $($names.Count) mod(s) ($nNx from Nexus, $nWs from the Steam Workshop): $($names -join ', '). It is in your Downloads folder: $mb MB. Send that zip to your friends."
    if ($size -gt 10MB) { $msg += ' It is bigger than Discord''s free upload limit (10 MB): use Google Drive, OneDrive or similar to send it.' }
    return @{ ok = $true; message = $msg; file = $out }
  } finally { try { Remove-Item -LiteralPath $work -Recurse -Force } catch {} }
}

# Playing with only the host's mods. Dirt Town turns the player's own-format mods off by itself when joining, but not
# loader mods (<game>\mods). Those move, untouched, to <game>\mods_mine; "Back to my mods" swaps them back and keeps
# the host's in <game>\mods_host for the next time. Same drive, so moving is instant and nothing is copied or deleted.
function Get-HostDirs { return @{ mine = (Join-Path $script:GameDir 'mods_mine'); host = (Join-Path $script:GameDir 'mods_host') } }

function Get-HostMode {
  if ($script:Cur.kind -ne 'dirttown' -or -not $script:GameDir) { return @{ on = $false; mine = 0; saved = 0 } }
  $d = Get-HostDirs
  $cnt = { param($p) if (Test-Path -LiteralPath $p) { @(Get-ChildItem -LiteralPath $p -Force).Count } else { 0 } }
  $mine = & $cnt $d.mine
  return @{ on = ($mine -gt 0 -or [bool](G $State 'hostMode')); mine = $mine; saved = (& $cnt $d.host) }
}

function Move-Mods($paths, [string]$to) {
  New-Item -ItemType Directory -Path $to -Force | Out-Null
  foreach ($p in $paths) {
    if (-not (Test-Path -LiteralPath $p)) { continue }
    $dst = Join-Path $to (Split-Path -Leaf $p)
    if (Test-Path -LiteralPath $dst) { Remove-ToBin $dst }
    Move-Item -LiteralPath $p -Destination $dst
  }
}

# $keep: keys of loader mods that are the same as the host's. $useSaved: bring the host's mods from last time back.
function Enter-HostMode($keep, [bool]$useSaved) {
  if ($script:Cur.kind -ne 'dirttown' -or -not $script:GameMods) { throw 'The Dirt Town game folder was not found. Set it in Settings, then try again.' }
  if (Game-Running) { throw 'Close Dirt Town first: the game is using the mods.' }
  $d = Get-HostDirs
  $hm = G $State 'hostMode'
  if ((Get-HostMode).on) {
    # already playing with a host's mods: the ones from that host make room, the player's own stay where they are
    $old = New-Object System.Collections.ArrayList
    # mods of the player's own that were kept (the same as the last host's) go aside with the rest of theirs
    if (-not $hm) { $hm = @{ since = (Get-Date).ToString('o'); links = @{}; keep = @() }; $State['hostMode'] = $hm }
    $own = @{}; $kl = G $hm 'keep'; foreach ($k in @($kl)) { if ($k) { $own[[string]$k] = $true } }
    $mineToo = New-Object System.Collections.ArrayList
    foreach ($e in (Get-Mods $true)) { if ($e.where -eq 'game' -and -not $e.core -and -not $keep.ContainsKey($e.key)) { if ($own.ContainsKey($e.key)) { [void]$mineToo.Add($e) } else { [void]$old.Add($e) } } }
    foreach ($e in $mineToo) { $lk = G $State['links'] $e.key; if ($lk) { $hm['links'][$e.key] = $lk }; [void]$own.Remove($e.key); [void]$State['links'].Remove($e.key) }
    $hm['keep'] = @($own.Keys)
    Save-State
    if ($mineToo.Count) { Move-Mods @($mineToo | ForEach-Object { $_.path }) $d.mine }
    if ($old.Count) { Move-Mods @($old | ForEach-Object { $_.path }) $d.host }
    foreach ($e in $old) { [void]$State['links'].Remove($e.key) }
    $script:Mods = $null; $script:StateDirty = $true
    return 0
  }
  $move = New-Object System.Collections.ArrayList; $links = @{}
  foreach ($e in (Get-Mods $true)) {
    if ($e.where -ne 'game' -or $e.core -or $keep.ContainsKey($e.key)) { continue }
    [void]$move.Add($e); $lk = G $State['links'] $e.key; if ($lk) { $links[$e.key] = $lk }
  }
  $State['hostMode'] = @{ since = (Get-Date).ToString('o'); links = $links; keep = @($keep.Keys) }
  Save-State
  Move-Mods @($move | ForEach-Object { $_.path }) $d.mine
  foreach ($e in $move) { [void]$State['links'].Remove($e.key) }
  if ($useSaved -and (Test-Path -LiteralPath $d.host)) {
    Move-Mods @(Get-ChildItem -LiteralPath $d.host -Force | Where-Object { -not (Test-Path -LiteralPath (Join-Path $script:GameMods $_.Name)) } | ForEach-Object { $_.FullName }) $script:GameMods
    $hl = G $State 'hostLinks'; if ($hl) { foreach ($k in @($hl.Keys)) { $State['links'][$k] = $hl[$k] } }
  }
  $script:Mods = $null; $script:StateDirty = $true
  Log "host's mods only: $($move.Count) loader mod(s) moved to $($d.mine)"
  return $move.Count
}

function Exit-HostMode {
  if (-not (Get-HostMode).on) { throw 'Your own mods are already in place.' }
  if (Game-Running) { throw 'Close Dirt Town first: the game is using the mods.' }
  $d = Get-HostDirs; $hm = G $State 'hostMode'
  $keep = @{}; $kl = G $hm 'keep'; foreach ($k in @($kl)) { if ($k) { $keep[[string]$k] = $true } }
  $out = New-Object System.Collections.ArrayList; $hl = @{}
  foreach ($e in (Get-Mods $true)) {
    if ($e.where -ne 'game' -or $e.core -or $keep.ContainsKey($e.key)) { continue }
    [void]$out.Add($e); $lk = G $State['links'] $e.key; if ($lk) { $hl[$e.key] = $lk }
  }
  if ($out.Count) {
    # only the latest host's mods are kept
    if (Test-Path -LiteralPath $d.host) { foreach ($x in (Get-ChildItem -LiteralPath $d.host -Force)) { Remove-ToBin $x.FullName } }
    Move-Mods @($out | ForEach-Object { $_.path }) $d.host
    foreach ($e in $out) { [void]$State['links'].Remove($e.key) }
    $State['hostLinks'] = $hl
  }
  $n = 0
  if (Test-Path -LiteralPath $d.mine) {
    $mine = @(Get-ChildItem -LiteralPath $d.mine -Force | ForEach-Object { $_.FullName }); $n = $mine.Count
    Move-Mods $mine $script:GameMods
    if (-not @(Get-ChildItem -LiteralPath $d.mine -Force).Count) { Remove-Item -LiteralPath $d.mine -Force }
  }
  $ml = G $hm 'links'; if ($ml) { foreach ($k in @($ml.Keys)) { $State['links'][$k] = $ml[$k] } }
  [void]$State.Remove('hostMode')
  $script:Mods = $null; $script:StateDirty = $true; Save-State
  Log "back to my mods: $n loader mod(s) back, $($out.Count) of the host's kept in $($d.host)"
  return @{ ok = $true; message = "Your $n loader mod(s) are back as they were. Start Dirt Town again to use them." }
}

function Api-HostMode([bool]$on, [string]$code) {
  if (-not $on) { return Exit-HostMode }
  $keep = @{}
  if ($code.Trim()) { foreach ($it in (Api-Match $code).items) { if ($it.state -eq 'ok' -and [string]$it.key -like 'g:*') { $keep[[string]$it.key] = $true } } }
  $saved = (Get-HostMode).saved -gt 0 -and -not $code.Trim()
  $n = Enter-HostMode $keep $saved
  $msg = "Moved $n of your loader mod(s) aside. Nothing is deleted: press Back to my mods when you are done."
  if ($keep.Count) { $msg += " Kept $($keep.Count) that are the same as the host's." }
  if ($saved) { $msg += ' Put back the host''s loader mods from last time.' } elseif (-not $code.Trim()) { $msg += ' If the host has loader mods on, install their pack too.' }
  return @{ ok = $true; message = $msg + ' Start Dirt Town again before you join.' }
}

# The fingerprint of the game's data Dirt Town compares when joining ("data stamp" in its log, written in sessions only).
# Only given when the loader mods have not changed since that run.
function Get-DataStamp {
  if (-not $script:ProfDir -or -not $script:GameMods -or -not (Test-Path -LiteralPath $script:GameMods)) { return '' }
  $changed = (Get-Item -LiteralPath $script:GameMods).LastWriteTime
  $x = Get-ExeBuild; if ($x.time -gt $changed) { $changed = $x.time }   # a stamp from before a Dirt Town update says nothing
  foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $script:ProfDir 'log') -Filter 'run.*.log' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 8)) {
    # the run has to have started after the last change (its start is in the name)
    $st = [datetime]::MinValue
    if ($f.Name -notmatch '^run\.(\d{8}-\d{6})\.' -or -not [datetime]::TryParseExact($matches[1], 'yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$st)) { continue }
    if ($st -lt $changed) { return '' }
    $sr = $null
    try {
      $sr = New-Object IO.StreamReader((New-Object IO.FileStream($f.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)))
      while ($null -ne ($l = $sr.ReadLine())) { if ($l -match '^data stamp: ([0-9a-f]{8,})') { return $matches[1] } }
    } catch {} finally { if ($sr) { $sr.Close() } }
  }
  return ''
}

# ------------------------------------------------------------------ Steam friends (app\steam.ps1 does the talking)
$SteamDir = Join-Path $DataDir 'steam'
$script:SteamJob = @{ mode = ''; proc = $null; out = ''; friend = ''; result = $null }
$script:SteamFriends = @{}          # id -> connect text, from the last list
$script:Answerer = $null; $script:MyCode = $null; $script:MyCodeNext = [datetime]::MinValue; $script:AnswerRetry = [datetime]::MinValue

function Start-SteamHelper([string]$mode, [string]$more) {
  if (-not $script:GameDir) { throw 'The Dirt Town game folder was not found. Set it in Settings, then try again.' }
  New-Item -ItemType Directory -Path $SteamDir -Force | Out-Null
  $a = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path $AppDir 'steam.ps1')`" -Mode $mode -GameDir `"$($script:GameDir.TrimEnd('\'))`" $more"
  return (Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $a -WindowStyle Hidden -PassThru)
}

function Stop-Answerer {
  if ($script:Answerer) { try { if (-not $script:Answerer.HasExited) { $script:Answerer.Kill() } } catch {}; $script:Answerer = $null }
}

# $to: a friend's id from the list, or '' for the list itself
function Start-SteamJob([string]$to) {
  $j = $script:SteamJob
  if ($j.proc -and -not $j.proc.HasExited) { throw 'Still asking Steam: one moment.' }
  $mode = 'list'; $more = ''
  if ($to) {
    if (-not $script:SteamFriends.ContainsKey($to)) { throw 'That friend is not in the list any more: press Find friends again.' }
    $mode = 'ask'; $more = "-To $to"
  }
  $out = Join-Path $SteamDir ([guid]::NewGuid().ToString('N') + '.json')
  $script:SteamJob = @{ mode = $mode; out = $out; friend = $to; result = $null; proc = (Start-SteamHelper $mode "-Out `"$out`" $more") }
  return @{ ok = $true }
}

function Get-SteamJob {
  $j = $script:SteamJob
  if (-not $j.mode) { return @{ ok = $true; busy = $false; mode = '' } }
  if (-not $j.result) {
    $ended = $j.proc.HasExited
    if (Test-Path -LiteralPath $j.out) {
      $r = FromJson ([IO.File]::ReadAllText($j.out)); try { Remove-Item -LiteralPath $j.out -Force } catch {}
      if (-not [bool](G $r 'ok')) {
        $e = [string](G $r 'error')
        if ($e -eq 'no answer') { $e = 'No answer. Your friend needs FREEDOM 1.8.6 or newer open, with Dirt Town running. Otherwise ask them for their code or pack.' }
        $j.result = @{ error = $e }
      } elseif ($j.mode -eq 'ask') { $j.result = @{ code = [string](G $r 'code') } }
      else {
        $script:SteamFriends = @{}; $list = New-Object System.Collections.ArrayList; $fr = G $r 'friends'
        foreach ($f in @($fr)) { if ($f) { $script:SteamFriends[[string](G $f 'id')] = [string](G $f 'connect'); [void]$list.Add(@{ id = [string](G $f 'id'); name = [string](G $f 'name'); hosting = [bool](G $f 'hosting') }) } }
        $j.result = @{ friends = $list }
      }
    } elseif ($ended) { $j.result = @{ error = 'The Steam helper stopped without an answer. Is Steam running?' } }
    else { return @{ ok = $true; busy = $true; mode = $j.mode; friend = $j.friend } }
  }
  return @{ ok = $true; busy = $false; mode = $j.mode; friend = $j.friend; result = $j.result }
}

function Api-SteamJoin([string]$id) {
  if (Game-Running) { throw 'Close Dirt Town first, then press Join.' }
  $c = [string]$script:SteamFriends[$id]
  if ($c -notmatch '^\+connect(_lobby)? \d{15,20}$') { throw 'That friend has no open game any more: press Find friends again.' }
  Start-Process ("steam://run/$SteamAppId//" + [Uri]::EscapeDataString($c) + '/')
  return @{ ok = $true; message = 'Starting Dirt Town to join your friend. Steam may ask if that is OK.' }
}

# every few seconds: while Dirt Town runs, keep this PC's code ready and let Steam friends' FREEDOMs ask for it
function Step-Answerer {
  $want = $script:Cur.kind -eq 'dirttown' -and $script:GameDir -and [bool](G $Settings 'shareCode') -and (Game-Running)
  if (-not $want) { if ($script:Answerer -or $script:MyCode) { Stop-Answerer; $script:MyCode = $null }; return }
  $cf = Join-Path $SteamDir 'mycode.txt'
  if (-not $script:MyCode) {
    New-Item -ItemType Directory -Path $SteamDir -Force | Out-Null
    $script:MyCode = Unpack-Code (Api-Share).code
    [IO.File]::WriteAllText($cf, (Pack-Code (ToJson $script:MyCode)), $Utf8)
    $script:MyCodeNext = (Get-Date).AddSeconds(30)
    Log 'share code ready for Steam friends'
  } elseif (-not [string](G $script:MyCode 's') -and (Get-Date) -ge $script:MyCodeNext) {
    # the game writes its data stamp when it starts hosting: add it to the code then
    $script:MyCodeNext = (Get-Date).AddSeconds(30)
    $st = Get-DataStamp
    if ($st) { $script:MyCode['s'] = $st; [IO.File]::WriteAllText($cf, (Pack-Code (ToJson $script:MyCode)), $Utf8) }
  }
  if ((-not $script:Answerer -or $script:Answerer.HasExited) -and (Get-Date) -ge $script:AnswerRetry) {
    $script:AnswerRetry = (Get-Date).AddSeconds(60)
    $script:Answerer = Start-SteamHelper 'answer' "-CodeFile `"$cf`" -ParentPid $PID"
  }
}

function Api-MatchFix([string]$code) {  $r = Api-Match $code
  $n = 0; $errs = New-Object System.Collections.ArrayList
  foreach ($it in $r.items) {
    if (($it.state -eq 'off' -or $it.state -eq 'extra') -and $it.key) {
      $e = Find-Entry $it.key
      if ($e) { try { Set-Enabled $e ($it.state -eq 'off'); $n++ } catch { [void]$errs.Add("$($e.name): $($_.Exception.Message)") } }
    }
  }
  $script:Mods = $null
  $msg = "Switched $n mod(s) to match the host."
  if ($errs.Count) { $msg += ' ' + ($errs -join ' ') }
  return @{ ok = ($errs.Count -eq 0); message = $msg }
}

# ------------------------------------------------------------------ is Slanger live? (reads each channel's public page)
$script:Live = [hashtable]::Synchronized(@{ busy = $false; twitch = $null; kick = $null; youtube = $null; tiktok = $null; time = '' })
$script:LivePs = $null
$script:LiveNext = [datetime]::MinValue
function Start-LiveCheck {
  if ($script:Live.busy) { return }
  if ($script:LivePs) { try { $script:LivePs.Dispose() } catch {}; $script:LivePs = $null }
  $script:Live.busy = $true
  $ps = [powershell]::Create()
  [void]$ps.AddScript({
      param($L)
      function Get-Page([string]$u) {
        try {
          [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
          $r = [Net.HttpWebRequest]::Create($u)
          $r.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36 FREEDOM-Mod-Manager'
          $r.Timeout = 8000; $r.ReadWriteTimeout = 8000; $r.Accept = 'text/html,application/json'
          $r.Headers['Accept-Language'] = 'en-US,en'
          $r.AutomaticDecompression = [Net.DecompressionMethods]::GZip -bor [Net.DecompressionMethods]::Deflate
          $resp = $r.GetResponse(); $sr = New-Object IO.StreamReader($resp.GetResponseStream()); $t = $sr.ReadToEnd(); $sr.Close(); $resp.Close()
          return $t
        } catch { return $null }
      }
      try {
        $t = Get-Page 'https://www.twitch.tv/freedomslanger'
        $L.twitch = if ($null -eq $t) { $null } else { [bool]($t -match '"isLiveBroadcast"\s*:\s*true') }
        $t = Get-Page 'https://kick.com/api/v2/channels/freedomslangergaming'
        $L.kick = if ($null -eq $t -or $t -notmatch '"livestream"') { $null } else { [bool]($t -notmatch '"livestream"\s*:\s*null') }
        $t = Get-Page 'https://www.youtube.com/@freedomslanger/live'
        $L.youtube = if ($null -eq $t) { $null } else { [bool]($t -match '"isLiveNow"\s*:\s*true') }
        $t = Get-Page 'https://www.tiktok.com/@freedomslangin/live'
        $L.tiktok = if ($null -eq $t -or $t -notmatch '(?i)liveroom') { $null } else { [bool]($t -match '"status"\s*:\s*2\b') }
        $L.time = (Get-Date).ToString('o')
      } finally { $L.busy = $false }
    }).AddArgument($script:Live)
  [void]$ps.BeginInvoke()
  $script:LivePs = $ps
}

# ------------------------------------------------------------------ new versions of FREEDOM itself (GitHub releases)
$AppRepo = 'ved5150/FREEDOM-Mod-Manager'
$AppReleases = "https://github.com/$AppRepo/releases/latest"
$script:AppUpd = [hashtable]::Synchronized(@{ busy = $false; latest = ''; url = ''; download = ''; digest = ''; size = 0L; notes = ''; time = ''; error = '' })
$script:QuitAt = $null
$script:AppUpdPs = $null; $script:AppUpdNext = [datetime]::MinValue; $script:AppUpdSeen = ''

function Start-AppUpdateCheck {
  if ($script:AppUpd.busy) { return }
  if ($script:AppUpdPs) { try { $script:AppUpdPs.Dispose() } catch {}; $script:AppUpdPs = $null }
  $script:AppUpd.busy = $true
  $ps = [powershell]::Create()
  [void]$ps.AddScript({
      param($U, $repo, $ua)
      try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $r = [Net.HttpWebRequest]::Create("https://api.github.com/repos/$repo/releases/latest")
        $r.UserAgent = $ua; $r.Accept = 'application/vnd.github+json'; $r.Timeout = 10000; $r.ReadWriteTimeout = 10000
        $resp = $r.GetResponse(); $sr = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8); $t = $sr.ReadToEnd(); $sr.Close(); $resp.Close()
        Add-Type -AssemblyName System.Web.Extensions
        $js = New-Object Web.Script.Serialization.JavaScriptSerializer; $js.MaxJsonLength = [int]::MaxValue
        $d = $js.DeserializeObject($t)
        $tag = [string]$d['tag_name']
        if ($tag -notmatch '^v?(\d+(\.\d+){1,3})$') { throw "Unexpected release tag '$tag'." }
        $U.latest = $matches[1]; $U.url = [string]$d['html_url']; $U.notes = [string]$d['body']; $U.download = ''
        $U.digest = ''; $U.size = 0
        foreach ($a in @($d['assets'])) { if ([string]$a['name'] -like '*.zip') { $U.download = [string]$a['browser_download_url']; $U.digest = [string]$a['digest']; $U.size = [long]$a['size']; break } }
        $U.error = ''
      } catch { $U.error = $_.Exception.Message }
      finally { $U.time = (Get-Date).ToString('o'); $U.busy = $false }
    }).AddArgument($script:AppUpd).AddArgument($AppRepo).AddArgument("FreedomsModManager/$AppVersion")
  [void]$ps.BeginInvoke()
  $script:AppUpdPs = $ps
}

function Test-NewerVersion([string]$a, [string]$b) {
  # true when version $a is newer than version $b
  try { return ([version]$a) -gt ([version]$b) } catch { return $false }
}

# called every few seconds: turns a finished check into a message once
function Update-AppUpdateNotice {
  $u = $script:AppUpd
  if ($u.busy -or -not $u.time -or $u.time -eq $script:AppUpdSeen) { return }
  $script:AppUpdSeen = $u.time
  if ($u.error) { Log "update check (GitHub): $($u.error)"; return }
  if (Test-NewerVersion $u.latest $AppVersion) {
    Log "update check: FREEDOM $($u.latest) is out (this is $AppVersion)"
    Add-Message ('app-update-' + $u.latest) 'info' "FREEDOM Mod Manager $($u.latest) is out" "You have $AppVersion. Press the green UPDATE button at the top: FREEDOM updates itself and opens again in a few seconds. Your settings and mods stay put."
    $script:StateDirty = $true
  }
}

function Get-AppUpdateState {
  $u = $script:AppUpd; $s = $script:SelfUpd
  $pct = 0; if ($s.total -gt 0) { $pct = [int](100 * $s.got / $s.total) }
  return @{ latest = [string]$u.latest; newer = [bool](Test-NewerVersion $u.latest $AppVersion); url = $(if ($u.url) { [string]$u.url } else { $AppReleases }); time = [string]$u.time; error = [string]$u.error; busy = [bool]$u.busy
    canInstall = [bool]($u.download -and (Test-NewerVersion $u.latest $AppVersion)); stage = [string]$s.stage; progress = $pct; stageError = [string]$s.error }
}

# ------------------------------------------------------------------ one-click update of FREEDOM itself
# 1. download the release zip from GitHub (background)  2. check it: GitHub's sha256, the right version, all the files
# 3. unpack it to data\update\new  4. a small helper waits until this copy has closed, puts the new files in place
#    (keeping a backup and data\ with your settings), and starts FREEDOM again; the open window reloads by itself.
$script:SelfUpd = [hashtable]::Synchronized(@{ stage = ''; error = ''; got = 0L; total = 0L; done = $false; version = ''; file = '' })
$script:SelfUpdPs = $null
$UpdDir = Join-Path $DataDir 'update'

function Start-SelfUpdate {
  $u = $script:AppUpd; $s = $script:SelfUpd
  if ($s.stage -in @('downloading', 'checking', 'restarting')) { return @{ ok = $true; message = 'The update is already on its way.' } }
  if (-not (Test-NewerVersion $u.latest $AppVersion)) { throw "This is already the newest FREEDOM ($AppVersion)." }
  $url = [string]$u.download
  if ($url -notmatch ('^https://github\.com/' + [regex]::Escape($AppRepo) + '/releases/download/v?[0-9.]+/[A-Za-z0-9._-]+\.zip$')) { throw 'The new version has no download FREEDOM trusts: get it from the download page instead.' }
  if ($script:Transfers.Count -gt 0) { throw 'A mod is still downloading: update FREEDOM when it is done.' }
  if (@($State['jobs'] | Where-Object { (G $_ 'state') -eq 'installing' }).Count) { throw 'A mod is still installing: update FREEDOM when it is done.' }
  New-Item -ItemType Directory -Path $UpdDir -Force | Out-Null
  $dest = Join-Path $UpdDir ('FREEDOM-' + $u.latest + '.zip')
  $s.stage = 'downloading'; $s.error = ''; $s.got = 0L; $s.total = [long]$u.size; $s.done = $false; $s.version = [string]$u.latest; $s.file = $dest
  if ($script:SelfUpdPs) { try { $script:SelfUpdPs.Dispose() } catch {} }
  $ps = [powershell]::Create()
  [void]$ps.AddScript({
      param($url, $dest, $S, $ua)
      try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $req = [Net.HttpWebRequest]::Create($url); $req.UserAgent = $ua; $req.Timeout = 30000; $req.ReadWriteTimeout = 60000
        $resp = $req.GetResponse(); if ($resp.ContentLength -gt 0) { $S.total = $resp.ContentLength }
        if ($resp.ResponseUri.Host -notmatch '(^|\.)github\.com$|(^|\.)githubusercontent\.com$') { throw "unexpected download host $($resp.ResponseUri.Host)" }
        $in = $resp.GetResponseStream(); $tmp = $dest + '.part'; $out = [IO.File]::Create($tmp)
        try { $buf = New-Object byte[] 131072; while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) { $out.Write($buf, 0, $n); $S.got += $n; if ($S.got -gt 200MB) { throw 'the download is far too big' } } }
        finally { $out.Close(); $in.Close(); $resp.Close() }
        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force }
        Move-Item -LiteralPath $tmp -Destination $dest
      } catch { $S.error = $_.Exception.Message } finally { $S.done = $true }
    }).AddArgument($url).AddArgument($dest).AddArgument($s).AddArgument("FreedomsModManager/$AppVersion")
  [void]$ps.BeginInvoke(); $script:SelfUpdPs = $ps
  Log "self-update: downloading $($u.latest) from $url"
  return @{ ok = $true; message = "Downloading FREEDOM $($u.latest)..." }
}

# called every few seconds: when the download is in, check it and hand over to the helper
function Step-SelfUpdate {
  $s = $script:SelfUpd
  if ($s.stage -ne 'downloading' -or -not $s.done) { return }
  if ($s.error) { $s.stage = 'failed'; $s.error = "Download failed: $($s.error)"; Log "self-update: $($s.error)"; return }
  $s.stage = 'checking'
  try {
    $file = [string]$s.file; $want = [string]$s.version
    $dg = [string]$script:AppUpd.digest
    if ($dg -match '^sha256:([0-9a-fA-F]{64})$') {
      $have = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
      if ($have -ne $matches[1].ToUpperInvariant()) { throw 'the file is not the one GitHub published (checksum differs)' }
    } elseif ($script:AppUpd.size -gt 0 -and (Get-Item -LiteralPath $file).Length -ne $script:AppUpd.size) { throw 'the file is not the size GitHub published' }
    $new = Join-Path $UpdDir 'new'
    if (Test-Path -LiteralPath $new) { Remove-Item -LiteralPath $new -Recurse -Force }
    [IO.Compression.ZipFile]::ExtractToDirectory($file, $new)
    $top = Join-Path $new 'FREEDOM Mod Manager'
    if (-not (Test-Path -LiteralPath (Join-Path $top 'app\fmm.ps1'))) { throw 'the download does not hold FREEDOM Mod Manager' }
    $nv = [regex]::Match([IO.File]::ReadAllText((Join-Path $top 'app\fmm.ps1')), "(?m)^\`$AppVersion = '([0-9.]+)'").Groups[1].Value
    if ($nv -ne $want) { throw "the download is version '$nv', not $want" }
    foreach ($need in 'app\ui\index.html', 'FREEDOM Mod Manager.cmd') { if (-not (Test-Path -LiteralPath (Join-Path $top $need))) { throw "the download is missing $need" } }
    $tok = $null; $perr = $null; [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $top 'app\fmm.ps1'), [ref]$tok, [ref]$perr)
    if ($perr.Count) { throw 'the new version does not read as a valid script' }
    Write-UpdateHelper
    $helper = Join-Path $UpdDir 'apply-update.ps1'
    $a = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$helper`" -WaitPid $PID -Source `"$top`" -Root `"$Root`" -From $AppVersion -To $want"
    Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $a -WindowStyle Hidden
    Log "self-update: $want checked, handing over to the helper; closing"
    $s.stage = 'restarting'
    $script:QuitAt = (Get-Date).AddSeconds(2)   # let the window see "restarting" first
  } catch { $s.stage = 'failed'; $s.error = "The update could not be used: $($_.Exception.Message). Nothing was changed."; Log "self-update: $($s.error)" }
}

function Write-UpdateHelper {
  $code = @'
# FREEDOM Mod Manager update helper: waits for FREEDOM to close, puts the new files in place, starts it again.
param([int]$WaitPid, [string]$Source, [string]$Root, [string]$From, [string]$To)
$ErrorActionPreference = 'Stop'
$log = Join-Path $Root 'data\fmm.log'
function L([string]$m) { try { [IO.File]::AppendAllText($log, ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  update: ' + $m + "`r`n")) } catch {} }
try { $p = Get-Process -Id $WaitPid -ErrorAction Stop; [void]$p.WaitForExit(60000) } catch {}
Start-Sleep -Milliseconds 800
$backup = Join-Path $Root ("data\update\backup-$From")
$files = @(Get-ChildItem -LiteralPath $Source -Recurse -File)
$done = New-Object System.Collections.ArrayList
try {
  if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force }
  foreach ($f in $files) {
    $rel = $f.FullName.Substring($Source.Length).TrimStart('\')
    $dst = Join-Path $Root $rel
    if (Test-Path -LiteralPath $dst) { $b = Join-Path $backup $rel; New-Item -ItemType Directory -Path (Split-Path -Parent $b) -Force | Out-Null; Copy-Item -LiteralPath $dst -Destination $b -Force }
  }
  foreach ($f in $files) {
    $rel = $f.FullName.Substring($Source.Length).TrimStart('\')
    $dst = Join-Path $Root $rel
    New-Item -ItemType Directory -Path (Split-Path -Parent $dst) -Force | Out-Null
    $ok = $false
    for ($i = 0; $i -lt 10 -and -not $ok; $i++) { try { Copy-Item -LiteralPath $f.FullName -Destination $dst -Force; $ok = $true } catch { Start-Sleep -Milliseconds 500 } }
    if (-not $ok) { throw "could not replace $rel (is a file open?)" }
    [void]$done.Add($rel)
  }
  L "FREEDOM ${From} -> ${To}, $($files.Count) files put in place (old ones kept in data\update\backup-$From)"
} catch {
  L "FAILED, putting $From back: $($_.Exception.Message)"
  foreach ($rel in $done) { $b = Join-Path $backup $rel; if (Test-Path -LiteralPath $b) { try { Copy-Item -LiteralPath $b -Destination (Join-Path $Root $rel) -Force } catch {} } }
}
try { Remove-Item -LiteralPath (Split-Path -Parent $Source) -Recurse -Force } catch {}
try { Get-ChildItem -LiteralPath (Join-Path $Root 'data\update') -Filter 'FREEDOM-*.zip' -File | Remove-Item -Force } catch {}
Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $Root 'app\fmm.ps1')`" -NoWindow" -WorkingDirectory $Root
L 'started FREEDOM again'
'@
  [IO.File]::WriteAllText((Join-Path $UpdDir 'apply-update.ps1'), $code, $Utf8)
}

# ------------------------------------------------------------------ old copies of the mod loader
function Get-LoaderVersionOf([string]$dll) {
  try {
    $fi = [Diagnostics.FileVersionInfo]::GetVersionInfo($dll)
    if (([string]$fi.ProductName + ' ' + [string]$fi.FileDescription) -match '(?i)mod loader') { return [string]$fi.ProductVersion }
  } catch {}
  return $null
}

# everything that is an older Dirt Town Mod Loader than the one next to dirttown.exe
function Find-OldLoaders {
  $out = New-Object System.Collections.ArrayList
  if ($script:Cur.kind -ne 'dirttown' -or -not $script:GameDir) { return ,$out }
  $active = Join-Path $script:GameDir 'version.dll'
  if (-not (Test-Path -LiteralPath $active)) { return ,$out }
  $av = Get-LoaderVersionOf $active
  if (-not $av) { return ,$out }
  $seen = @{}
  $add = {
    param($path, $what, $ver)
    if ($seen.ContainsKey($path)) { return }
    $seen[$path] = $true
    [void]$out.Add(@{ path = $path; what = $what; version = [string]$ver; size = (Get-DirSize $path) })
  }
  # 1. loader copies inside the game folder and the profile (mods\mod_loader, or a version.dll inside a mod folder)
  foreach ($root in @($script:GameDir, $script:ProfMods)) {
    if (-not $root -or -not (Test-Path -LiteralPath $root)) { continue }
    foreach ($f in (Get-ChildItem -LiteralPath $root -Filter 'version.dll' -File -Recurse -Depth 5 -Force -ErrorAction SilentlyContinue)) {
      if ($f.FullName -ieq $active) { continue }
      if ($f.FullName.StartsWith($Root, [StringComparison]::OrdinalIgnoreCase)) { continue }   # FREEDOM's own backup, handled below
      if ($f.FullName -match '(?i)\\\.dt-loader\\') { continue }                                 # loader 4 keeps its own data there
      $v = Get-LoaderVersionOf $f.FullName
      $isBackupDir = $f.Directory.Name -match '(?i)loader.*backup|backup.*loader'
      if (-not $v -and -not $isBackupDir) { continue }
      if ($v -and (Compare-Ver $v $av) -ne -1) { continue }                                       # same or newer: not old
      if ($f.Directory.Name -ieq 'loader' -and $f.Directory.Parent.Name -ieq 'mod_loader') { & $add $f.Directory.Parent.FullName "Mod Loader $v files (mods\mod_loader)" $v }
      elseif ($isBackupDir) { & $add $f.Directory.FullName $(if ($v) { "Backup of Mod Loader $v" } else { "Old loader backup ($($f.Directory.Name))" }) $v }
      else { & $add $f.FullName "Mod Loader $v copy inside $($f.Directory.Name)" $v }
    }
  }
  # 2. FREEDOM's own backups: keep only the newest one, if it is older than the active loader
  $bk = Join-Path $DataDir 'loader_backup'
  if (Test-Path -LiteralPath $bk) {
    $files = @(Get-ChildItem -LiteralPath $bk -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    for ($i = 0; $i -lt $files.Count; $i++) {
      $v = Get-LoaderVersionOf $files[$i].FullName
      if ($i -eq 0 -and $v -and (Compare-Ver $v $av) -eq -1) { continue }   # the one to roll back to
      & $add $files[$i].FullName "FREEDOM's backup of Mod Loader $v" $v
    }
  }
  # 3. downloaded loader archives that are older
  foreach ($dir in @($script:DlDir, (Join-Path $DataDir 'downloads'))) {
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
    foreach ($f in (Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.zip', '.rar', '.7z') })) {
      $nx = Parse-NexusName $f.BaseName
      $isLoader = ($nx -and $nx.id -eq $LoaderNexusId) -or $f.BaseName -match '(?i)^Dirt Town Mod Loader'
      if (-not $isLoader) { continue }
      $v = if ($nx) { $nx.version } elseif ($f.BaseName -match '(\d+\.\d+(\.\d+)?)') { $matches[1] } else { '' }
      if ($v -and (Compare-Ver $v $av) -eq -1) { & $add $f.FullName "Downloaded Mod Loader $v" $v }
    }
  }
  return ,$out
}

function Remove-OldLoaders {
  $list = Find-OldLoaders
  $done = New-Object System.Collections.ArrayList; $errs = New-Object System.Collections.ArrayList
  foreach ($it in $list) {
    try { Remove-ToBin $it.path; [void]$done.Add($it.what) } catch { [void]$errs.Add("$($it.what): $($_.Exception.Message)") }
  }
  if ($done.Count) { Log ("old loaders to the Recycle Bin: " + ($done -join '; ')) }
  return @{ removed = $done; errors = $errs }
}

# ------------------------------------------------------------------ the API
function Open-Path([string]$p, [bool]$select) {
  if (-not $p -or -not (Test-Path -LiteralPath $p)) { throw 'That folder is not there.' }
  if ($select) { Start-Process -FilePath 'explorer.exe' -ArgumentList "/select,`"$p`"" }
  else { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$p`"" }
}

function Open-Url([string]$u) {
  if ($u -notmatch '^https://(www\.|next\.|staticdelivery\.)?nexusmods\.com/' -and $u -notmatch '^https://(www\.)?(twitch\.tv|kick\.com|youtube\.com|tiktok\.com)/') { throw 'That link does not open from here.' }
  Start-Process $u
}

function Catalog-View {
  $mods = Get-Mods $false
  $inst = @{}
  foreach ($e in $mods) { if ($e.nexusId -gt 0) { $inst[[int]$e.nexusId] = $e } }
  $out = New-Object System.Collections.ArrayList
  if ($script:Catalog) {
    foreach ($n in $script:Catalog) {
      $v = @{}; foreach ($k in $n.Keys) { $v[$k] = $n[$k] }
      $e = $inst[[int]$n.id]
      if ($e) { $v['installed'] = $e.key; $v['installedVersion'] = $(if ($e.nexusVersion) { $e.nexusVersion } else { $e.version }); $v['update'] = ($e.nexus -eq 'update'); $v['installedName'] = $e.name }
      $v['isLoader'] = ([int]$n.id -eq $LoaderNexusId)
      [void]$out.Add($v)
    }
  }
  return ,$out
}

function Api-State {
  $llog = if ($script:Cur.kind -eq 'dirttown') { Get-LoaderLog } else { @{ gameVersion = ''; build = ''; branch = ''; steamBuild = '' } }
  $mods = Get-Mods $false
  $running = Game-Running
  $msgs = New-Object System.Collections.ArrayList
  foreach ($m in $State['messages']) { if (-not $State['dismissed'].ContainsKey([string](G $m 'id'))) { [void]$msgs.Add($m) } }
  $on = @($mods | Where-Object { -not $_.core -and $_.enabled }).Count
  $st = @{}; foreach ($k in $Settings.Keys) { if ($k -ne 'apiKey') { $st[$k] = $Settings[$k] } }
  $st['hasKey'] = [bool][string](G $Settings 'apiKey')
  $st['nexusUser'] = [string](G $State 'nexusUser')
  return @{
    app = @{ name = $AppName; version = $AppVersion; root = $Root }
    games = @($Games.Values | ForEach-Object { @{ id = $_.id; name = $_.name; short = $_.short; kind = $_.kind } })
    current = @{ id = $script:Cur.id; name = $script:Cur.name; short = $script:Cur.short; kind = $script:Cur.kind }
    game = @{ folder = $script:GameDir; found = [bool]$script:GameDir; running = $running; version = $llog.gameVersion; build = $llog.build; branch = $llog.branch; steamBuild = $llog.steamBuild }
    paths = @{ fsOff = $script:FsOff; fsLog = $script:FsLog; game = $script:GameDir; mods = $script:GameMods; profile = $script:ProfDir; profileMods = $script:ProfMods; downloads = $script:DlDir; configs = $script:ConfDir }
    mods = $mods; modsOn = $on
    jobs = $State['jobs']; pending = $State['pending'].Count; transfers = $script:Transfers.Count
    messages = $msgs; settings = $st
    lastUpdateCheck = [string](G $State 'lastUpdateCheck')
    appUpdate = (Get-AppUpdateState)
    catalogCount = $(if ($script:Catalog) { $script:Catalog.Count } else { 0 }); catalogError = $script:CatalogError
    profiles = @($State['profiles'].Keys); hostMode = (Get-HostMode)
    live = @{ on = [bool](G $Settings 'liveCheck'); twitch = $script:Live.twitch; kick = $script:Live.kick; youtube = $script:Live.youtube; tiktok = $script:Live.tiktok; time = [string]$script:Live.time }
  }
}

function Api-ModInfo([int]$id) {
  $n = $script:CatalogById[$id]
  $info = @{ id = $id; mod = $n; files = (New-Object System.Collections.ArrayList); filesNote = ''; requirements = (New-Object System.Collections.ArrayList) }
  if ([string](G $Settings 'apiKey')) {
    try {
      $fr = FromJson (Invoke-Http 'GET' "https://api.nexusmods.com/v1/games/$GameDomain/mods/$id/files.json" $null (Nexus-Headers))
      foreach ($f in (G $fr 'files')) {
        $cat = [string](G $f 'category_name'); if ($cat -in @('ARCHIVED', 'DELETED', 'REMOVED')) { continue }
        $ts = G $f 'uploaded_timestamp'
        $size = G $f 'size_in_bytes'; if (-not $size) { $size = [long](G $f 'size_kb') * 1024 }
        [void]$info.files.Add(@{ id = [long](G $f 'file_id'); name = [string](G $f 'name'); version = [string](G $f 'version'); category = $cat; size = [long]$size; file = [string](G $f 'file_name')
            date = $(if ($ts) { ([DateTimeOffset]::FromUnixTimeSeconds([long]$ts)).UtcDateTime.ToString('o') } else { '' }); description = [string](G $f 'description') })
      }
      if (-not $n) { try { $info.mod = V1-Node (FromJson (Invoke-Http 'GET' "https://api.nexusmods.com/v1/games/$GameDomain/mods/$id.json" $null (Nexus-Headers))) } catch {} }
    } catch { $info.filesNote = "Could not get the file list: $($_.Exception.Message)" }
  } else { $info.filesNote = 'Add your Nexus API key in Settings to see the files here.' }

  # what it needs, as far as can be told from here
  $llog = Get-LoaderLog
  $loaderVer = if ($llog.version) { $llog.version } else { '' }
  $hasLoader = [bool]($script:GameDir -and (Test-Path -LiteralPath (Join-Path $script:GameDir 'version.dll')))
  $e = $null; foreach ($x in (Get-Mods $false)) { if ($x.nexusId -eq $id -and -not $x.core) { $e = $x } }
  $text = if ($n) { ($n.name + ' ' + $n.summary) } else { '' }
  if ($script:Cur.kind -eq 'fs') { [void]$info.requirements.Add(@{ ok = $true; text = 'No mod loader needed: Farming Simulator 25 loads mods from its mods folder. Switch each mod on per savegame in the game.' }) }
  elseif ($id -eq $LoaderNexusId) { }
  elseif ($e -and $e.where -eq 'profile') { [void]$info.requirements.Add(@{ ok = $true; text = 'The game''s own mod format: no loader needed' }) }
  elseif ($e -and $e.needsLoader) {
    $c = Compare-Ver $loaderVer $e.needsLoader
    if ($hasLoader -and ($c -eq 0 -or $c -eq 1)) { [void]$info.requirements.Add(@{ ok = $true; text = "Dirt Town Mod Loader $($e.needsLoader) or newer (you have $loaderVer)" }) }
    else { [void]$info.requirements.Add(@{ ok = $false; text = "Dirt Town Mod Loader $($e.needsLoader) or newer (you have $(if ($loaderVer) { $loaderVer } else { 'none' })): install it from Nexus mod 87"; install = $LoaderNexusId }) }
  } elseif ($e -or $text -match '(?i)loader') {
    [void]$info.requirements.Add(@{ ok = $hasLoader; text = $(if ($hasLoader) { "A mod loader: Dirt Town Mod Loader $loaderVer is installed" } else { 'A mod loader: not installed (Nexus mod 87)' }); install = $(if ($hasLoader) { 0 } else { $LoaderNexusId }) })
  }
  [void]$info.requirements.Add(@{ ok = $null; text = 'Anything else it needs is listed on its Nexus page (Requirements).' })
  return $info
}

function Api-Install([int]$id) {
  if ($id -le 0) { throw 'No mod id.' }
  $name = if ($script:CatalogById.ContainsKey($id)) { $script:CatalogById[$id].name } else { "Nexus mod $id" }
  $newest = if ($script:CatalogById.ContainsKey($id)) { $script:CatalogById[$id].version } else { '' }
  $have = Find-InDownloads $id
  if ($have) {
    $hv = (Parse-NexusName $have.BaseName).version
    $c = Compare-Ver $hv $newest
    if (-not $newest -or $c -eq 0 -or $c -eq 1) {
      $job = New-Job $name "From your downloads: $($have.Name)" 'installing'; $job['nexusId'] = $id; $job['file'] = $have.FullName
      $r = Run-Install $have.FullName $id $hv $job
      return @{ ok = [bool]($r.ok -or $r.deferred); message = $r.message; opened = $false }
    }
  }
  $job = New-Job $name 'Waiting for your download: press Manual download on Nexus (then Slow download if it asks).' 'waiting'
  $job['nexusId'] = $id
  for ($i = $State['pending'].Count - 1; $i -ge 0; $i--) { if ([int](G $State['pending'][$i] 'id') -eq $id) { $State['pending'].RemoveAt($i) } }
  [void]$State['pending'].Add(@{ id = $id; since = (Get-Date).ToString('o'); job = $job['id']; game = $script:Cur.id })
  $script:StateDirty = $true
  Start-Process "https://www.nexusmods.com/$GameDomain/mods/$id`?tab=files"
  return @{ ok = $true; opened = $true; message = "Opened $name on Nexus. Download it there: it is installed by itself when the download finishes." }
}

# put in exactly the host's mod loader version: a copy FREEDOM kept, then a download already on the PC,
# else the loader's Nexus files with that version's download opened (it installs by itself when it lands)
function Api-LoaderMatch([string]$want) {
  if ($script:Cur.kind -ne 'dirttown') { throw 'The mod loader is only for Dirt Town.' }
  if (-not $script:GameDir) { throw 'Dirt Town was not found. Set its folder in Settings.' }
  $want = $want.Trim().TrimStart('v', 'V')
  if (-not $want) { return Api-Install $LoaderNexusId }
  $dll = Join-Path $script:GameDir 'version.dll'
  $have = if (Test-Path -LiteralPath $dll) { [string](Get-LoaderVersionOf $dll) } else { '' }
  if ($have -and (Compare-Ver $have $want) -eq 0) { return @{ ok = $true; message = "You already have Dirt Town Mod Loader $want." } }

  # 1. a version.dll FREEDOM kept when it replaced the loader
  $bkd = Join-Path $DataDir 'loader_backup'
  if (Test-Path -LiteralPath $bkd) {
    $kept = Get-ChildItem -LiteralPath $bkd -File -ErrorAction SilentlyContinue | Where-Object { (Compare-Ver ([string](Get-LoaderVersionOf $_.FullName)) $want) -eq 0 } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($kept) {
      if (Game-Running) { throw 'Close Dirt Town first: the loader is in use while the game runs.' }
      if (Test-Path -LiteralPath $dll) { Copy-Item -LiteralPath $dll -Destination (Join-Path $bkd ('version.dll.' + (Get-Date).ToString('yyyyMMdd-HHmmss'))) -Force }
      Copy-Item -LiteralPath $kept.FullName -Destination $dll -Force
      $State['links']['core:loader'] = @{ id = $LoaderNexusId; version = $want; file = $kept.Name; installed = (Get-Date).ToString('o') }; $script:StateDirty = $true; $script:Mods = $null
      Log "loader: put back $want from $($kept.Name) (had $have)"
      return @{ ok = $true; message = "Put in Dirt Town Mod Loader $want (the copy FREEDOM kept).$(if ($have) { " The $have it replaced is kept too." })" }
    }
  }

  # 2. that version's download already on this PC
  foreach ($dir in @($script:DlDir, (Join-Path $DataDir 'downloads'))) {
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
    $f = Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.zip', '.rar', '.7z') } | Where-Object { $nx = Parse-NexusName $_.BaseName; $nx -and $nx.id -eq $LoaderNexusId -and (Compare-Ver $nx.version $want) -eq 0 } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($f) {
      $job = New-Job "Dirt Town Mod Loader $want" "From your downloads: $($f.Name)" 'installing'; $job['nexusId'] = $LoaderNexusId; $job['file'] = $f.FullName
      $r = Run-Install $f.FullName $LoaderNexusId $want $job
      return @{ ok = [bool]($r.ok -or $r.deferred); message = $r.message }
    }
  }

  # 3. Nexus: open that version's download (Manual download), FREEDOM installs it when it lands in Downloads
  $url = "https://www.nexusmods.com/$GameDomain/mods/$LoaderNexusId`?tab=files"
  $found = $false
  if ([string](G $Settings 'apiKey')) {
    try {
      $fr = FromJson (Invoke-Http 'GET' "https://api.nexusmods.com/v1/games/$GameDomain/mods/$LoaderNexusId/files.json" $null (Nexus-Headers))
      $files = G $fr 'files'
      $hit = @($files) | Where-Object { (Compare-Ver ([string](G $_ 'version')) $want) -eq 0 -and [string](G $_ 'category_name') -notin @('DELETED', 'REMOVED') } | Select-Object -Last 1
      if ($hit) { $url = "https://www.nexusmods.com/$GameDomain/mods/$LoaderNexusId`?tab=files&file_id=$([long](G $hit 'file_id'))"; $found = $true }
    } catch { Log "loader files: $($_.Exception.Message)" }
  }
  $job = New-Job "Dirt Town Mod Loader $want" "Waiting for your download of version ${want}: press Manual download on Nexus (then Slow download if it asks)." 'waiting'
  $job['nexusId'] = $LoaderNexusId
  for ($i = $State['pending'].Count - 1; $i -ge 0; $i--) { if ([int](G $State['pending'][$i] 'id') -eq $LoaderNexusId) { $State['pending'].RemoveAt($i) } }
  [void]$State['pending'].Add(@{ id = $LoaderNexusId; since = (Get-Date).ToString('o'); job = $job['id']; game = $script:Cur.id })
  $script:StateDirty = $true
  Start-Process $url
  $msg = if ($found) { "Opened the download of Dirt Town Mod Loader $want on Nexus: press Manual download. It is installed by itself when the download finishes." }
         else { "Opened the mod loader's files on Nexus: download version $want (older versions are under Old files). It is installed by itself when the download finishes." }
  return @{ ok = $true; opened = $true; message = $msg }
}

function Api-Loader {
  $llog = Get-LoaderLog
  $rlog = Get-RunLog
  $dll = if ($script:GameDir) { Join-Path $script:GameDir 'version.dll' } else { '' }
  $fv = ''; $installed = $false
  if ($dll -and (Test-Path -LiteralPath $dll)) { $installed = $true; $fv = [string]([Diagnostics.FileVersionInfo]::GetVersionInfo($dll).ProductVersion) }
  $sdk = if ($script:ProfMods) { Join-Path $script:ProfMods 'mod_loader' } else { '' }
  return @{ installed = $installed; version = $llog.version; fileVersion = $fv; game = @{ version = $llog.gameVersion; build = $llog.build; branch = $llog.branch; steamBuild = $llog.steamBuild }
    lastStart = $(if ($llog.time) { $llog.time.ToString('o') } else { '' }); notices = $(if ($llog.stale) { @("Dirt Town updated to build $($llog.build) since the loader last ran (on $($llog.logBuild)). What is below is from that run: start the game once to see what loads now.") + @($llog.notices) } else { $llog.notices }); log = $llog.text
    runLog = $rlog.text; runLogTime = $(if ($rlog.time) { $rlog.time.ToString('o') } else { '' }); sdk = $(if ($sdk -and (Test-Path -LiteralPath $sdk)) { $sdk } else { '' }) }
}

function Api-Repair {
  if ($script:Cur.kind -ne 'dirttown') { throw 'The mod loader is only for Dirt Town.' }
  if (-not $script:GameDir) { throw 'Dirt Town was not found.' }
  $dll = Join-Path $script:GameDir 'version.dll'
  $copy = ''
  $bkd = Join-Path $DataDir 'loader_backup'
  if (Test-Path -LiteralPath $bkd) { $nb = Get-ChildItem -LiteralPath $bkd -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1; if ($nb) { $copy = $nb.FullName } }
  if ($copy -and (Test-Path -LiteralPath $copy)) {
    $need = -not (Test-Path -LiteralPath $dll)
    if (-not $need) {
      $a = [Diagnostics.FileVersionInfo]::GetVersionInfo($dll).ProductVersion; $b = [Diagnostics.FileVersionInfo]::GetVersionInfo($copy).ProductVersion
      $need = (Compare-Ver $a $b) -eq -1
    }
    if ($need) {
      if (Game-Running) { throw 'Close Dirt Town first.' }
      Copy-Item -LiteralPath $copy -Destination $dll -Force
      return @{ ok = $true; message = 'Put the mod loader''s version.dll back next to dirttown.exe.' }
    }
  }
  if (Test-Path -LiteralPath $dll) {
    $empty = @(Get-ChildItem -LiteralPath (Join-Path $script:GameMods '.unpacked') -Directory -ErrorAction SilentlyContinue)
    return @{ ok = $true; message = 'The loader is in place. If a mod still misbehaves, start the game once and look at the log below.' }
  }
  [void](Api-Install $LoaderNexusId)
  return @{ ok = $true; message = 'The loader is missing: opened its Nexus page to download it, it installs by itself.' }
}

function Api-Profile([string]$action, [string]$name) {
  $name = ($name -replace '[\r\n]', '').Trim()
  if (-not $name) { throw 'Give the profile a name.' }
  $mods = Get-Mods $true
  if ($action -eq 'save') {
    $State['profiles'][$name] = @($mods | Where-Object { -not $_.core -and $_.enabled } | ForEach-Object { $_.key })
    $script:StateDirty = $true
    return @{ ok = $true; message = "Saved profile $name." }
  }
  if ($action -eq 'delete') { [void]$State['profiles'].Remove($name); $script:StateDirty = $true; return @{ ok = $true; message = "Deleted profile $name." } }
  if ($action -eq 'apply') {
    if (-not $State['profiles'].ContainsKey($name)) { throw 'No such profile.' }
    $want = @{}; foreach ($k in $State['profiles'][$name]) { $want[[string]$k] = $true }
    $errs = New-Object System.Collections.ArrayList; $n = 0
    foreach ($e in $mods) {
      if ($e.core -or $e.where -eq 'workshop') { continue }
      $on = $want.ContainsKey($e.key)
      if ($e.enabled -ne $on) { try { Set-Enabled $e $on; $n++ } catch { [void]$errs.Add("$($e.name): $($_.Exception.Message)") } }
    }
    $script:Mods = $null
    $msg = "Profile ${name}: $n mod(s) switched."
    if ($errs.Count) { $msg += ' ' + ($errs -join ' ') }
    return @{ ok = ($errs.Count -eq 0); message = $msg }
  }
  throw 'Unknown action.'
}

function Handle-Api([string]$method, [string]$path, $q, $body, [string]$uploadFile) {
  switch ($path) {
    '/api/ping' { return @{ ok = $true; app = $AppName; version = $AppVersion } }
    '/api/selfupdate' { return Start-SelfUpdate }
    '/api/state' { return Api-State }
    '/api/browse' {
      if ((G $q 'refresh') -eq '1') { Refresh-Catalog $true } else { Refresh-Catalog $false }
      return @{ ok = [bool]$script:Catalog; mods = (Catalog-View); error = $script:CatalogError; time = $script:CatalogTime.ToString('o') }
    }
    '/api/workshop' { return Api-Workshop $q }
    '/api/modhub' { return Api-ModHub $q }
    '/api/modhubmod' { return Api-ModHubMod $q }
    '/api/modhubinstall' { return Api-ModHubInstall ([string](G $body 'id')) ([bool](G $body 'required')) }
    '/api/modinfo' { return Api-ModInfo ([int](G $q 'id')) }
    '/api/install' { return Api-Install ([int](G $body 'id')) }
    '/api/loader/match' { return Api-LoaderMatch ([string](G $body 'version')) }
    '/api/cancelwait' {
      $id = [int](G $body 'id')
      for ($i = $State['pending'].Count - 1; $i -ge 0; $i--) { if ([int](G $State['pending'][$i] 'id') -eq $id) { $State['pending'].RemoveAt($i) } }
      foreach ($j in $State['jobs']) { if ([int](G $j 'nexusId') -eq $id -and (G $j 'state') -eq 'waiting') { Set-Job $j 'failed' 'Cancelled.' } }
      return @{ ok = $true }
    }
    '/api/toggle' {
      $e = Find-Entry ([string](G $body 'key')); if (-not $e) { throw 'That mod is not there any more.' }
      $wantOn = [bool](G $body 'on')
      try { Set-Enabled $e $wantOn } catch { Log "switch $(if ($wantOn) { 'on' } else { 'off' }) $($e.name) [$($e.key)] FAILED: $($_.Exception.Message)"; throw }
      Log "switch $(if ($wantOn) { 'on' } else { 'off' }) $($e.name) [$($e.key)] $($e.path)"
      return @{ ok = $true; message = $(if ([bool](G $body 'on')) { "$($e.name) is on." } else { "$($e.name) is off." }) }
    }
    '/api/uninstall' {
      $e = Find-Entry ([string](G $body 'key')); if (-not $e) { throw 'That mod is not there any more.' }
      if ($e.core) { throw 'The mod loader is not removed from here.' }
      if ($e.where -eq 'workshop') { throw 'Unsubscribe from it on Steam to remove a Steam Workshop mod.' }
      try { Remove-ToBin $e.path } catch { if (Game-Running) { throw 'Close Dirt Town first: the game is using this mod''s files.' } else { throw } }
      [void]$State['links'].Remove($e.key); $script:StateDirty = $true; $script:Mods = $null
      return @{ ok = $true; message = "$($e.name) is in the Recycle Bin (restore it from there if you change your mind). Its settings file is kept." }
    }
    '/api/uninstallall' {
      if (Game-Running) { throw 'Close Dirt Town first: the game is using the mods'' files.' }
      $n = 0; $errs = New-Object System.Collections.ArrayList
      foreach ($e in @(Get-Mods $true)) {
        if ($e.core -or $e.where -eq 'workshop') { continue }
        try { Remove-ToBin $e.path; [void]$State['links'].Remove($e.key); $n++ } catch { [void]$errs.Add("$($e.name): $($_.Exception.Message)") }
      }
      $script:StateDirty = $true; $script:Mods = $null
      Log "uninstalled all: $n mod(s), $($errs.Count) problem(s)"
      $msg = "$n mod(s) moved to the Recycle Bin. The mod loader stays, and so do your mod settings (mod_configs)."
      if ($errs.Count) { $msg += ' Not removed: ' + ($errs -join '; ') }
      return @{ ok = ($errs.Count -eq 0); message = $msg }
    }
    '/api/game' {
      $id = [string](G $body 'id'); if (-not $Games.Contains($id)) { throw 'Unknown game.' }
      Select-Game $id; $Settings['game'] = $id; Save-Settings
      return @{ ok = $true; message = "Managing $($script:Cur.name) mods." }
    }
    '/api/fsrename' {
      $e = Find-Entry ([string](G $body 'key')); if (-not $e -or $e.where -ne 'fs') { throw 'That mod is not there any more.' }
      $base = if ($e.zip) { [IO.Path]::GetFileNameWithoutExtension($e.path) } else { Split-Path -Leaf $e.path }
      $new = (Fs-Name $base) + $(if ($e.zip) { '.zip' } else { '' })
      if (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $e.path) $new)) { throw "There is already a mod called $new." }
      try { Rename-Item -LiteralPath $e.path -NewName $new } catch { if (Game-Running) { throw 'Close Farming Simulator 25 first.' } else { throw } }
      $script:Mods = $null
      return @{ ok = $true; message = "Renamed to $new. The game loads it at its next start." }
    }
    '/api/share' { return Api-Share }
    '/api/pack' { return Api-Pack }
    '/api/match' { return Api-Match ([string](G $body 'code')) }
    '/api/friends' { if ($method -eq 'POST') { return Start-SteamJob ([string](G $body 'id')) } else { return Get-SteamJob } }
    '/api/friends/join' { return Api-SteamJoin ([string](G $body 'id')) }
    '/api/hostmode' { return Api-HostMode ([bool](G $body 'on')) ([string](G $body 'code')) }
    '/api/match/fix' { return Api-MatchFix ([string](G $body 'code')) }
    '/api/link' {
      $key = [string](G $body 'key'); $id = [int](G $body 'id')
      if (-not $id) { $s = [string](G $body 'id'); if ($s -match 'mods/(\d+)') { $id = [int]$matches[1] } }
      if ($id -le 0) { throw 'Give a Nexus mod number or its page address.' }
      $State['links'][$key] = @{ id = $id; version = ''; file = ''; installed = '' }; $script:StateDirty = $true; $script:Mods = $null
      return @{ ok = $true; message = 'Linked.' }
    }
    '/api/unlink' { $State['links'][[string](G $body 'key')] = @{ id = -1 }; $script:StateDirty = $true; $script:Mods = $null; return @{ ok = $true } }
    '/api/checkupdates' { Start-AppUpdateCheck; $script:AppUpdNext = (Get-Date).AddHours(6); Check-Updates; return @{ ok = [bool]$script:Catalog; message = $(if ($script:CatalogError) { $script:CatalogError } else { 'Checked Nexus just now.' }) } }
    '/api/config' {
      if ($method -eq 'POST') { Write-IniValue ([string](G $body 'file')) ([string](G $body 'name')) ([string](G $body 'value')); return @{ ok = $true; message = 'Saved. The game picks it up within a second.' } }
      $e = Find-Entry ([string](G $q 'key')); $files = New-Object System.Collections.ArrayList
      if ($e) { foreach ($c in $e.configs) { [void]$files.Add((Read-Ini $c)) } }
      if ($e -and $e.core -and $script:ConfDir -and (Test-Path -LiteralPath (Join-Path $script:ConfDir 'mod_loader.ini'))) { [void]$files.Add((Read-Ini 'mod_loader.ini')) }
      return @{ ok = $true; files = $files; folder = $script:ConfDir }
    }
    '/api/loader' { return Api-Loader }
    '/api/repair' { return Api-Repair }
    '/api/loader/old' { return @{ ok = $true; items = (Find-OldLoaders) } }
    '/api/loader/clean' {
      $r = Remove-OldLoaders
      $msg = if ($r.removed.Count) { "Moved $($r.removed.Count) old loader copy/copies to the Recycle Bin." } else { 'No old copies of the mod loader were found.' }
      if ($r.errors.Count) { $msg += ' Not removed: ' + ($r.errors -join '; ') }
      return @{ ok = ($r.errors.Count -eq 0); message = $msg }
    }
    '/api/open' {
      $what = [string](G $body 'what')
      switch ($what) {
        'mods' { Open-Path $script:GameMods $false }
        'profilemods' { Open-Path $script:ProfMods $false }
        'downloads' { Open-Path $script:DlDir $false }
        'configs' { Open-Path $script:ConfDir $false }
        'data' { Open-Path $DataDir $false }
        'sdk' { $p = Join-Path $script:ProfMods 'mod_loader'; Open-Path $p $false }
        'loaderlog' { Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$(Join-Path $script:GameMods 'modloader.log')`"" }
        'folder' { $e = Find-Entry ([string](G $body 'key')); if ($e) { if ($e.zip) { Open-Path $e.path $true } else { Open-Path $e.path $false } } }
        'readme' { $e = Find-Entry ([string](G $body 'key')); if ($e -and $e.readme) { Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$($e.readme)`"" } else { throw 'No readme.' } }
        'config' { $f = [string](G $body 'file'); if ($f -match '^[^\\/:*?"<>|]+\.ini$') { Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$(Join-Path $script:ConfDir $f)`"" } }
        'url' { Open-Url ([string](G $body 'url')) }
        'stream' {
          $streams = @{ twitch = 'https://www.twitch.tv/freedomslanger'; kick = 'https://kick.com/freedomslangergaming'; youtube = 'https://www.youtube.com/@freedomslanger'; tiktok = 'https://www.tiktok.com/@freedomslangin'; cashapp = 'https://cash.app/$BroadawayD' }
          $u = $streams[[string](G $body 'platform')]; if (-not $u) { throw 'Unknown channel.' }; Start-Process $u
        }
        'workshop' { $wid = [string](G $body 'id'); if ($wid -match '^\d+$') { Start-Process "steam://url/CommunityFilePage/$wid" } }
        'modhub' { $mid = [string](G $body 'id'); $mt = [string]$script:Cur['modhub']; if ($mid -match '^\d+$' -and $mt) { Start-Process "$ModHubSite/mod.php?mod_id=$mid&title=$mt" } }
        'nexus' { Start-Process "https://www.nexusmods.com/$GameDomain/mods/$([int](G $body 'id'))" }
        'apikeypage' { Start-Process 'https://next.nexusmods.com/settings/api-keys' }
        'appupdate' { $u = [string]$script:AppUpd.url; if ($u -notmatch "^https://github\.com/$([regex]::Escape($AppRepo))/") { $u = $AppReleases }; Start-Process $u }
        default { throw 'Nothing to open.' }
      }
      return @{ ok = $true }
    }
    '/api/play' {
      if (Game-Running) { return @{ ok = $true; message = 'Dirt Town is already running.' } }
      Start-Process "steam://rungameid/$SteamAppId"
      return @{ ok = $true; message = 'Starting Dirt Town through Steam...' }
    }
    '/api/upload' {
      $name = Safe-Name ([string](G $q 'name'))
      $job = New-Job $name 'From a file you picked' 'installing'
      $r = Run-Install $uploadFile 0 '' $job
      try { Remove-Item -LiteralPath $uploadFile -Force; $ud = Split-Path -Parent $uploadFile; if ((Split-Path -Leaf $ud) -like 'upload-*') { Remove-Item -LiteralPath $ud -Force } } catch {}
      return @{ ok = [bool]($r.ok -or $r.deferred); message = $r.message }
    }
    '/api/jobs/clear' {
      for ($i = $State['jobs'].Count - 1; $i -ge 0; $i--) { if ((G $State['jobs'][$i] 'state') -in @('done', 'failed')) { $State['jobs'].RemoveAt($i) } }
      $script:StateDirty = $true; return @{ ok = $true }
    }
    '/api/cache/clear' {
      foreach ($d in @((Join-Path $DataDir 'downloads'), (Join-Path $DataDir 'work'))) { if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue } }
      if (Test-Path -LiteralPath $CatalogFile) { Remove-Item -LiteralPath $CatalogFile -Force }
      return @{ ok = $true; message = 'Cleared the downloads made by Nexus links and the Nexus cache.' }
    }
    '/api/settings' {
      if ($body.ContainsKey('liveCheck')) { $Settings['liveCheck'] = [bool]$body['liveCheck']; if ($Settings['liveCheck']) { $script:LiveNext = [datetime]::MinValue } else { foreach ($pk in 'twitch', 'kick', 'youtube', 'tiktok') { $script:Live[$pk] = $null } } }
      foreach ($k in 'checkUpdates', 'autoInstallAll', 'shareCode') { if ($body.ContainsKey($k)) { $Settings[$k] = [bool]$body[$k] } }
      foreach ($k in 'checkEvery', 'textSize') { if ($body.ContainsKey($k)) { $Settings[$k] = [int]$body[$k] } }
      if ($body.ContainsKey('fsFolder')) { $v = ([string]$body['fsFolder']).Trim(); if ($v -and -not (Test-Path -LiteralPath $v)) { throw "This folder is not there: $v" }; $Settings['fsFolder'] = $v }
      foreach ($k in 'gameFolder', 'profileFolder', 'downloadsFolder') {
        if ($body.ContainsKey($k)) {
          $v = ([string]$body[$k]).Trim()
          if ($v -and -not (Test-Path -LiteralPath $v)) { throw "This folder is not there: $v" }
          if ($k -eq 'gameFolder' -and $v -and -not (Test-Path -LiteralPath (Join-Path $v 'dirttown.exe'))) { throw 'There is no dirttown.exe in that folder.' }
          $Settings[$k] = $v
        }
      }
      if ($body.ContainsKey('nxmHandler')) { $on = [bool]$body['nxmHandler']; Set-NxmHandler $on; $Settings['nxmHandler'] = $on }
      Save-Settings; Refresh-Paths; $script:Mods = $null
      return @{ ok = $true; message = 'Saved.' }
    }
    '/api/apikey' {
      $k = ([string](G $body 'key')).Trim()
      if (-not $k) { $Settings['apiKey'] = ''; $State['nexusUser'] = ''; Save-Settings; $script:StateDirty = $true; return @{ ok = $true; message = 'Removed the API key.' } }
      $v = FromJson (Invoke-Http 'GET' 'https://api.nexusmods.com/v1/users/validate.json' $null @{ apikey = $k; 'Application-Name' = 'FreedomsModManager'; 'Application-Version' = $AppVersion })
      $Settings['apiKey'] = $k; Save-Settings
      $prem = [bool](G $v 'is_premium')
      $State['nexusUser'] = [string](G $v 'name') + $(if ($prem) { ' (Premium)' } else { '' }); $script:StateDirty = $true
      return @{ ok = $true; message = "Signed in to Nexus as $($State['nexusUser'])." }
    }
    '/api/profile' { return Api-Profile ([string](G $body 'action')) ([string](G $body 'name')) }
    '/api/dismiss' { $State['dismissed'][[string](G $body 'id')] = $true; $script:StateDirty = $true; return @{ ok = $true } }
    '/api/nxm' { Handle-Nxm ([string](G $body 'url')); return @{ ok = $true } }
    '/api/rescan' { Refresh-Paths; $script:LoaderLogCache = $null; $script:RunLogCache = $null; [void](Get-Mods $true); return @{ ok = $true } }
    '/api/quit' { $script:Quit = $true; return @{ ok = $true } }
  }
  throw "Unknown request $path"
}

# ------------------------------------------------------------------ the tiny web server
$Token = [guid]::NewGuid().ToString('N')
$TokenFile = Join-Path $DataDir 'session.txt'

function Send-Response($stream, [int]$code, [string]$ctype, [byte[]]$bytes) {
  $reason = switch ($code) { 200 { 'OK' } 400 { 'Bad Request' } 403 { 'Forbidden' } 404 { 'Not Found' } default { 'Error' } }
  $hdr = "HTTP/1.1 $code $reason`r`nContent-Type: $ctype`r`nContent-Length: $($bytes.Length)`r`nCache-Control: no-store`r`nX-Content-Type-Options: nosniff`r`nConnection: close`r`n`r`n"
  $hb = [Text.Encoding]::ASCII.GetBytes($hdr)
  $stream.Write($hb, 0, $hb.Length)
  if ($bytes.Length) { $stream.Write($bytes, 0, $bytes.Length) }
  $stream.Flush()
}

function Send-Json($stream, [int]$code, $obj) { Send-Response $stream $code 'application/json; charset=utf-8' ($Utf8.GetBytes((ToJson $obj))) }

function Handle-Client($client) {
  $client.ReceiveTimeout = 10000; $client.SendTimeout = 10000
  $stream = $client.GetStream()
  $buf = New-Object byte[] 65536
  $head = New-Object IO.MemoryStream
  $hdrEnd = -1
  while ($hdrEnd -lt 0) {
    $n = $stream.Read($buf, 0, $buf.Length)
    if ($n -le 0) { return }
    $head.Write($buf, 0, $n)
    $s = [Text.Encoding]::ASCII.GetString($head.GetBuffer(), 0, [int]$head.Length)
    $hdrEnd = $s.IndexOf("`r`n`r`n")
    if ($hdrEnd -lt 0 -and $head.Length -gt 65536) { return }
  }
  $all = $head.ToArray()
  $headerText = [Text.Encoding]::ASCII.GetString($all, 0, $hdrEnd)
  $rest = $all.Length - ($hdrEnd + 4)
  $lines = $headerText -split "`r`n"
  $first = $lines[0] -split ' '
  if ($first.Length -lt 2) { return }
  $method = $first[0]; $target = $first[1]
  $hdrs = @{}
  foreach ($l in $lines[1..($lines.Length - 1)]) { $i = $l.IndexOf(':'); if ($i -gt 0) { $hdrs[$l.Substring(0, $i).Trim().ToLowerInvariant()] = $l.Substring($i + 1).Trim() } }
  # only this machine, only our own page
  $hh = [string]$hdrs['host']
  if ($hh -ne "127.0.0.1:$Port" -and $hh -ne "localhost:$Port") { Send-Response $stream 403 'text/plain' ([Text.Encoding]::ASCII.GetBytes('forbidden')); return }
  $path = $target; $qs = ''
  $qi = $target.IndexOf('?'); if ($qi -ge 0) { $path = $target.Substring(0, $qi); $qs = $target.Substring($qi + 1) }
  $q = @{}
  foreach ($kv in ($qs -split '&')) { if ($kv) { $p = $kv -split '=', 2; $q[[Uri]::UnescapeDataString($p[0])] = $(if ($p.Length -gt 1) { [Uri]::UnescapeDataString($p[1].Replace('+', ' ')) } else { '' }) } }

  if ($method -eq 'GET' -and ($path -eq '/' -or $path -eq '/index.html')) {
    $html = [IO.File]::ReadAllText((Join-Path $AppDir 'ui\index.html'))
    $html = $html.Replace('__FMM_TOKEN__', $Token).Replace('__FMM_VERSION__', $AppVersion)
    Send-Response $stream 200 'text/html; charset=utf-8' ($Utf8.GetBytes($html)); return
  }
  if ($method -eq 'GET' -and $path -match '^/([a-z]+)\.png$') {
    $ip = Join-Path $AppDir ('ui\' + $matches[1] + '.png')
    if (Test-Path -LiteralPath $ip) { Send-Response $stream 200 'image/png' ([IO.File]::ReadAllBytes($ip)) } else { Send-Response $stream 404 'text/plain' (New-Object byte[] 0) }
    return
  }
  if (-not $path.StartsWith('/api/')) { Send-Response $stream 404 'text/plain' ([Text.Encoding]::ASCII.GetBytes('not found')); return }
  if ($path -ne '/api/ping' -and [string]$hdrs['x-fmm-token'] -ne $Token) { Send-Json $stream 403 @{ ok = $false; error = 'This page is out of date: reopen the window.' }; return }
  $script:LastSeen = Get-Date

  $len = 0L; if ($hdrs['content-length']) { $len = [long]$hdrs['content-length'] }
  $body = $null; $uploadFile = ''
  if ($path -eq '/api/upload') {
    $dir = Join-Path $DataDir ('work\upload-' + [guid]::NewGuid().ToString('N').Substring(0, 6)); New-Item -ItemType Directory -Path $dir -Force | Out-Null
    # not Safe-Name: it cuts at 60 characters, and the Nexus number and version are at the end of the name
    $nm = (([string]$q['name']) -replace '[\\/:*?"<>|\x00-\x1f]', ' ').Trim().TrimStart('.').TrimEnd('.', ' '); if (-not $nm) { $nm = 'mod' }
    if ($nm.Length -gt 120) { $nx0 = [IO.Path]::GetExtension($nm); if ($nx0.Length -gt 5) { $nx0 = '' }; $nm = $nm.Substring(0, 120 - $nx0.Length) + $nx0 }; if (-not ([IO.Path]::GetExtension($nm) -in @('.zip', '.rar', '.7z'))) { $nm += '.zip' }
    $uploadFile = Join-Path $dir $nm
    $fs = [IO.File]::Create($uploadFile)
    try {
      if ($rest -gt 0) { $fs.Write($all, $hdrEnd + 4, $rest) }
      $left = $len - $rest
      $client.ReceiveTimeout = 60000
      while ($left -gt 0) { $n = $stream.Read($buf, 0, [int][Math]::Min($buf.Length, $left)); if ($n -le 0) { break }; $fs.Write($buf, 0, $n); $left -= $n }
    } finally { $fs.Close() }
  } elseif ($len -gt 0) {
    if ($len -gt 10MB) { Send-Json $stream 400 @{ ok = $false; error = 'too big' }; return }
    $bs = New-Object IO.MemoryStream
    if ($rest -gt 0) { $bs.Write($all, $hdrEnd + 4, $rest) }
    while ($bs.Length -lt $len) { $n = $stream.Read($buf, 0, $buf.Length); if ($n -le 0) { break }; $bs.Write($buf, 0, $n) }
    $body = FromJson ($Utf8.GetString($bs.ToArray()))
  }
  if (-not ($body -is [System.Collections.IDictionary])) { $body = NewDict }
  try {
    $res = Handle-Api $method $path $q $body $uploadFile
    Send-Json $stream 200 $res
  } catch {
    $msg = $_.Exception.Message
    Log "api $path : $msg $($_.InvocationInfo.PositionMessage)"
    Send-Json $stream 200 @{ ok = $false; error = $msg }
  }
  if ($script:StateDirty) { Save-State }
}

function Open-Window {
  $url = "http://127.0.0.1:$Port/"
  $edge = @((Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'), (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe')) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
  if ($edge) {
    $ud = Join-Path $DataDir 'window'
    Start-Process -FilePath $edge -ArgumentList @("--app=$url", "--user-data-dir=`"$ud`"", '--window-size=1440,920', '--no-first-run', '--no-default-browser-check', '--disable-features=Translate')
  } else { Start-Process $url }
}

function Ping-Running([int]$p) {
  try { $r = FromJson (Invoke-Http 'GET' "http://127.0.0.1:$p/api/ping" $null $null 2000); return ([string](G $r 'app') -eq $AppName) } catch { return $false }
}

# ------------------------------------------------------------------ start
# already running? hand over and leave. Otherwise take the first free port from 47821 on.
$PortFile = Join-Path $DataDir 'port.txt'
$tryPorts = New-Object System.Collections.ArrayList
if (Test-Path -LiteralPath $PortFile) { $pp = 0; if ([int]::TryParse(([IO.File]::ReadAllText($PortFile)).Trim(), [ref]$pp)) { [void]$tryPorts.Add($pp) } }
if (-not $tryPorts.Contains($Port)) { [void]$tryPorts.Add($Port) }
foreach ($p in $tryPorts) {
  if (Ping-Running $p) {
    $Port = $p
    if ($Nxm) {
      try { $tok = [IO.File]::ReadAllText($TokenFile).Trim(); [void](Invoke-Http 'POST' "http://127.0.0.1:$Port/api/nxm" (ToJson @{ url = $Nxm }) @{ 'X-FMM-Token' = $tok } 10000) } catch { Log "hand over nxm: $($_.Exception.Message)" }
      Write-Host 'Sent the Nexus link to FREEDOM Mod Manager, which is already running.'
    } else { Write-Host 'FREEDOM Mod Manager is already running: opening its window.'; Open-Window }
    Start-Sleep -Seconds 2
    exit
  }
}
$listener = $null
for ($p = 47821; $p -le 47860; $p++) {
  try { $l = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, $p); $l.Start(); $listener = $l; break }
  catch { Log "port $p is taken: $($_.Exception.Message)" }
}
if (-not $listener) {
  Write-Host 'Every port from 47821 to 47860 is taken, so FREEDOM Mod Manager cannot start. Restart the PC and try again.' -ForegroundColor Red
  Read-Host 'Press Enter to close'; exit
}
$Port = $p
if ($Port -ne 47821) { Log "port 47821 is used by another program (often an older copy of this manager still running): using $Port" }
[IO.File]::WriteAllText($PortFile, [string]$Port, $Utf8)
[IO.File]::WriteAllText($TokenFile, $Token, $Utf8)
try { $Host.UI.RawUI.WindowTitle = "$AppName $AppVersion" } catch {}
Write-Host ''
Write-Host "  $AppName $AppVersion" -ForegroundColor Yellow
Write-Host '  Running. Its window opens by itself; keep this window open (you can minimize it).'
Write-Host '  Close this window to stop it. It also stops by itself a few minutes after you close its window.'
Write-Host ''
Write-Host "  Dirt Town:  $(if ($script:GameDir) { $script:GameDir } else { 'not found (set it in Settings)' })"
Write-Host ''
Select-Game ([string](G $Settings 'game'))
Log "--- $AppName $AppVersion started. Game: $script:GameDir  Profile: $script:ProfDir  Downloads: $script:DlDir"
Load-CatalogCache
$llog0 = if ($script:Cur.kind -eq 'dirttown') { Get-LoaderLog } else { @{ build = '' } }
if (-not $State['messages'].Count -and -not (G $State 'welcomed')) {
  Add-Message 'welcome' 'good' "Welcome to FREEDOM Mod Manager!" 'Press INSTALL on any mod in BROWSE NEXUS. Mods you already downloaded install straight from your Downloads folder. Your installed mods are in INSTALLED.'
  $State['welcomed'] = $true
}
if ($llog0.build) {
  $lb = [string](G $State 'lastBuild')
  if ($lb -and $lb -ne $llog0.build) { Add-Message ('build-' + $llog0.build) 'warn' 'Dirt Town updated' "The game is now $($llog0.gameVersion) $($llog0.build). Mods made for the old build show as made for another game version until their authors update them; check INSTALLED for problems." }
  $State['lastBuild'] = $llog0.build
}
foreach ($m in $State['messages']) { if ((G $m 'id') -eq 'welcome') { $m['title'] = "Welcome to $AppName!" } }
# "FREEDOM x is out" notes for this version or older are done with once it is installed
for ($i = $State['messages'].Count - 1; $i -ge 0; $i--) {
  $mid = [string](G $State['messages'][$i] 'id')
  if ($mid -match '^app-update-([0-9.]+)$' -and -not (Test-NewerVersion $matches[1] $AppVersion)) { $State['messages'].RemoveAt($i); $script:StateDirty = $true }
}
$upDir0 = Join-Path $DataDir 'update'
if (Test-Path -LiteralPath $upDir0) {
  # keep only the newest backup of a replaced version
  @(Get-ChildItem -LiteralPath $upDir0 -Directory -Filter 'backup-*' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -Skip 1) | ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Recurse -Force } catch {} }
}
if ($script:Cur.kind -eq 'dirttown' -and $script:GameDir) {
  $lv = Get-LoaderVersionOf (Join-Path $script:GameDir 'version.dll')
  if ($lv -and $lv -ne [string](G $State 'loaderSeen')) {
    try {
      $cl = Remove-OldLoaders
      if ($cl.removed.Count) { Add-Message ('loaderclean-' + $lv) 'good' "Mod Loader ${lv}: cleaned up old versions" ("Moved to the Recycle Bin: " + ($cl.removed -join ', ') + '.') }
    } catch { Log "old loader clean-up: $($_.Exception.Message)" }
    $State['loaderSeen'] = $lv
  }
}
Save-State

$script:LastSeen = Get-Date
$script:Quit = $false
if ($Nxm) { try { Handle-Nxm $Nxm } catch { Log "nxm: $($_.Exception.Message)" } }
if (-not $NoWindow -and -not $Nxm) { Open-Window }

$lastTick = [datetime]::MinValue
$firstTick = $true
while (-not $script:Quit) {
  try {
    if ($listener.Pending()) {
      $c = $listener.AcceptTcpClient()
      try { Handle-Client $c } catch { Log "request: $($_.Exception.Message)" } finally { $c.Close() }
      continue
    }
    Start-Sleep -Milliseconds 30
    if (((Get-Date) - $lastTick).TotalSeconds -ge 3) {
      $lastTick = Get-Date
      Check-Downloads
      Run-Deferred
      if ([bool](G $Settings 'liveCheck') -and (Get-Date) -ge $script:LiveNext -and ((Get-Date) - $script:LastSeen).TotalSeconds -lt 60) { $script:LiveNext = (Get-Date).AddMinutes(2); Start-LiveCheck }
      if ($firstTick) { $firstTick = $false; if (-not $script:Catalog -or ((Get-Date) - $script:CatalogTime).TotalMinutes -ge 30) { Refresh-Catalog $false } }
      if ([bool](G $Settings 'checkUpdates')) {
        $luc = [string](G $State 'lastUpdateCheck'); $mins = [Math]::Max(15, [int](G $Settings 'checkEvery'))
        if (-not $luc -or ((Get-Date) - [datetime]::Parse($luc, $Inv)).TotalMinutes -ge $mins) { Check-Updates }
        # FREEDOM itself: at start, then every 6 hours (GitHub allows 60 checks an hour)
        if ((Get-Date) -ge $script:AppUpdNext) { $script:AppUpdNext = (Get-Date).AddHours(6); Start-AppUpdateCheck }
      }
      Update-AppUpdateNotice
      Step-SelfUpdate
      try { Step-Answerer } catch { Log "share code: $($_.Exception.Message)"; $script:MyCode = $null }
      if ($script:QuitAt -and (Get-Date) -ge $script:QuitAt) { Log 'closing for the update'; $script:Quit = $true }
      if ($script:StateDirty) { Save-State }
      # close when no window has asked for anything for 4 minutes, unless something is still going on
      $busy = $script:Transfers.Count -gt 0 -or $State['pending'].Count -gt 0 -or @($State['jobs'] | Where-Object { (G $_ 'state') -eq 'deferred' }).Count -gt 0
      if ($script:Answerer -and -not $script:Answerer.HasExited) { $busy = $true; if (((Get-Date) - $script:LastSeen).TotalMinutes -gt 300) { $script:LastSeen = (Get-Date).AddMinutes(-5) } }   # friends can ask while the game runs
      $idle = ((Get-Date) - $script:LastSeen).TotalMinutes
      if (($idle -gt 4 -and -not $busy) -or $idle -gt 360) { Log 'no window for a while: closing'; $script:Quit = $true }
    }
  } catch { Log "loop: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"; Start-Sleep -Milliseconds 200 }
}
$listener.Stop()
Stop-Answerer
Save-State
Log 'stopped'
Write-Host '  Stopped.'
