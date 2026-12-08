#!/usr/bin/env bash
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/env.sh"

serial="emulator-$GRANIN_EMULATOR_PORT"
smoke_id=dev.granin.envcheck

emulator_name() {
    timeout 5s adb -s "$serial" emu avd name 2>/dev/null | sed -n '1{s/\r$//;p;}'
}

run_emulator() {
    local flags=()
    if [[ ${1:-} == --headless ]]; then
        flags=(-no-window -no-audio)
        shift
    fi
    if (( $# != 0 )); then
        printf 'Usage: dev/granin emulator [--headless]\n' >&2
        exit 2
    fi
    if [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then
        printf 'The Distrobox needs read/write access to the host /dev/kvm device.\n' >&2
        exit 1
    fi
    adb start-server
    export QT_QPA_PLATFORM=xcb
    ulimit -c 0
    exec emulator -avd "$GRANIN_AVD" -port "$GRANIN_EMULATOR_PORT" -accel on \
        -gpu lavapipe -feature -Vulkan,-GLESDynamicVersion -no-snapshot -no-boot-anim -no-metrics \
        -crash-report-mode disabled "${flags[@]}"
}

install_smoke_apk() {
    local deadline=$((SECONDS + 180))
    local boot_completed=
    local name
    local result
    while (( SECONDS < deadline )); do
        name=$(emulator_name) || name=
        if [[ -n $name && $name != "$GRANIN_AVD" ]]; then
            printf 'Port %s is already used by AVD %s.\n' "$GRANIN_EMULATOR_PORT" "$name" >&2
            exit 1
        fi
        if [[ $name == "$GRANIN_AVD" ]]; then
            boot_completed=$(timeout 5s adb -s "$serial" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r') || boot_completed=
            if [[ $boot_completed == 1 ]]; then break; fi
        fi
        sleep 2
    done
    if [[ $boot_completed != 1 ]]; then
        printf 'AVD %s did not boot within 180 seconds. Start it with dev/granin emulator.\n' "$GRANIN_AVD" >&2
        exit 1
    fi
    adb -s "$serial" install -r "$1"
    result=$(adb -s "$serial" shell am start -W -n "$smoke_id/.MainActivity")
    printf '%s\n' "$result"
    if ! grep -q '^Status: ok' <<< "$result"; then
        printf 'Android did not report a successful activity launch.\n' >&2
        exit 1
    fi
    adb -s "$serial" shell pidof "$smoke_id"
}

smoke() {
    local project="$HOME/smoke/envcheck"
    local install=false
    local apk
    if [[ ${1:-} == --install ]]; then
        install=true
        shift
    fi
    if (( $# != 0 )); then
        printf 'Usage: dev/granin smoke [--install]\n' >&2
        exit 2
    fi

    exec 9>"$HOME/.granin-smoke.lock"
    if ! flock -n 9; then
        printf 'The Granin smoke check is already running.\n' >&2
        exit 1
    fi
    require_disk_space 5
    if [[ ! -f "$project/pubspec.yaml" ]]; then
        mkdir -p "$HOME/smoke"
        smoke_stage=$(mktemp -d "$HOME/smoke/.create.XXXXXXXX")
        trap 'rm -rf -- "$smoke_stage"' EXIT
        flutter create --platforms=android --org dev.granin --project-name envcheck --no-pub "$smoke_stage/envcheck"
        mv -T -- "$smoke_stage/envcheck" "$project"
        rmdir -- "$smoke_stage"
        trap - EXIT
    fi

    cd "$project"
    flutter pub get
    flutter test
    flutter build apk --debug --target-platform android-x64
    apk="$project/build/app/outputs/flutter-apk/app-debug.apk"
    printf 'Smoke APK: %s\n' "$apk"
    if [[ $install == true ]]; then
        install_smoke_apk "$apk"
    fi
}

command=$1
shift
case "$command" in
    emulator) run_emulator "$@" ;;
    emulator-stop)
        if [[ $(emulator_name) != "$GRANIN_AVD" ]]; then
            printf 'AVD %s is not running on port %s.\n' "$GRANIN_AVD" "$GRANIN_EMULATOR_PORT" >&2
            exit 1
        fi
        adb -s "$serial" emu kill
        ;;
    smoke) smoke "$@" ;;
esac
