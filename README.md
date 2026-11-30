# GoXLR Fader Sync

Make an OBS audio source follow a GoXLR fader. This fork of [GoXLR Fader Sync](https://github.com/parzival-space/obs-goxlr-fader-sync-plugin) works with the GoXLR Full and Mini.

[Downloads](https://github.com/NOFEXtreme/obs-goxlr-fader-sync-plugin/releases) · [Installation](#installation) · [Usage](#usage)

## Features

- Matches OBS volume to the GoXLR volume curve, including complete silence at the bottom of the fader.
- Supports GoXLR channels and Submix A or B where available.
- Lets you adjust the volume offset and choose how GoXLR mute affects OBS.
- Keeps the current volume and mute state when GoXLR Utility disconnects and resumes sync when it reconnects.

![Gain at zero offset for the NOFEXtreme fork and Original Fader Sync. The fork reaches −∞ at the bottom of the fader.](volume-curve.svg)

The curve matches the measured GoXLR Full levels within 0.003 dB on firmware `1.5.1.901`.

## Requirements

- [OBS Studio](https://obsproject.com/) 30.0.0 or later on Windows or native Linux, x64. Linux also needs glibc 2.34 or later.
- [GoXLR Utility](https://github.com/GoXLR-on-Linux/goxlr-utility) 1.0 or later on the OBS computer. Enable its HTTP server and connect your GoXLR.

## Installation

Close OBS Studio and download the installer or ZIP for your setup. [Releases](https://github.com/NOFEXtreme/obs-goxlr-fader-sync-plugin/releases)

If you already use the original GoXLR Fader Sync plugin, you can install this version over it without uninstalling it first. Your existing filters and settings will be preserved.

If you install from a ZIP, replace the existing plugin files using the appropriate layout for your OBS version. When replacing the original 1.4.0 package, remove its old `bin/64bit/UtilityClient.pdb` and its `data` folder if empty.

### Windows

The Windows installer is unsigned, so Microsoft Defender SmartScreen may display a warning. Verify your download using `SHA256SUMS.txt` before proceeding.

Run `FaderSyncPlugin-win-x64-installer.exe` and check the OBS folder and installation type. Choose **Portable** for a portable OBS copy, including one you start with `--portable`.

Existing filters keep their settings. Uninstall from **Installed apps** in Windows.

<details>
<summary>Install from a Windows ZIP</summary>

| OBS installation | Extract |
| --- | --- |
| OBS 33 or later, Standard or Steam | `FaderSyncPlugin-win-x64.zip` into `%ProgramData%\obs-studio\plugins` |
| OBS 30–32, Standard or Steam | `FaderSyncPlugin-win-x64-obs32.zip` into `%ProgramData%\obs-studio\plugins` |
| OBS 30–32, Portable | `FaderSyncPlugin-win-x64-portable.zip` into the portable OBS folder |

Use the installer for portable OBS 33 or later. When replacing a ZIP install in a different folder, remove the old Fader Sync files so OBS has one copy to load.

</details>

### Linux

| OBS version | Extract |
| --- | --- |
| OBS 33 or later | `FaderSyncPlugin-linux-x64.zip` into `$XDG_DATA_HOME/obs-studio/plugins` |
| OBS 30–32 | `FaderSyncPlugin-linux-x64-obs32.zip` into `$XDG_CONFIG_HOME/obs-studio/plugins` |

`XDG_DATA_HOME` defaults to `~/.local/share` and `XDG_CONFIG_HOME` to `~/.config`.

When switching to OBS 33 or later, install the new ZIP and remove the old `bin/64bit/FaderSyncPlugin.so` and `LICENSE` from the `FaderSyncPlugin` folder under the old path. If you installed through a system package or a custom plugin path, update it the same way.

To uninstall a ZIP installation, remove its plugin files from the folder where you extracted it.

## Usage

1. Start GoXLR Utility and OBS Studio.
2. Open **Filters** for an audio source and add **Sync volume with GoXLR Channel**.
3. Select **Device** and **Channel**. Use one active sync filter per source.

- **Submix** chooses A or B when the channel has separate levels.
- **Volume Offset (dB)** changes the level by up to ±60 dB. A silent fader stays silent.
- With **Sync OBS mute button**, GoXLR controls the OBS mute button. With **Manual OBS mute button**, GoXLR mutes by setting volume to zero and leaves the OBS mute button under your control.
- **Verbose Logging** records volume and mute changes in the OBS log.

GoXLR mute to **All**, **Stream Mix**, or **Stream Mix + VOD** silences the source. VOD-only mute leaves it active. Capture audio before the GoXLR fader changes its level so the gain is applied once. The tested Chat capture path already applies its own dynamics processing.

## Development

<details>
<summary>Build from source</summary>

Use the [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) pinned in `global.json` and its [Native AOT prerequisites](https://learn.microsoft.com/dotnet/core/deploying/native-aot/#prerequisites).

- **Windows.** Run `./scripts/build-windows.ps1` with PowerShell 7 and [Inno Setup 7](https://jrsoftware.org/isdl.php). Pass `-Install` to install the build.
- **Linux.** Run `bash scripts/build-linux.sh`. Pass `--install` to install for the native `obs` on your `PATH`. On OBS 33 or later, this moves recognized older copies to the new layout.

In Rider, use **Build** or **Build & Install** for your platform. Release archives include the plugin’s license and dependency source links.

</details>

Report issues in the [issue tracker](https://github.com/NOFEXtreme/obs-goxlr-fader-sync-plugin/issues).

## Credits

Substantially reworked and maintained by NOFEXtreme.

Based on [GoXLR Fader Sync](https://github.com/parzival-space/obs-goxlr-fader-sync-plugin) by [Malte Linke](https://github.com/parzival-space), a port of the original [GoXLR OBS Fader Sync](https://github.com/FrostyCoolSlug/goxlr-obs-fader-sync) by [Craig McLure](https://github.com/FrostyCoolSlug).

This plugin uses [NetObsBindings](https://github.com/kostya9/NetObsBindings) and is available under the [MIT License](LICENSE).
