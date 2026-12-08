#!/usr/bin/env bash
# Source in guest scripts, or run with the guest command as arguments.

GRANIN_DEV_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$GRANIN_DEV_DIR/versions.env"

if [[ ${CONTAINER_ID:-} != granin-dev || -z ${DISTROBOX_HOST_HOME:-} || $HOME == "$DISTROBOX_HOST_HOME" ]]; then
    printf 'Run this command inside the granin-dev Distrobox with a custom home.\n' >&2
    exit 1
fi

export ANDROID_HOME="$HOME/android-sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export ANDROID_USER_HOME="$HOME/.android"
export ANDROID_EMULATOR_HOME="$ANDROID_USER_HOME"
export ANDROID_AVD_HOME="$ANDROID_USER_HOME/avd"
unset ADB_SERVER_SOCKET ANDROID_ADB_SERVER_ADDRESS
export ANDROID_ADB_SERVER_PORT=5038
export JAVA_HOME="/usr/lib/jvm/java-${JAVA_VERSION}-openjdk-amd64"
export GRADLE_USER_HOME="$HOME/.gradle"
export PUB_CACHE="$HOME/.pub-cache"
export TMPDIR="$HOME/tmp"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state"
export FLUTTER_SUPPRESS_ANALYTICS=true
export DASH__SUPPRESS_ANALYTICS=true
export JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS:+$JAVA_TOOL_OPTIONS }-Djava.io.tmpdir=\"$TMPDIR\""

GRANIN_FLUTTER_HOME="$HOME/flutter-$FLUTTER_VERSION"
export PATH="$GRANIN_FLUTTER_HOME/bin:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$JAVA_HOME/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

mkdir -p "$TMPDIR" "$ANDROID_USER_HOME" "$XDG_CONFIG_HOME"

require_disk_space() {
    local available
    available=$(df -PB1 "$HOME" | awk 'NR == 2 { print $4 }')
    if (( available < $1 * 1024 ** 3 )); then
        printf 'Need at least %s GiB free on the filesystem for %s.\n' "$1" "$HOME" >&2
        exit 1
    fi
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    exec "$@"
fi
