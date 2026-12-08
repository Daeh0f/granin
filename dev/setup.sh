#!/usr/bin/env bash
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/env.sh"

if [[ $(uname -m) != x86_64 ]]; then
    printf 'This environment uses Linux x86_64 toolchain archives.\n' >&2
    exit 1
fi
if [[ ! -x "$JAVA_HOME/bin/java" ]]; then
    printf 'Install openjdk-%s-jdk-headless in the Distrobox first.\n' "$JAVA_VERSION" >&2
    exit 1
fi

exec 9>"$HOME/.granin-setup.lock"
if ! flock -n 9; then
    printf 'Granin setup is already running.\n' >&2
    exit 1
fi

if [[ ! -e "$HOME/.granin-setup-started" ]]; then
    require_disk_space 18
    touch "$HOME/.granin-setup-started"
fi
require_disk_space 5

stage=$(mktemp -d "$TMPDIR/granin-setup.XXXXXXXX")
emulator_dir="$ANDROID_HOME/emulator"
emulator_backup="$stage/emulator-before-setup"
cleanup() {
    if [[ -d "$emulator_backup" && ! -e "$emulator_dir" ]]; then
        if ! mv -T -- "$emulator_backup" "$emulator_dir"; then
            printf 'Previous emulator package kept at %s.\n' "$emulator_backup" >&2
            return 1
        fi
    fi
    rm -rf -- "$stage"
}
trap cleanup EXIT

if [[ ! -x "$GRANIN_FLUTTER_HOME/bin/flutter" ]]; then
    require_disk_space 9
    printf 'Installing Flutter %s\n' "$FLUTTER_VERSION"
    flutter_url="https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz"
    mkfifo "$stage/flutter-archive"
    sha256sum < "$stage/flutter-archive" > "$stage/flutter.sha256" &
    checksum_pid=$!
    curl --fail --location --silent --show-error "$flutter_url" |
        tee "$stage/flutter-archive" | tar -xJ --ignore-zeros -C "$stage"
    wait "$checksum_pid"
    read -r flutter_checksum _ < "$stage/flutter.sha256"
    if [[ $flutter_checksum != "$FLUTTER_SHA256" ]]; then
        printf 'Flutter archive checksum mismatch.\n' >&2
        exit 1
    fi
    mv -T -- "$stage/flutter" "$GRANIN_FLUTTER_HOME"
fi

cli_dir="$ANDROID_HOME/cmdline-tools/$ANDROID_CLI_BUILD"
if [[ ! -x "$cli_dir/bin/sdkmanager" ]]; then
    printf 'Installing Android command-line tools %s\n' "$ANDROID_CLI_BUILD"
    curl --fail --location --silent --show-error --retry 3 \
        "https://dl.google.com/android/repository/commandlinetools-linux-${ANDROID_CLI_BUILD}_latest.zip" \
        -o "$stage/cmdline-tools.zip"
    printf '%s  %s\n' "$ANDROID_CLI_SHA256" "$stage/cmdline-tools.zip" | sha256sum -c
    unzip -q "$stage/cmdline-tools.zip" -d "$stage"
    rm -- "$stage/cmdline-tools.zip"
    mkdir -p "$ANDROID_HOME/cmdline-tools"
    mv -T -- "$stage/cmdline-tools" "$cli_dir"
fi
ln -sfnT -- "$ANDROID_CLI_BUILD" "$ANDROID_HOME/cmdline-tools/latest"

sdk() {
    sdkmanager --sdk_root="$ANDROID_HOME" --channel=0 "$@"
}

install_sdk_package() {
    local package=$1
    local folder=${package//;/\/}
    if [[ ! -f "$ANDROID_HOME/$folder/package.xml" ]]; then
        require_disk_space "$2"
        sdk --install "$package"
    fi
}

emulator_has_pinned_version() {
    [[ -x "$1/emulator" ]] &&
        grep -Fxq "Pkg.Revision=$ANDROID_EMULATOR_VERSION" "$1/source.properties" &&
        grep -Fxq "Pkg.BuildId=$ANDROID_EMULATOR_BUILD" "$1/source.properties"
}

install_emulator() {
    local archive="$stage/emulator.zip"
    local unpacked="$stage/emulator"
    local major minor micro
    if emulator_has_pinned_version "$emulator_dir"; then
        return
    fi
    require_disk_space 7
    printf 'Installing Android Emulator %s\n' "$ANDROID_EMULATOR_VERSION"
    curl --fail --location --silent --show-error --retry 3 \
        "https://dl.google.com/android/repository/emulator-linux_x64-${ANDROID_EMULATOR_BUILD}.zip" \
        -o "$archive"
    printf '%s  %s\n' "$ANDROID_EMULATOR_SHA256" "$archive" | sha256sum -c
    unzip -q "$archive" -d "$stage"
    rm -- "$archive"
    if ! emulator_has_pinned_version "$unpacked"; then
        printf 'The Android Emulator archive has unexpected package metadata.\n' >&2
        exit 1
    fi
    if [[ ! -f "$unpacked/package.xml" ]]; then
        # SDK Manager reads package.xml for a locally installed package.
        IFS=. read -r major minor micro <<< "$ANDROID_EMULATOR_VERSION"
        cat > "$unpacked/package.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<repo:repository xmlns:repo="http://schemas.android.com/repository/android/common/02"
    xmlns:generic="http://schemas.android.com/repository/android/generic/02"
    xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <localPackage path="emulator" obsolete="false">
    <type-details xsi:type="generic:genericDetailsType"/>
    <revision><major>$major</major><minor>$minor</minor><micro>$micro</micro></revision>
    <display-name>Android Emulator</display-name>
  </localPackage>
</repo:repository>
EOF
    fi
    if [[ -e "$emulator_dir" ]]; then
        mv -T -- "$emulator_dir" "$emulator_backup"
    fi
    mv -T -- "$unpacked" "$emulator_dir"
    rm -rf -- "$emulator_backup"
}

if [[ ! -f "$HOME/.granin-licenses-$ANDROID_CLI_BUILD" ]]; then
    # sdkmanager closes stdin after its last question. Only its exit code matters.
    if yes | sdk --licenses; then
        :
    else
        status=${PIPESTATUS[1]}
        if (( status != 0 )); then exit "$status"; fi
    fi
    touch "$HOME/.granin-licenses-$ANDROID_CLI_BUILD"
fi

install_sdk_package "platform-tools" 6
install_sdk_package "platforms;android-$ANDROID_API" 6
install_sdk_package "build-tools;$ANDROID_BUILD_TOOLS" 6
install_sdk_package "ndk;$ANDROID_NDK" 10
install_emulator
install_sdk_package "$ANDROID_SYSTEM_IMAGE" 9

avd_config="$ANDROID_AVD_HOME/$GRANIN_AVD.avd/config.ini"
if [[ ! -f "$avd_config" ]]; then
    avdmanager create avd --name "$GRANIN_AVD" --package "$ANDROID_SYSTEM_IMAGE" --device pixel_6 <<< 'no'
fi
if ! grep -Fxq 'disk.dataPartition.size=2G' "$avd_config"; then
    sed -i '/^disk\.dataPartition\.size[[:space:]]*=/d' "$avd_config"
    printf 'disk.dataPartition.size=2G\n' >> "$avd_config"
fi

flutter --disable-analytics
dart --disable-analytics
flutter config --android-sdk "$ANDROID_HOME" --jdk-dir "$JAVA_HOME" --no-enable-web --no-enable-linux-desktop
require_disk_space 7
flutter precache --android
require_disk_space 5
printf 'Android toolchain and AVD %s are ready.\n' "$GRANIN_AVD"
