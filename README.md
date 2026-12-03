# GoXLR Fader Sync

Sync the volume and mute controls of an OBS audio source with a GoXLR Full or Mini. This fork of [GoXLR Fader Sync](https://github.com/parzival-space/obs-goxlr-fader-sync-plugin) uses a measured gain curve that goes down to silence.

[Downloads](https://github.com/NOFEXtreme/obs-goxlr-fader-sync-plugin/releases) · [Installation](#installation) · [Usage](#usage)

![Gain at zero offset for the NOFEXtreme fork and Original Fader Sync. The fork reaches −∞ at the bottom of the fader.](volume-curve.svg)

The curve matches the measured GoXLR Full levels within 0.003 dB on firmware `1.5.1.901`.

## Requirements

- [OBS Studio](https://obsproject.com/) 30.0.0 or later on x64 Windows or native Linux. Linux also needs glibc 2.34 or later.
- [GoXLR Utility](https://github.com/GoXLR-on-Linux/goxlr-utility) 1.0 or later on the computer running OBS, with the HTTP server enabled. The official GoXLR app is incompatible with this plugin.

## Installation

Close OBS and download the installer or ZIP for your setup. Updating from the original GoXLR Fader Sync 1.2.0–1.4.0 keeps your filters and settings.

To update a ZIP installation, extract the new ZIP over the existing files. If you switch layouts, remove any leftover plugin files from the old layout. To uninstall, remove the files you extracted.

### Windows

Run `FaderSyncPlugin-win-x64-installer.exe` and select your OBS folder. Choose **Standard** for a regular or Steam installation and **Portable** for a portable copy, including OBS started with `--portable`. Run the uninstaller from the plugin's installation folder to remove it.

The Windows installer is unsigned, so Microsoft Defender SmartScreen may display a warning. Verify your download using `SHA256SUMS.txt` before proceeding.

<details>
<summary>Install from a Windows ZIP</summary>

| OBS installation | ZIP | Extract to |
| --- | --- | --- |
| OBS 33+, Standard or Steam | `FaderSyncPlugin-win-x64.zip` | `%ProgramData%\obs-studio\plugins` |
| OBS 33+, Portable | `FaderSyncPlugin-win-x64.zip` | `plugins` in your portable OBS folder |
| OBS 30–32, Standard or Steam | `FaderSyncPlugin-win-x64-obs32.zip` | `%ProgramData%\obs-studio\plugins` |
| OBS 30–32, Portable | `FaderSyncPlugin-win-x64-portable.zip` | Your portable OBS folder |

</details>

### Linux

| OBS version | ZIP | Extract to |
| --- | --- | --- |
| OBS 33+ | `FaderSyncPlugin-linux-x64.zip` | `$XDG_DATA_HOME/obs-studio/plugins` (usually `~/.local/share/obs-studio/plugins`) |
| OBS 30–32 | `FaderSyncPlugin-linux-x64-obs32.zip` | `$XDG_CONFIG_HOME/obs-studio/plugins` (usually `~/.config/obs-studio/plugins`) |

## Usage

1. Start GoXLR Utility and OBS Studio.
2. Open **Filters** for an audio source and add **Sync volume with GoXLR Channel**.
3. Select **Device** and **Channel**. Use one active sync filter per source.

On GoXLR Full, the OBS slider and GoXLR level control each other. On Mini, the GoXLR fader normally controls the OBS slider. **Submix** selects A or B when a channel has two levels, and **Volume Offset (dB)** adjusts how loud the source is in OBS. Changing a GoXLR level can affect other outputs and linked submixes. Use a source whose audio is not already adjusted by the same GoXLR fader.

OBS keeps its controls while Utility is offline. When Utility reconnects, active filters that were already synced restore their OBS levels to GoXLR. The Mini does this once without moving the physical slider, then follows GoXLR again. When a filter first starts, is re-enabled, or switches to another channel or mix, it uses the GoXLR level.

### Mute Behavior

- **Sync OBS mute button** shares mute between OBS and the assigned GoXLR fader on Full and Mini, including on reconnect. Choose Manual if you want to mute the OBS source independently.
- **Manual OBS mute button** keeps the OBS button under your control. GoXLR mutes the source by setting its OBS volume to zero.

Mute sync supports Mute to All, Mute to Stream Mix 1, and Mute to Stream Mixes 1 + 2.

On older drivers, Stream Mix 1 and 2 are called Stream Mix and VOD.

These mutes silence the whole OBS source. In Sync mode you can clear a long-press **Mute to All** from OBS.
On reconnect, Manual restores a previous full GoXLR mute. Sync restores a previous long-press mute if the OBS source stayed muted.

### Voice Chat on GoXLR Full

In tests on GoXLR Full firmware `1.5.1.901`, Voice Chat boosted quiet sounds and reduced louder ones in both WASAPI Shared and Exclusive modes.

## Development

<details>
<summary>Build from source</summary>

Use the [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) pinned in `global.json` and install the [Native AOT prerequisites](https://learn.microsoft.com/dotnet/core/deploying/native-aot/#prerequisites).

- **Windows.** Run `./scripts/build-windows.ps1` from PowerShell 7 with [Inno Setup 7](https://jrsoftware.org/isdl.php) installed. Add `-Install` to run the installer.
- **Linux.** Run `bash scripts/build-linux.sh`. Add `--install` to install for the native `obs` on your `PATH`.

In Rider, use **Build** or **Build & Install** for your platform. Release packages include the plugin license and dependency source links.

</details>

For troubleshooting, enable **Verbose Logging** in the filter. Report problems in the [issue tracker](https://github.com/NOFEXtreme/obs-goxlr-fader-sync-plugin/issues).

## Credits

Reworked and maintained by NOFEXtreme.

Based on [GoXLR Fader Sync](https://github.com/parzival-space/obs-goxlr-fader-sync-plugin) by [Malte Linke](https://github.com/parzival-space), a port of [GoXLR OBS Fader Sync](https://github.com/FrostyCoolSlug/goxlr-obs-fader-sync) by [Craig McLure](https://github.com/FrostyCoolSlug).

This plugin uses [NetObsBindings](https://github.com/kostya9/NetObsBindings) and is available under the [MIT License](LICENSE).
