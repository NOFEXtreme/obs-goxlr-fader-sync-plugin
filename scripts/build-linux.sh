#!/bin/bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
package="$root/FaderSyncPlugin/bin/Release/net10.0/linux-x64/package"
if [[ $# -gt 1 || ($# -eq 1 && $1 != --install) ]]; then
    echo "Usage: $0 [--install]" >&2
    exit 2
fi

export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
version=()
if [[ -n ${FADERSYNC_VERSION:-} ]]; then version=(-p:Version="$FADERSYNC_VERSION"); fi
dotnet publish "$root/FaderSyncPlugin/FaderSyncPlugin.csproj" -c Release -r linux-x64 --self-contained "${version[@]}"
test -s "$package/FaderSyncPlugin-linux-x64.zip"
test -s "$package/FaderSyncPlugin-linux-x64-obs32.zip"
echo "Package is in $package"

if [[ $# -eq 1 ]]; then
    if pgrep -x obs >/dev/null; then
        echo "Close OBS Studio before installing the plugin." >&2
        exit 1
    fi
    obs_version=$(obs --version) || { echo "Install native OBS Studio 32 or 33 before using --install." >&2; exit 1; }
    if [[ ! $obs_version =~ ^OBS\ Studio\ -\ (32|33)\. ]]; then
        echo "Expected OBS Studio 32 or 33, found: $obs_version" >&2
        exit 1
    fi
    legacy="${XDG_CONFIG_HOME:-$HOME/.config}/obs-studio/plugins/FaderSyncPlugin"
    modern="${XDG_DATA_HOME:-$HOME/.local/share}/obs-studio/plugins/FaderSyncPlugin"
    target_dir=$legacy
    layout=FaderSyncPlugin-linux-x64-obs32
    # OBS 33 prefers the modern copy. Update a legacy-only installation in place.
    if [[ ${BASH_REMATCH[1]} == 33 && ( -e "$modern/FaderSyncPlugin.so" || ! -e "$legacy/bin/64bit/FaderSyncPlugin.so" ) ]]; then
        target_dir=$modern
        layout=FaderSyncPlugin-linux-x64
    fi
    if [[ -L $target_dir || ( -e $target_dir && ! -d $target_dir ) ]]; then
        echo "Expected a plugin directory at $target_dir." >&2
        exit 1
    fi

    cleanup() {
        trap '' HUP INT TERM
        if [[ -d $stage/previous && -d $stage/new ]]; then
            if [[ -e $target_dir || -L $target_dir ]] || ! mv -T -- "$stage/previous" "$target_dir"; then
                echo "Could not restore the previous plugin directory. It is at $stage/previous." >&2
                return 1
            fi
        fi
        rm -rf -- "$stage"
    }

    install -d -- "${target_dir%/*}"
    stage=''
    trap '[[ -z $stage ]] || cleanup || exit 1' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    stage=$(mktemp -d "${target_dir%/*}/.fadersync-XXXXXX")
    mkdir -- "$stage/new"
    if [[ -d $target_dir ]]; then
        cp -a -- "$target_dir/." "$stage/new/"
    fi
    cp -a --remove-destination -- "$package/$layout/FaderSyncPlugin/." "$stage/new/"
    if [[ -d $target_dir ]]; then
        mv -T -- "$target_dir" "$stage/previous"
    fi
    mv -T -- "$stage/new" "$target_dir"
    echo "Plugin installed in $target_dir"
fi
