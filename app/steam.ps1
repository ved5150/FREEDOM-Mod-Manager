# FREEDOM Mod Manager - Steam helper. FREEDOM starts it by itself; it is not meant to be run by hand.
# Talks to the Steam that is already signed in on this PC, through the Steam library that ships with Dirt Town.
#   -Mode list     friends in Dirt Town and who has a game open
#   -Mode ask      get one friend's share code from their FREEDOM
#   -Mode answer   while Dirt Town runs: give this PC's share code to Steam friends who ask, nobody else
param([string]$Mode, [string]$GameDir, [string]$Out = '', [string]$To = '0', [string]$CodeFile = '', [int]$ParentPid = 0)
$ErrorActionPreference = 'Stop'
$Utf8 = New-Object Text.UTF8Encoding($false)
function Write-Result($o) {
  if (-not $Out) { return }
  [IO.File]::WriteAllText($Out + '.tmp', (ConvertTo-Json $o -Depth 5 -Compress), $Utf8)
  if (Test-Path -LiteralPath $Out) { Remove-Item -LiteralPath $Out -Force }
  Move-Item -LiteralPath ($Out + '.tmp') -Destination $Out
}
$started = $false
try {
  if (-not [Environment]::Is64BitProcess) { throw 'This needs 64-bit Windows PowerShell.' }
  $dll = Join-Path $GameDir 'steam_api64.dll'
  if (-not (Test-Path -LiteralPath $dll)) { throw 'The Steam library was not found in the Dirt Town folder.' }
  $sig = Get-AuthenticodeSignature -LiteralPath $dll
  if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Valve') { throw 'The Steam library in the Dirt Town folder is not the one from Valve.' }
  Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class FmmSteam {
  [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] public static extern IntPtr LoadLibraryW(string path);
  const string D = "steam_api64"; const CallingConvention C = CallingConvention.Cdecl;
  [DllImport(D, CallingConvention = C)] public static extern int SteamAPI_InitFlat(byte[] err1024);
  [DllImport(D, CallingConvention = C)] public static extern void SteamAPI_Shutdown();
  [DllImport(D, CallingConvention = C)] static extern int SteamAPI_GetHSteamPipe();
  [DllImport(D, CallingConvention = C)] static extern void SteamAPI_ManualDispatch_Init();
  [DllImport(D, CallingConvention = C)] static extern void SteamAPI_ManualDispatch_RunFrame(int pipe);
  [DllImport(D, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ManualDispatch_GetNextCallback(int pipe, out Callback cb);
  [DllImport(D, CallingConvention = C)] static extern void SteamAPI_ManualDispatch_FreeLastCallback(int pipe);
  [DllImport(D, CallingConvention = C)] static extern IntPtr SteamAPI_SteamFriends_v017();
  [DllImport(D, CallingConvention = C)] static extern IntPtr SteamAPI_SteamUser_v023();
  [DllImport(D, CallingConvention = C)] static extern ulong SteamAPI_ISteamUser_GetSteamID(IntPtr self);
  [DllImport(D, CallingConvention = C)] static extern IntPtr SteamAPI_SteamNetworkingMessages_SteamAPI_v002();
  [DllImport(D, CallingConvention = C)] static extern int SteamAPI_ISteamFriends_GetFriendRelationship(IntPtr self, ulong id);
  [DllImport(D, CallingConvention = C)] static extern int SteamAPI_ISteamFriends_GetFriendCount(IntPtr self, int flags);
  [DllImport(D, CallingConvention = C)] static extern ulong SteamAPI_ISteamFriends_GetFriendByIndex(IntPtr self, int i, int flags);
  [DllImport(D, CallingConvention = C)] static extern IntPtr SteamAPI_ISteamFriends_GetFriendPersonaName(IntPtr self, ulong id);
  [DllImport(D, CallingConvention = C)] static extern int SteamAPI_ISteamNetworkingMessages_SendMessageToUser(IntPtr self, byte[] ident, byte[] data, uint len, int flags, int channel);
  [DllImport(D, CallingConvention = C)] static extern int SteamAPI_ISteamNetworkingMessages_ReceiveMessagesOnChannel(IntPtr self, int channel, IntPtr[] msgs, int max);
  [DllImport(D, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamNetworkingMessages_AcceptSessionWithUser(IntPtr self, byte[] ident);
  [DllImport(D, CallingConvention = C)] static extern void SteamAPI_SteamNetworkingMessage_t_Release(IntPtr msg);

  [StructLayout(LayoutKind.Sequential, Pack = 8)] struct Callback { public int User; public int Id; public IntPtr Param; public int Size; }
  public class Msg { public ulong From; public string Text; }
  public const int Channel = 4781;
  public static List<string> Notes = new List<string>();
  static int pipe; static IntPtr friends, net;

  public static void Start() {
    SteamAPI_ManualDispatch_Init(); pipe = SteamAPI_GetHSteamPipe();
    friends = SteamAPI_SteamFriends_v017(); net = SteamAPI_SteamNetworkingMessages_SteamAPI_v002();
    if (friends == IntPtr.Zero || net == IntPtr.Zero) throw new Exception("this Steam library lacks the friends or messages interface");
  }
  // SteamNetworkingIdentity: int type (16 = Steam id), int size, 128 bytes
  static byte[] Ident(ulong id) { byte[] b = new byte[136]; BitConverter.GetBytes(16).CopyTo(b, 0); BitConverter.GetBytes(8).CopyTo(b, 4); BitConverter.GetBytes(id).CopyTo(b, 8); return b; }
  public static ulong Me() { return SteamAPI_ISteamUser_GetSteamID(SteamAPI_SteamUser_v023()); }
  public static bool IsFriend(ulong id) { return SteamAPI_ISteamFriends_GetFriendRelationship(friends, id) == 3; }
  public static string Name(ulong id) {
    IntPtr p = SteamAPI_ISteamFriends_GetFriendPersonaName(friends, id); if (p == IntPtr.Zero) return "";
    int n = 0; while (Marshal.ReadByte(p, n) != 0) n++; byte[] b = new byte[n]; Marshal.Copy(p, b, 0, n); return Encoding.UTF8.GetString(b);
  }
  public static ulong[] Friends() { int n = SteamAPI_ISteamFriends_GetFriendCount(friends, 4); ulong[] r = new ulong[Math.Max(n, 0)]; for (int i = 0; i < r.Length; i++) r[i] = SteamAPI_ISteamFriends_GetFriendByIndex(friends, i, 4); return r; }
  public static void Pump() {
    SteamAPI_ManualDispatch_RunFrame(pipe); Callback cb;
    while (SteamAPI_ManualDispatch_GetNextCallback(pipe, out cb)) {
      try {
        if (cb.Id == 1251 && cb.Size >= 16) {          // someone wants to send us messages
          ulong id = (ulong)Marshal.ReadInt64(cb.Param, 8);
          if (IsFriend(id) || id == Me()) { SteamAPI_ISteamNetworkingMessages_AcceptSessionWithUser(net, Ident(id)); Notes.Add("a friend connected"); } else Notes.Add("refused someone who is not a friend");
        } else if (cb.Id == 1252) Notes.Add("a connection failed");
      } finally { SteamAPI_ManualDispatch_FreeLastCallback(pipe); }
    }
  }
  public static int Send(ulong to, string text) { byte[] d = Encoding.UTF8.GetBytes(text); return SteamAPI_ISteamNetworkingMessages_SendMessageToUser(net, Ident(to), d, (uint)d.Length, 8 | 32, Channel); }
  public static List<Msg> Read() {
    List<Msg> r = new List<Msg>(); IntPtr[] m = new IntPtr[16]; int n = SteamAPI_ISteamNetworkingMessages_ReceiveMessagesOnChannel(net, Channel, m, 16);
    for (int i = 0; i < n; i++) {
      try {
        int len = Marshal.ReadInt32(m[i], 8); ulong from = (ulong)Marshal.ReadInt64(m[i], 24);
        if (len > 0 && len <= 400000 && (IsFriend(from) || from == Me())) { byte[] b = new byte[len]; Marshal.Copy(Marshal.ReadIntPtr(m[i], 0), b, 0, len); r.Add(new Msg { From = from, Text = Encoding.UTF8.GetString(b) }); }
      } finally { SteamAPI_SteamNetworkingMessage_t_Release(m[i]); }
    }
    return r;
  }
  // CGameID, ip, ports, lobby: 24 bytes
  [StructLayout(LayoutKind.Sequential, Pack = 8)] struct GameInfo { public ulong GameId; public uint Ip; public ushort P1; public ushort P2; public ulong Lobby; }
  [DllImport(D, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamFriends_GetFriendGamePlayed(IntPtr self, ulong id, out GameInfo info);
  [DllImport(D, CallingConvention = C)] static extern void SteamAPI_ISteamFriends_RequestFriendRichPresence(IntPtr self, ulong id);
  [DllImport(D, CallingConvention = C, CharSet = CharSet.Ansi)] static extern IntPtr SteamAPI_ISteamFriends_GetFriendRichPresence(IntPtr self, ulong id, string key);
  public static uint AppOf(ulong id) { GameInfo g; return SteamAPI_ISteamFriends_GetFriendGamePlayed(friends, id, out g) ? (uint)(g.GameId & 0xFFFFFF) : 0; }
  public static void AskPresence(ulong id) { SteamAPI_ISteamFriends_RequestFriendRichPresence(friends, id); }
  public static string Connect(ulong id) { IntPtr p = SteamAPI_ISteamFriends_GetFriendRichPresence(friends, id, "connect"); return p == IntPtr.Zero ? "" : Marshal.PtrToStringAnsi(p); }
}
'@
  if ([FmmSteam]::LoadLibraryW($dll) -eq [IntPtr]::Zero) { throw 'The Steam library could not be loaded.' }
  $env:SteamAppId = '5275590'; $env:SteamGameId = '5275590'   # for this process only
  $err = New-Object byte[] 1024
  if ([FmmSteam]::SteamAPI_InitFlat($err) -ne 0) { throw 'Steam did not answer. Start Steam and sign in with the account that has Dirt Town.' }
  $started = $true
  [FmmSteam]::Start()
  $sw = [Diagnostics.Stopwatch]::StartNew()

  if ($Mode -eq 'list') {
    while ($sw.Elapsed.TotalSeconds -lt 1.5) { [FmmSteam]::Pump(); Start-Sleep -Milliseconds 50 }
    $ids = @([FmmSteam]::Friends() | Where-Object { [FmmSteam]::AppOf($_) -eq 5275590 })
    foreach ($id in $ids) { [FmmSteam]::AskPresence($id) }
    $sw.Restart()
    while ($ids.Count -and $sw.Elapsed.TotalSeconds -lt 2.5) { [FmmSteam]::Pump(); Start-Sleep -Milliseconds 50 }
    $list = @(foreach ($id in $ids) {
        $c = [FmmSteam]::Connect($id).Trim()
        if ($c -notmatch '^\+connect(_lobby)? \d{15,20}$') { $c = '' }
        # ids as text: JavaScript rounds numbers this long
        @{ id = [string]$id; name = [FmmSteam]::Name($id); hosting = [bool]$c; connect = $c }
      })
    Write-Result @{ ok = $true; friends = $list }
  }
  elseif ($Mode -eq 'ask') {
    $id = [uint64]$To; $got = ''; $asked = -99
    if (-not [FmmSteam]::IsFriend($id)) { throw 'That is not one of your Steam friends.' }
    while (-not $got -and $sw.Elapsed.TotalSeconds -lt 20) {
      if ($sw.Elapsed.TotalSeconds - $asked -gt 6) { $asked = $sw.Elapsed.TotalSeconds; [void][FmmSteam]::Send($id, 'FMM?1') }
      [FmmSteam]::Pump()
      foreach ($m in [FmmSteam]::Read()) { if ($m.From -eq $id -and $m.Text -cmatch '^FMM!1\n(FMM1-\S+)$') { $got = $matches[1] } }
      Start-Sleep -Milliseconds 50
    }
    if (-not $got) { throw 'no answer' }
    Write-Result @{ ok = $true; code = $got }
  }
  elseif ($Mode -eq 'answer') {
    $next = 0; $last = @{}
    while ($true) {
      if ($sw.Elapsed.TotalSeconds -ge $next) {
        $next = $sw.Elapsed.TotalSeconds + 2
        # leaves with the game (Steam would go on showing it as played) and with FREEDOM
        if (-not (Get-Process -Name dirttown -ErrorAction SilentlyContinue)) { break }
        if ($ParentPid -and -not (Get-Process -Id $ParentPid -ErrorAction SilentlyContinue)) { break }
      }
      [FmmSteam]::Pump()
      foreach ($m in [FmmSteam]::Read()) {
        if ($m.Text -cne 'FMM?1') { continue }
        $k = [string]$m.From
        if ($last.ContainsKey($k) -and $sw.Elapsed.TotalSeconds - $last[$k] -lt 2) { continue }
        $last[$k] = $sw.Elapsed.TotalSeconds
        $code = ''; try { $code = [IO.File]::ReadAllText($CodeFile).Trim() } catch {}
        if ($code) { [void][FmmSteam]::Send($m.From, "FMM!1`n" + $code) }
      }
      [FmmSteam]::Notes.Clear()
      Start-Sleep -Milliseconds 100
    }
  }
  else { throw 'Unknown mode.' }
} catch { Write-Result @{ ok = $false; error = $_.Exception.Message } }
finally { if ($started) { [FmmSteam]::SteamAPI_Shutdown() } }
