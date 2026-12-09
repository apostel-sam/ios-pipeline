#!/bin/bash
# Tells the release workflow which App Store Connect API key on this Mac to
# sign and upload with, so no repository needs signing secrets.
#
#   scripts/setup-signing.sh <key-id> <issuer-id> [path/to/AuthKey.p8]
#   scripts/setup-signing.sh status
#   scripts/setup-signing.sh remove
#
# The key file stays where it is; by default that is
# ~/.appstoreconnect/private_keys/AuthKey_<key-id>.p8, where Xcode's own tools
# look too. Only its location and the two ids are written, to
# ~/.config/ios-pipeline/asc.env. The key needs the Admin role: automatic
# signing for the App Store uses cloud-managed certificates.
#
# Without this file the workflow signs with the Apple account signed in to
# Xcode on this Mac.
set -euo pipefail

CONF_DIR="$HOME/.config/ios-pipeline"
CONF="$CONF_DIR/asc.env"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

case "${1:-}" in
  status)
    if [ ! -f "$CONF" ]; then
      echo "not configured: releases sign with the Apple account signed in to Xcode"
      exit 0
    fi
    # shellcheck disable=SC1090
    . "$CONF"
    path="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8}"
    if [ -f "$path" ]; then echo "configured: key file present"; else echo "configured, but the key file is missing: $path"; fi
    exit 0
    ;;
  remove)
    rm -f "$CONF"
    echo "removed $CONF (the key file itself is untouched)"
    exit 0
    ;;
  ""|-h|--help)
    sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
esac

key_id="$1"
issuer_id="${2:-}"
[ -n "$issuer_id" ] || die "usage: setup-signing.sh <key-id> <issuer-id> [path/to/AuthKey.p8]"
path="${3:-$HOME/.appstoreconnect/private_keys/AuthKey_$key_id.p8}"
[ -f "$path" ] || die "no key file at $path"
grep -q "BEGIN PRIVATE KEY" "$path" || die "$path does not look like a .p8 key"

mkdir -p "$CONF_DIR"
umask 077
{
  printf 'ASC_KEY_ID=%q\n' "$key_id"
  printf 'ASC_ISSUER_ID=%q\n' "$issuer_id"
  printf 'ASC_KEY_PATH=%q\n' "$path"
} > "$CONF"
chmod 600 "$CONF" "$path"
echo "written $CONF"
