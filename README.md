# GoXLR Fader Sync

Sync an OBS audio source with a GoXLR Full or Mini. This fork of [GoXLR Fader Sync](https://github.com/parzival-space/obs-goxlr-fader-sync-plugin) follows the measured gain curve all the way down to silence.

OBS keeps its current volume and mute state while GoXLR Utility is disconnected. Sync resumes automatically when it reconnects.

[Downloads](https://github.com/NOFEXtreme/obs-goxlr-fader-sync-plugin/releases) · [Installation](#installation) · [Usage](#usage)

![Gain at zero offset for the NOFEXtreme fork and Original Fader Sync. The fork reaches −∞ at the bottom of the fader.](volume-curve.svg)

The curve matches the measured GoXLR Full levels within 0.003 dB on firmware `1.5.1.901`.

## Requirements

- [OBS Studio](https://obsproject.com/) 30.0.0 or later on Windows or native Linux, x64. Linux also needs glibc 2.34 or later.
- [GoXLR Utility](https://github.com/GoXLR-on-Linux/goxlr-utility) 1.0 or later on the OBS computer, with its HTTP server enabled. The official GoXLR app is incompatible with this plugin.

## Installation

Close OBS Studio and download the installer or ZIP for your setup. Existing filters and settings are kept when updating from the original GoXLR Fader Sync 1.2.0 through 1.4.0.

For ZIP updates, use the layout for your OBS version. If you switch layouts, remove any leftover plugin files from the old layout. To uninstall a ZIP installation, remove its plugin files.

### Windows

The Windows installer is unsigned, so Microsoft Defender SmartScreen may display a warning. Verify your download using `SHA256SUMS.txt` before proceeding.

In `FaderSyncPlugin-win-x64-installer.exe`, select your OBS folder and installation type. Choose **Standard** for a regular or Steam installation and **Portable** for a portable copy, including OBS started with `--portable`. The uninstaller is in the plugin’s installation folder.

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

## Usage

1. Start GoXLR Utility and OBS Studio.
2. Open **Filters** for an audio source and add **Sync volume with GoXLR Channel**.
3. Select **Device** and **Channel**. Use one active sync filter per source.

On GoXLR Full, volume changes work both ways. Moving the OBS slider changes the level in GoXLR Utility and can affect other outputs that use that level or a linked submix. On GoXLR Mini, the GoXLR fader controls the OBS volume.

- **Submix** chooses A or B when the channel has separate levels.
- **Volume Offset (dB)** changes the level by up to ±60 dB.
- **Sync OBS mute button** shares mute between OBS and the assigned GoXLR fader on Full and Mini. **Manual OBS mute button** sets volume to zero on GoXLR mute and leaves the OBS button under your control.
- **Verbose Logging** records volume and mute changes in the OBS log.

Mute sync applies to **All**, **Stream Mix**, **Stream Mix 1**, and both mixes (**Stream Mixes 1 + 2** or **Stream Mix + VOD**). It silences the entire OBS source. Other output mutes stay independent. You can also clear a long-press **Mute to All** from OBS in Sync mode.

Choose an audio source whose volume is not already controlled by the same GoXLR fader.

### Voice Chat on GoXLR Full

In tests on GoXLR Full firmware `1.5.1.901`, Voice Chat boosted quiet sounds and reduced louder ones in both WASAPI Shared and Exclusive modes.

## Development

<details>
<summary>Build from source</summary>

Use the [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) pinned in `global.json` and its [Native AOT prerequisites](https://learn.microsoft.com/dotnet/core/deploying/native-aot/#prerequisites).

- **Windows.** Run `./scripts/build-windows.ps1` with PowerShell 7 and [Inno Setup 7](https://jrsoftware.org/isdl.php). Pass `-Install` to install the build.
- **Linux.** Run `bash scripts/build-linux.sh`. Pass `--install` to install for the native `obs` on your `PATH`.

In Rider, use **Build** or **Build & Install** for your platform. Release archives include the plugin’s license and dependency source links.

</details>

Report issues in the [issue tracker](https://github.com/NOFEXtreme/obs-goxlr-fader-sync-plugin/issues).

## Credits

Substantially reworked and maintained by NOFEXtreme.

Based on [GoXLR Fader Sync](https://github.com/parzival-space/obs-goxlr-fader-sync-plugin) by [Malte Linke](https://github.com/parzival-space), a port of the original [GoXLR OBS Fader Sync](https://github.com/FrostyCoolSlug/goxlr-obs-fader-sync) by [Craig McLure](https://github.com/FrostyCoolSlug).

This plugin uses [NetObsBindings](https://github.com/kostya9/NetObsBindings) and is available under the [MIT License](LICENSE).
