# FREEDOM Mod Manager - test: which Steam friends are in Dirt Town, and who has a game open to join.
# Not part of the released zip. Reads your friends list through the Steam library that ships with the game;
# nothing is saved or sent anywhere. While it runs (a few seconds) Steam may show you as playing Dirt Town.
#
#   powershell -ExecutionPolicy Bypass -File dev\steam-friends-test.ps1            names of friends in Dirt Town
#   powershell -ExecutionPolicy Bypass -File dev\steam-friends-test.ps1 -CountsOnly   numbers only, no names
param(
  [string]$GameDir = 'C:\Program Files (x86)\Steam\steamapps\common\Dirt Town',
  [int]$Seconds = 4,
  [switch]$CountsOnly
)
$ErrorActionPreference = 'Stop'
$AppId = 5275590

if (-not [Environment]::Is64BitProcess) { throw 'Run this in 64-bit PowerShell: the Steam library is 64-bit.' }
$dll = Join-Path $GameDir 'steam_api64.dll'
if (-not (Test-Path -LiteralPath $dll)) { throw "steam_api64.dll was not found in $GameDir. Give the game's folder with -GameDir." }
$sig = Get-AuthenticodeSignature -LiteralPath $dll
if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Valve') { throw 'steam_api64.dll is not signed by Valve: not loading it.' }

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class FmmSteam {
  [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)]
  public static extern IntPtr LoadLibraryW(string path);

  const string D = "steam_api64";
  const CallingConvention C = CallingConvention.Cdecl;

  // CGameID, ip, ports, lobby: 24 bytes
  [StructLayout(LayoutKind.Sequential, Pack = 8)]
  public struct GameInfo { public ulong GameId; public uint Ip; public ushort GamePort; public ushort QueryPort; public ulong Lobby; }

  [DllImport(D, CallingConvention = C)] public static extern int SteamAPI_InitFlat(byte[] err1024);
  [DllImport(D, CallingConvention = C)] public static extern void SteamAPI_Shutdown();
  [DllImport(D, CallingConvention = C)] public static extern void SteamAPI_RunCallbacks();
  [DllImport(D, CallingConvention = C)] public static extern IntPtr SteamAPI_SteamFriends_v017();
  [DllImport(D, CallingConvention = C)] public static extern int SteamAPI_ISteamFriends_GetFriendCount(IntPtr self, int flags);
  [DllImport(D, CallingConvention = C)] public static extern ulong SteamAPI_ISteamFriends_GetFriendByIndex(IntPtr self, int i, int flags);
  [DllImport(D, CallingConvention = C)] public static extern int SteamAPI_ISteamFriends_GetFriendPersonaState(IntPtr self, ulong id);
  [DllImport(D, CallingConvention = C)] public static extern IntPtr SteamAPI_ISteamFriends_GetFriendPersonaName(IntPtr self, ulong id);
  [DllImport(D, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)]
  public static extern bool SteamAPI_ISteamFriends_GetFriendGamePlayed(IntPtr self, ulong id, out GameInfo info);

  [DllImport(D, CallingConvention = C)] public static extern void SteamAPI_ISteamFriends_RequestFriendRichPresence(IntPtr self, ulong id);
  [DllImport(D, CallingConvention = C)] public static extern int SteamAPI_ISteamFriends_GetFriendRichPresenceKeyCount(IntPtr self, ulong id);
  [DllImport(D, CallingConvention = C)] public static extern IntPtr SteamAPI_ISteamFriends_GetFriendRichPresenceKeyByIndex(IntPtr self, ulong id, int i);
  [DllImport(D, CallingConvention = C, CharSet = CharSet.Ansi)] public static extern IntPtr SteamAPI_ISteamFriends_GetFriendRichPresence(IntPtr self, ulong id, string key);

  public static string Utf8(IntPtr p) {
    if (p == IntPtr.Zero) return "";
    int n = 0; while (Marshal.ReadByte(p, n) != 0) n++;
    byte[] b = new byte[n]; Marshal.Copy(p, b, 0, n);
    return Encoding.UTF8.GetString(b);
  }
}
'@

if ([FmmSteam]::LoadLibraryW($dll) -eq [IntPtr]::Zero) { throw "Could not load steam_api64.dll (Windows error $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))." }

