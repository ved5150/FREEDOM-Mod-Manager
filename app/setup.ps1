# FREEDOM Mod Manager - setup (shortcuts and Nexus links, for this Windows account only)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
trap { [System.Windows.Forms.MessageBox]::Show("Setup could not start: $($_.Exception.Message)", "FREEDOM Mod Manager") | Out-Null; break }
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$AppDir = $PSScriptRoot
$Root = Split-Path -Parent $AppDir
$Launcher = Join-Path $Root 'FREEDOM Mod Manager.cmd'
$Ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$Ico = Join-Path $AppDir 'ui\icon.ico'
$Name = "FREEDOM Mod Manager"
$Desktop = [Environment]::GetFolderPath('Desktop')
$StartMenu = Join-Path ([Environment]::GetFolderPath('Programs')) $Name
$Wscript = Join-Path $env:SystemRoot 'System32\wscript.exe'

$bg = [Drawing.Color]::FromArgb(18, 14, 12); $fg = [Drawing.Color]::FromArgb(241, 232, 222); $yel = [Drawing.Color]::FromArgb(255, 138, 30); $muted = [Drawing.Color]::FromArgb(171, 155, 143)

$f = New-Object Windows.Forms.Form
$f.Text = "$Name Setup"; $f.ClientSize = New-Object Drawing.Size(620, 470); $f.StartPosition = 'CenterScreen'
$f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.BackColor = $bg; $f.ForeColor = $fg
$f.Font = New-Object Drawing.Font('Segoe UI', 10)
if (Test-Path -LiteralPath $Ico) { $f.Icon = New-Object Drawing.Icon($Ico) }

$stripe = New-Object Windows.Forms.Panel; $stripe.SetBounds(0, 0, 620, 6); $stripe.BackColor = $yel; $f.Controls.Add($stripe)
function New-Pic([string]$file, $x, $y, $w2, $h2) { $pb = New-Object Windows.Forms.PictureBox; $pb.SetBounds($x, $y, $w2, $h2); $pb.SizeMode = 'Zoom'; $pb.BackColor = $bg; $pp = Join-Path $AppDir "ui\$file"; if (Test-Path -LiteralPath $pp) { $pb.Image = [Drawing.Image]::FromFile($pp) }; $f.Controls.Add($pb) }
New-Pic 'freedom.png' 26 16 230 52
New-Pic 'shield.png' 500 14 96 115
$s = New-Object Windows.Forms.Label; $s.Text = 'MOD MANAGER FOR DIRT TOWN  -  SETUP  -  SLANGER'; $s.ForeColor = $yel; $s.Font = New-Object Drawing.Font('Bahnschrift', 10); $s.SetBounds(30, 72, 460, 22); $f.Controls.Add($s)

$w = New-Object Windows.Forms.Label
$w.Text = "This sets up FREEDOM Mod Manager on this PC:`r`n`r`n" +
  "  -  Browse the Dirt Town mods on Nexus, install with one click: the download is put in place by itself.`r`n" +
  "  -  Switch mods on and off, see updates and problems, change mod settings.`r`n" +
  "  -  Works with the Dirt Town Mod Loader you already have. Your installed mods keep working.`r`n`r`n" +
  "Installs for your Windows account only, no administrator rights needed. Nothing changes until you press Install."
$w.SetBounds(30, 104, 460, 156); $f.Controls.Add($w)

function New-Check($text, $y, $on) { $c = New-Object Windows.Forms.CheckBox; $c.Text = $text; $c.Checked = $on; $c.SetBounds(32, $y, 560, 26); $f.Controls.Add($c); return $c }
$cDesk = New-Check 'A shortcut on the desktop' 266 $true
$cStart = New-Check 'A shortcut in the Start menu' 294 $true
$cNxm = New-Check 'Open Nexus "Mod Manager Download" links with it (needs your Nexus API key)' 322 $false
$cRun = New-Check "Start FREEDOM Mod Manager when done" 350 $true

$status = New-Object Windows.Forms.Label; $status.ForeColor = $muted; $status.SetBounds(30, 386, 560, 22); $f.Controls.Add($status)

