<p align="center">
  <img src="app/ui/freedom.png" alt="FREEDOM" height="90">
</p>

<h1 align="center">FREEDOM Mod Manager</h1>

<p align="center">
  A free mod manager for <b>Dirt Town</b> and <b>Farming Simulator 25</b>, made for <b>SLANGER</b>.<br>
  Browse mods, install with one click, switch them on and off, and see what's wrong in plain words.
</p>

<p align="center">
  <a href="https://github.com/ved5150/FREEDOM-Mod-Manager/releases/latest"><b>⬇ Download the latest version</b></a>
  &nbsp;·&nbsp;
  <a href="PATCH%20NOTES.txt">Patch notes</a>
  &nbsp;·&nbsp;
  <a href="READ%20ME%20FIRST.txt">Full guide</a>
</p>

---

## Features

**Dirt Town**
- **Browse Nexus**: every Dirt Town mod on Nexus Mods, with search and sorting. Press Install and the manager does the rest.
- **Steam Workshop**: browse Dirt Town Workshop vehicle mods and sites without leaving the manager.
- **Installed**: every mod you have, from Nexus, the game's own format or the Steam Workshop. Switch mods on and off, see updates, and read why a mod didn't load.
- **Multiplayer**: see which Steam friends are in Dirt Town, compare your mods with theirs in one click, and join. Play with only the host's mods, and get your own back with one button. Or the host makes a code, friends paste it and get a list of exactly what to download or switch off to match, including a one-click switch to the host's mod loader version. Or the host packs all their mods (Nexus, Steam Workshop and their own) into one zip that friends install with one click.
- **Mod Loader**: installs and updates the Dirt Town Mod Loader, and cleans up old copies.
- **Warnings** when the same mod is installed twice (from Nexus *and* the Workshop).

**Farming Simulator 25**
- **ModHub**: browse GIANTS ModHub by category with ratings, screenshots and required mods. Press DOWNLOAD on the mod's page and the manager puts it in your mods folder.
- **Browse Nexus** and **Installed** work for FS25 too. Switched-off mods go to a `mods_disabled` folder.

**Everywhere**
- Mod settings and key bindings without opening files.
- Profiles: save which mods are on, and switch between sets.
- Uninstalled mods go to the Recycle Bin, so nothing is lost by accident.
- **Watch Slanger**: his Twitch, Kick, YouTube and TikTok, with a LIVE NOW badge when he's streaming.

## Install

You need Windows 10 or 11 and Dirt Town on Steam (and/or Farming Simulator 25).

1. **Download** `FREEDOM-Mod-Manager-<version>.zip` from the [latest release](https://github.com/ved5150/FREEDOM-Mod-Manager/releases/latest).
2. **Unblock it**: right-click the zip > Properties > tick **Unblock** > OK. (No Unblock box? Skip this.)
3. **Extract it into your Dirt Town folder**: in Steam, right-click Dirt Town > Manage > Browse local files. You should end up with `Dirt Town\FREEDOM Mod Manager\Setup.cmd`.
4. **Run `Setup.cmd`** and press Install. It makes a desktop shortcut and opens the manager.
   If Windows says "Windows protected your PC", click **More info > Run anyway**.

**Updating:** one click. When a new version is out, press the green **UPDATE** button at the top: FREEDOM downloads it from this page, checks it, and restarts into the new version by itself. Your settings and mods stay put. (On 1.8.1 or older, download the zip once and extract it over your FREEDOM folder.)

Most Dirt Town mods need the free Dirt Town Mod Loader: open the **Mod Loader** tab and follow the "install it" link.

## Is it safe?

FREEDOM is a set of plain PowerShell scripts and one web page, so you can open and read every file. It runs only on your PC. While you play Dirt Town, it gives the list of mods you have on (names, versions and file fingerprints) to Steam friends whose FREEDOM asks for it, through Steam; you can switch that off in the Multiplayer tab. Apart from that it sends nothing about you anywhere. It only talks to Nexus Mods, the Steam Workshop and GIANTS ModHub to list mods, to GitHub to see if a new FREEDOM version is out, and (if you leave it on) to Slanger's channel pages to see if he's live.

Some antivirus programs distrust any unsigned script. If yours blocks it, allow it in Windows Security > Protection history.

## Help

See [READ ME FIRST.txt](READ%20ME%20FIRST.txt) for the full guide and fixes for common problems. Something wrong? Check `FREEDOM Mod Manager\data\fmm.log`, then ask in Slanger's Discord.

## Support

Like the manager? Press **SUPPORT SLANGER** in the app to buy Slanger a coffee. ☕
