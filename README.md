# GoXLR Fader Sync

Control the volume of an OBS audio source with a GoXLR fader. This fork of [GoXLR Fader Sync](https://github.com/parzival-space/obs-goxlr-fader-sync-plugin) works with the GoXLR Full and Mini.

[Downloads](https://github.com/NOFEXtreme/obs-goxlr-fader-sync-plugin/releases) · [Installation](#installation) · [Usage](#usage)

## Features

- Uses a measured volume curve to match GoXLR levels in OBS, down to complete silence.
- Keeps the current volume and mute state when GoXLR Utility disconnects and resumes sync automatically.
- Supports GoXLR channels and Submix A or B where available.
- Lets you adjust the volume offset and choose how GoXLR mute affects OBS.

![Gain at zero offset for the NOFEXtreme fork and Original Fader Sync. The fork reaches −∞ at the bottom of the fader.](volume-curve.svg)

The curve matches the measured GoXLR Full levels within 0.003 dB on firmware `1.5.1.901`.

## Requirements

- [OBS Studio](https://obsproject.com/) 30.0.0 or later on Windows or native Linux, x64. Linux also needs glibc 2.34 or later.
- [GoXLR Utility](https://github.com/GoXLR-on-Linux/goxlr-utility) 1.0 or later on the OBS computer. Enable its HTTP server and connect your GoXLR. The official GoXLR app is incompatible with this plugin.

## Installation

Close OBS Studio and download the installer or ZIP for your setup. [Releases](https://github.com/NOFEXtreme/obs-goxlr-fader-sync-plugin/releases)

You can update the original GoXLR Fader Sync 1.2.0 through 1.4.0 and keep your filters and settings. For a ZIP update, replace the files in the layout for your OBS version. If you switch layouts, remove the old Fader Sync module and its license after extracting the new copy. You can also remove the original plugin’s `UtilityClient.pdb` and its empty `data` folder if present.

### Windows

The Windows installer is unsigned, so Microsoft Defender SmartScreen may display a warning. Verify your download using `SHA256SUMS.txt` before proceeding.

**Standard** uses the shared Windows plugin directory, including for Steam. **Portable** keeps the plugin inside that OBS folder. OBS 33 introduced a new layout for both.

If you use `FaderSyncPlugin-win-x64-installer.exe`, check the OBS folder and select **Portable** for a portable OBS copy, including one you start with `--portable`. Run the uninstaller in the plugin’s installation folder to remove an EXE installation.

<details>
<summary>Install from a Windows ZIP</summary>

| OBS installation | Extract |
| --- | --- |
| OBS 33 or later, Standard or Steam | `FaderSyncPlugin-win-x64.zip` into `%ProgramData%\obs-studio\plugins` |
| OBS 33 or later, Portable | `FaderSyncPlugin-win-x64.zip` into the portable OBS folder’s `plugins` directory |
| OBS 30–32, Standard or Steam | `FaderSyncPlugin-win-x64-obs32.zip` into `%ProgramData%\obs-studio\plugins` |
| OBS 30–32, Portable | `FaderSyncPlugin-win-x64-portable.zip` into the portable OBS folder |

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
- **Volume Offset (dB)** changes the level by up to ±60 dB.
- With **Sync OBS mute button**, GoXLR controls the OBS mute button. With **Manual OBS mute button**, GoXLR mutes by setting volume to zero and leaves the OBS mute button under your control.
- **Verbose Logging** records volume and mute changes in the OBS log.

Muting to **All**, **Stream Mix** or **Stream Mix 1** silences the entire OBS source. The same applies to **Stream Mixes 1 + 2** or **Stream Mix + VOD**. Muting only **Stream Mix 2** or **VOD** leaves the source active. The names and options in GoXLR Utility depend on your device, firmware, and driver.

Choose an audio source whose volume is not already controlled by the same GoXLR fader.

### Voice Chat on GoXLR Full

On GoXLR Full firmware `1.5.1.901`, we measured that Voice Chat boosts quiet sounds and reduces louder ones in both WASAPI Shared and Exclusive modes.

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