# tells the Steam library which game this is, for this process only
$env:SteamAppId = "$AppId"; $env:SteamGameId = "$AppId"
$err = New-Object byte[] 1024
$rc = [FmmSteam]::SteamAPI_InitFlat($err)
if ($rc -ne 0) {
  $msg = [Text.Encoding]::UTF8.GetString($err).Split([char]0)[0]
  Write-Output "Steam said no ($rc): $msg"
  Write-Output 'Steam has to be running, signed in to an account that owns Dirt Town.'
  exit 1
}
try {
  $fr = [FmmSteam]::SteamAPI_SteamFriends_v017()
  if ($fr -eq [IntPtr]::Zero) { throw 'This Steam library has no friends interface v017.' }
  $until = (Get-Date).AddSeconds($Seconds)
  while ((Get-Date) -lt $until) { [FmmSteam]::SteamAPI_RunCallbacks(); Start-Sleep -Milliseconds 100 }

  $flag = 4   # k_EFriendFlagImmediate: accepted friends
  $n = [FmmSteam]::SteamAPI_ISteamFriends_GetFriendCount($fr, $flag)
  $online = 0; $inGame = 0; $dt = New-Object System.Collections.ArrayList
  for ($i = 0; $i -lt $n; $i++) {
    $id = [FmmSteam]::SteamAPI_ISteamFriends_GetFriendByIndex($fr, $i, $flag)
    if ([FmmSteam]::SteamAPI_ISteamFriends_GetFriendPersonaState($fr, $id) -gt 0) { $online++ }
    $gi = New-Object FmmSteam+GameInfo
    if (-not [FmmSteam]::SteamAPI_ISteamFriends_GetFriendGamePlayed($fr, $id, [ref]$gi)) { continue }
    $inGame++
    if (($gi.GameId -band 0xFFFFFF) -ne $AppId) { continue }   # the low 24 bits are the app id
    [void]$dt.Add(@{ name = [FmmSteam]::Utf8([FmmSteam]::SteamAPI_ISteamFriends_GetFriendPersonaName($fr, $id)); id = $id; lobby = ($gi.Lobby -ne 0); open = ($gi.Lobby -ne 0); keys = '' })
  }
  # the game's own status for friends: its 'connect' value is what Steam's Join Game button uses
  foreach ($f in $dt) { [FmmSteam]::SteamAPI_ISteamFriends_RequestFriendRichPresence($fr, $f.id) }
  $until = (Get-Date).AddSeconds($(if ($dt.Count) { 3 } else { 0 }))
  while ((Get-Date) -lt $until) { [FmmSteam]::SteamAPI_RunCallbacks(); Start-Sleep -Milliseconds 100 }
  foreach ($f in $dt) {
    $kc = [FmmSteam]::SteamAPI_ISteamFriends_GetFriendRichPresenceKeyCount($fr, $f.id)
    $ks = @(); for ($k = 0; $k -lt $kc; $k++) { $ks += [FmmSteam]::Utf8([FmmSteam]::SteamAPI_ISteamFriends_GetFriendRichPresenceKeyByIndex($fr, $f.id, $k)) }
    $con = [FmmSteam]::Utf8([FmmSteam]::SteamAPI_ISteamFriends_GetFriendRichPresence($fr, $f.id, 'connect'))
    if ($con) { $f.open = $true }
    # the ids in it let anyone join: show only its shape
    $f.keys = "lobby shown: $($f.lobby), status keys: $(if ($ks) { $ks -join ', ' } else { 'none' }), connect: $(if ($con) { $con -replace '\d{6,}', '<id>' } else { 'none' })"
  }
  Write-Output "Friends: $n, online: $online, in a game: $inGame, in Dirt Town: $($dt.Count), with a game you can join: $(@($dt | Where-Object { $_.open }).Count)"
  if (-not $CountsOnly) {
    foreach ($f in $dt) { Write-Output ("  {0}: {1}" -f $f.name, $(if ($f.open) { 'has a game open (join link available)' } else { 'in Dirt Town, no open game visible' })); Write-Output "      ($($f.keys))" }
  }
} finally { [FmmSteam]::SteamAPI_Shutdown() }
