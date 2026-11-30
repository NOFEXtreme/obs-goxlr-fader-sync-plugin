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

is_plugin_binary() {
    [[ -f $1 && ! -L $1 ]] && grep -aqF -- 'GoXlrChannelSyncFilter' "$1"
}

is_plugin_license() {
    [[ -f $1 && ! -L $1 ]] || return 1
    LC_ALL=C grep -aEqx -- $'(\xef\xbb\xbf)?Plugin source and build scripts: https://github\\.com/NOFEXtreme/obs-goxlr-fader-sync-plugin(/tree/[0-9A-Fa-f]{40})?\r?' "$1" ||
        [[ $(sed 's/\r$//' -- "$1" | sha256sum) == 'ffc781b4574754c31213a8530527fa4cf16cc134fc2264066def59f90b57baa0  -' ]]
}

remove_legacy_files() {
    local directory=$1 retired=$2
    local binary="$directory/bin/64bit/FaderSyncPlugin.so"
    local symbols="$directory/bin/64bit/UtilityClient.pdb"
    if [[ -L $directory || -L $directory/bin || -L $directory/bin/64bit ]]; then return; fi

    if [[ -f $symbols && ! -L $symbols ]] &&
        [[ $(sha256sum < "$symbols") == '9e654e1a3c5d5f6b5ff2d2dd72e86ee9a8d70bfa671e9e9cbf9c8fced6a4966b  -' ]]; then
        rm -- "$symbols"
    fi
    if (( obs_major >= 33 )); then
        if is_plugin_binary "$binary"; then
            rm -- "$binary"
        fi
        if [[ $retired == yes && ! -e $binary && ! -L $binary ]] && is_plugin_license "$directory/LICENSE"; then
            rm -- "$directory/LICENSE"
        fi
        rmdir -- "$directory/bin/64bit" "$directory/bin" 2>/dev/null || true
    fi
    rmdir -- "$directory/data" 2>/dev/null || true
}

if [[ $# -eq 1 ]]; then
    if pgrep -x obs >/dev/null; then
        echo "Close OBS Studio before installing the plugin." >&2
        exit 1
    fi
    obs_version=$(obs --version) || { echo "Install native OBS Studio 30 or later before using --install." >&2; exit 1; }
    if [[ ! $obs_version =~ ^OBS\ Studio\ -\ ([1-9][0-9]*)\. ]] || (( BASH_REMATCH[1] < 30 )); then
        echo "GoXLR Fader Sync needs OBS Studio 30 or later. Found: $obs_version" >&2
        exit 1
    fi
    obs_major=${BASH_REMATCH[1]}
    legacy="${XDG_CONFIG_HOME:-$HOME/.config}/obs-studio/plugins/FaderSyncPlugin"
    modern="${XDG_DATA_HOME:-$HOME/.local/share}/obs-studio/plugins/FaderSyncPlugin"
    target_dir=$legacy
    layout=FaderSyncPlugin-linux-x64-obs32
    module="$target_dir/bin/64bit/FaderSyncPlugin.so"
    if (( obs_major >= 33 )); then
        target_dir=$modern
        layout=FaderSyncPlugin-linux-x64
        module="$target_dir/FaderSyncPlugin.so"
    fi
    if [[ -L $target_dir || ( -e $target_dir && ! -d $target_dir ) ]]; then
        echo "Expected a plugin directory at $target_dir." >&2
        exit 1
    fi
    if [[ -e $module || -L $module ]] && ! is_plugin_binary "$module"; then
        echo "The file at $module does not belong to GoXLR Fader Sync." >&2
        exit 1
    fi
    license="$target_dir/LICENSE"
    if [[ -e $license || -L $license ]] && ! is_plugin_license "$license"; then
        echo "The file at $license does not belong to GoXLR Fader Sync." >&2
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
        remove_legacy_files "$stage/new" no
    fi
    cp -a --remove-destination -- "$package/$layout/FaderSyncPlugin/." "$stage/new/"
    if [[ -d $target_dir ]]; then
        mv -T -- "$target_dir" "$stage/previous"
    fi
    mv -T -- "$stage/new" "$target_dir"

    # Install the preferred copy before removing files from the legacy layout.
    if (( obs_major >= 33 )) && [[ -d $legacy && ! -L $legacy && ! $legacy -ef $modern ]]; then
        remove_legacy_files "$legacy" yes
        rmdir -- "$legacy" 2>/dev/null || true
    fi
    echo "Plugin installed in $target_dir"
fi
