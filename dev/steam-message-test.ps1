# FREEDOM Mod Manager - test: can two FREEDOMs send each other a code through Steam?
# Not part of the released zip. Sends made-up text only, to one friend, and only answers Steam friends.
# While it runs Steam may show you as playing Dirt Town.
#
#   host:    powershell -ExecutionPolicy Bypass -File steam-message-test.ps1 -Answer
#   friend:  powershell -ExecutionPolicy Bypass -File steam-message-test.ps1 -Ask "host's Steam name"
#   alone:   powershell -ExecutionPolicy Bypass -File steam-message-test.ps1 -Self
param(
  [string]$GameDir = 'C:\Program Files (x86)\Steam\steamapps\common\Dirt Town',
  [switch]$Answer, [string]$Ask = '', [switch]$Self, [int]$Seconds = 0
)
$ErrorActionPreference = 'Stop'
if (-not [Environment]::Is64BitProcess) { throw 'Run this in 64-bit PowerShell: the Steam library is 64-bit.' }
if (-not ($Answer -or $Ask -or $Self)) { throw 'Say -Answer, -Ask "name" or -Self.' }
$dll = Join-Path $GameDir 'steam_api64.dll'
if (-not (Test-Path -LiteralPath $dll)) { throw "steam_api64.dll was not found in $GameDir. Give the game's folder with -GameDir." }
$sig = Get-AuthenticodeSignature -LiteralPath $dll
if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Valve') { throw 'steam_api64.dll is not signed by Valve: not loading it.' }

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class FmmMsg {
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
  public const int Channel = 4782;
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
}
'@
if ([FmmMsg]::LoadLibraryW($dll) -eq [IntPtr]::Zero) { throw 'Could not load steam_api64.dll.' }
$env:SteamAppId = '5275590'; $env:SteamGameId = '5275590'
$err = New-Object byte[] 1024
$rc = [FmmMsg]::SteamAPI_InitFlat($err)
if ($rc -ne 0) { Write-Output "Steam said no ($rc): $([Text.Encoding]::UTF8.GetString($err).Split([char]0)[0])"; exit 1 }
$fake = 'FMMTEST!' + ('0123456789abcdef' * 2500)   # 40 KB, about what a long mod list takes
try {
  [FmmMsg]::Start()
  if (-not $Seconds) { $Seconds = $(if ($Answer) { 600 } else { 30 }) }
  $to = [uint64]0
  if ($Self) { $to = [FmmMsg]::Me() }
  elseif ($Ask) {
    $hit = @([FmmMsg]::Friends() | Where-Object { [FmmMsg]::Name($_) -ieq $Ask })
    if ($hit.Count -ne 1) { Write-Output "Found $($hit.Count) friends called $Ask."; exit 1 }
    $to = $hit[0]
  }
  if ($to) { Write-Output "asked (Steam result $([FmmMsg]::Send($to, 'FMMTEST?')), 1 = sent)" } else { Write-Output "Waiting for friends to ask, for $Seconds seconds. Dirt Town can be open." }
  $sw = [Diagnostics.Stopwatch]::StartNew(); $done = $false
  while (-not $done -and $sw.Elapsed.TotalSeconds -lt $Seconds) {
    [FmmMsg]::Pump()
    foreach ($n in [FmmMsg]::Notes.ToArray()) { Write-Output "  $n" }; [FmmMsg]::Notes.Clear()
    foreach ($m in [FmmMsg]::Read()) {
      if ($m.Text -ceq 'FMMTEST?' -and ($Answer -or $Self)) { Write-Output "  asked: answered with $($fake.Length) characters (Steam result $([FmmMsg]::Send($m.From, $fake)))" }
      elseif ($m.Text.StartsWith('FMMTEST!')) { Write-Output "GOT THE ANSWER after $([Math]::Round($sw.Elapsed.TotalSeconds, 1)) s, complete: $($m.Text -ceq $fake)"; $done = $true }
    }
    Start-Sleep -Milliseconds 50
  }
  if (-not $Answer -and -not $done) { Write-Output 'No answer.' }
} finally { [FmmMsg]::SteamAPI_Shutdown() }
