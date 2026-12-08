#!/usr/bin/env bash
set -euo pipefail

if (( $# != 0 )); then
    printf 'Usage: dev/granin signing-init\n' >&2
    exit 2
fi

source "$(dirname -- "${BASH_SOURCE[0]}")/env.sh"

signing_parent="$DISTROBOX_HOST_HOME/.local/share"
signing_dir="$signing_parent/granin-signing"
if [[ -e $signing_dir || -L $signing_dir ]]; then
    printf 'Signing directory already exists: %s\n' "$signing_dir" >&2
    printf 'Restore both original files from backup if the release signing files are missing.\n' >&2
    exit 1
fi

umask 077
mkdir -p -- "$signing_parent"
signing_stage=$(mktemp -d "$signing_parent/.granin-signing.XXXXXXXX")
trap 'rm -rf -- "$signing_stage"' EXIT

signing_password=$(openssl rand -hex 32)
printf '%s\n' "$signing_password" > "$signing_stage/release-password"
GRANIN_KEY_PASSWORD="$signing_password" keytool -genkeypair -noprompt \
    -storetype PKCS12 -keystore "$signing_stage/release.p12" -storepass:env GRANIN_KEY_PASSWORD \
    -alias granin-release -keyalg RSA -keysize 3072 -validity 36500 -dname 'CN=Granin Android Release'
unset signing_password
chmod 600 "$signing_stage/release.p12" "$signing_stage/release-password"

mv -nT -- "$signing_stage" "$signing_dir"
if [[ -e $signing_stage ]]; then
    printf 'Signing directory was created by another process: %s\n' "$signing_dir" >&2
    exit 1
fi
printf 'Release signing files created in %s\n' "$signing_dir"