function New-Button($text, $x, $w2) { $b = New-Object Windows.Forms.Button; $b.Text = $text; $b.SetBounds($x, 418, $w2, 34); $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderColor = [Drawing.Color]::FromArgb(67, 74, 85); $f.Controls.Add($b); return $b }
$bRemove = New-Button 'Remove shortcuts' 30 150
$bCancel = New-Button 'Cancel' 384 96
$bInstall = New-Button 'Install' 490 100
$bInstall.BackColor = $yel; $bInstall.ForeColor = [Drawing.Color]::FromArgb(20, 20, 20); $bInstall.Font = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)
$f.AcceptButton = $bInstall; $f.CancelButton = $bCancel

function Make-Shortcut([string]$path) {
  $sh = New-Object -ComObject WScript.Shell
  $lnk = $sh.CreateShortcut($path)
  $lnk.TargetPath = $Launcher
  $lnk.WorkingDirectory = $Root
  $lnk.IconLocation = "$Ico,0"
  $lnk.Description = 'Mod manager for Dirt Town'
  $lnk.Save()
}

function Set-Nxm([bool]$on) {
  $k = 'HKCU:\Software\Classes\nxm'
  $cmd = "`"$Ps`" -NoProfile -ExecutionPolicy Bypass -File `"$AppDir\fmm.ps1`" -Nxm `"%1`""
  $settingsFile = Join-Path $Root 'data\settings.json'
  if ($on) {
    New-Item -Path "$k\shell\open\command" -Force | Out-Null
    Set-ItemProperty -Path $k -Name '(default)' -Value 'URL:NXM Protocol'
    Set-ItemProperty -Path $k -Name 'URL Protocol' -Value ''
    Set-ItemProperty -Path "$k\shell\open\command" -Name '(default)' -Value $cmd
  } else {
    try { $cur = (Get-ItemProperty -Path "$k\shell\open\command" -ErrorAction Stop).'(default)'; if ($cur -eq $cmd) { Remove-Item -Path $k -Recurse -Force } } catch {}
  }
  # tell the app
  New-Item -ItemType Directory -Path (Join-Path $Root 'data') -Force | Out-Null
  $o = @{}
  if (Test-Path -LiteralPath $settingsFile) { try { (Get-Content -LiteralPath $settingsFile -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $o[$_.Name] = $_.Value } } catch {} }
  $o['nxmHandler'] = $on
  [IO.File]::WriteAllText($settingsFile, ($o | ConvertTo-Json), (New-Object Text.UTF8Encoding($false)))
}

$bInstall.Add_Click({
    try {
      # shortcuts of the old name (Freedom's Mod Manager) go away
      $oldName = "Freedom's Mod Manager"
      foreach ($o in @((Join-Path $Desktop "$oldName.lnk"), (Join-Path ([Environment]::GetFolderPath('Programs')) $oldName))) { if (Test-Path -LiteralPath $o) { Remove-Item -LiteralPath $o -Recurse -Force } }
      if ($cDesk.Checked) { Make-Shortcut (Join-Path $Desktop "$Name.lnk") }
      if ($cStart.Checked) { New-Item -ItemType Directory -Path $StartMenu -Force | Out-Null; Make-Shortcut (Join-Path $StartMenu "$Name.lnk") }
      if ($cNxm.Checked) { Set-Nxm $true }
      if ($cRun.Checked) { Start-Process -FilePath $Launcher }
      [Windows.Forms.MessageBox]::Show("FREEDOM Mod Manager is set up.", "$Name Setup") | Out-Null
      $f.Close()
    } catch { $status.ForeColor = [Drawing.Color]::FromArgb(232, 87, 63); $status.Text = 'Something went wrong: ' + $_.Exception.Message }
  })
$bRemove.Add_Click({
    try {
      $d = Join-Path $Desktop "$Name.lnk"; if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Force }
      if (Test-Path -LiteralPath $StartMenu) { Remove-Item -LiteralPath $StartMenu -Recurse -Force }
      Set-Nxm $false
      $status.Text = "Shortcuts and the Nexus link handler are removed. To remove it all, delete the folder $Root."
    } catch { $status.Text = 'Something went wrong: ' + $_.Exception.Message }
  })
$bCancel.Add_Click({ $f.Close() })
[void]$f.ShowDialog()
