# GoXLR Fader Sync

Match an OBS audio source’s volume and mute to a GoXLR fader. The NOFEXtreme fork continues Malte Linke’s [original Fader Sync](https://github.com/parzival-space/obs-goxlr-fader-sync-plugin) and supports GoXLR Full and Mini.

[Downloads](https://github.com/NOFEXtreme/obs-goxlr-fader-sync-plugin/releases) · [Installation](#installation) · [Usage](#usage)

## Features

- **Measured gain.** OBS follows the GoXLR volume curve, including silence at the bottom of the fader.
- **Flexible sync.** Choose a channel, Submix A or B, a volume offset, and how GoXLR mute affects OBS.
- **Automatic reconnection.** When Utility goes offline, OBS holds the current volume and mute. Sync resumes when Utility returns.

![Gain at zero offset for the NOFEXtreme fork and Original Fader Sync. The fork reaches −∞ at the bottom of the fader.](volume-curve.svg)

The gain model was within 0.003 dB of the measured GoXLR Full sweeps on firmware `1.5.1.901`.

## Requirements

- [OBS Studio](https://obsproject.com/) 32 or 33 on Windows or native Linux x64. Linux requires glibc 2.34 or newer.
- [GoXLR Utility](https://github.com/GoXLR-on-Linux/goxlr-utility) 1.0 or newer on the OBS computer, with its HTTP server enabled and a GoXLR connected.

## Installation

Close OBS Studio. Download the installer or ZIP for your setup from [Releases](https://github.com/NOFEXtreme/obs-goxlr-fader-sync-plugin/releases). Use `SHA256SUMS.txt` to check your download.

### Windows

The Windows installer is unsigned, so Microsoft Defender SmartScreen may display a warning. Verify your download using `SHA256SUMS.txt` before proceeding.

Run `FaderSyncPlugin-win-x64-installer.exe`, check the OBS folder and choose **Standard** or **Portable**. Choose **Portable** if you launch OBS with `--portable` and the folder has no portable marker.

Existing filters keep their settings. On upgrade, Setup saves recognized previous files and `Restore.txt` in `FaderSyncPlugin-backups`. To uninstall a Setup installation, use **Installed apps** in Windows.

<details>
<summary>Install from a Windows ZIP</summary>

| OBS installation | Extract |
| --- | --- |
| OBS 33 Standard or Steam | `FaderSyncPlugin-win-x64.zip` into `%ProgramData%\obs-studio\plugins` |
| OBS 32 Standard or Steam | `FaderSyncPlugin-win-x64-obs32.zip` into `%ProgramData%\obs-studio\plugins` |
| OBS 32 Portable | `FaderSyncPlugin-win-x64-portable.zip` into the Portable OBS folder |

Use Setup for OBS 33 Portable. For a manual update, remove the previous plugin files if they are in a different location. Keep one copy per OBS instance.

</details>

### Linux

| OBS version | Extract |
| --- | --- |
| OBS 33 | `FaderSyncPlugin-linux-x64.zip` into `$XDG_DATA_HOME/obs-studio/plugins` |
| OBS 32 | `FaderSyncPlugin-linux-x64-obs32.zip` into `$XDG_CONFIG_HOME/obs-studio/plugins` |

`XDG_DATA_HOME` defaults to `~/.local/share` and `XDG_CONFIG_HOME` to `~/.config`.

OBS 33 prefers the copy under `XDG_DATA_HOME`. If you only have the legacy copy under `XDG_CONFIG_HOME`, update it with the OBS 32 ZIP. When switching to the modern layout, remove the legacy `bin/64bit/FaderSyncPlugin.so` and `LICENSE` from the Fader Sync plugin folder. Update copies installed through a system package or custom plugin path through the same route.

To uninstall a ZIP installation, remove its plugin files from the folder where you extracted it.

## Usage

1. Start GoXLR Utility and OBS Studio.
2. Open **Filters** for an audio source and add **Sync volume with GoXLR Channel**.
3. Select **Device** and **Channel**. Use one active sync filter per source.

- **Submix** chooses A or B. Shared outputs and channels with Submix off use their common level.
- **Volume Offset (dB)** adjusts gain by up to ±60 dB and preserves silence.
- **Mute Behavior** offers **Sync OBS mute button** and **Manual OBS mute button**. In manual mode, GoXLR mutes through volume and the OBS button remains available for manual and Stream Deck control.
- **Verbose Logging** records volume and mute changes in the OBS log.

GoXLR mute to **All**, **Stream Mix**, or **Stream Mix + VOD** silences the source. VOD-only mute leaves it active. Capture audio before GoXLR fader attenuation to apply the gain once. The measured Chat capture path also has its own dynamics.

## Development

<details>
<summary>Build from source</summary>

Use the [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) pinned in `global.json` and its [Native AOT prerequisites](https://learn.microsoft.com/dotnet/core/deploying/native-aot/#prerequisites).

- **Windows.** Run `./scripts/build-windows.ps1` with PowerShell 7 and [Inno Setup 7](https://jrsoftware.org/isdl.php). Pass `-Install` to install the build.
- **Linux.** Run `bash scripts/build-linux.sh`. Pass `--install` to install for the native `obs` on your `PATH`. OBS 33 builds update a legacy-only installation in place.

In Rider, use **Build** or **Build & Install** for your platform. Release archives include the plugin’s license and dependency source links.

</details>

Report issues in the [issue tracker](https://github.com/NOFEXtreme/obs-goxlr-fader-sync-plugin/issues).

## Credits

Maintained by NOFEXtreme. Malte Linke (Parzival) wrote the [original plugin](https://github.com/parzival-space/obs-goxlr-fader-sync-plugin) under the [MIT License](LICENSE), building on Craig McLure’s (FrostyCoolSlug) [GoXLR OBS Fader Sync](https://github.com/FrostyCoolSlug/goxlr-obs-fader-sync). This plugin uses [NetObsBindings](https://github.com/kostya9/NetObsBindings).
