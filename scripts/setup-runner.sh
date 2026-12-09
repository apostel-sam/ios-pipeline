#!/bin/bash
# Registers this Mac as the self-hosted GitHub Actions runner for the whole
# organisation, as a login service that starts with the user session.
# Safe to run again: each step is skipped when it is already done.
#
#   scripts/setup-runner.sh            install, register, start
#   scripts/setup-runner.sh status     show what GitHub and launchd think
#   scripts/setup-runner.sh remove     stop, unregister and delete the runner
#
# Needs `gh` logged in with the admin:org scope:
#   gh auth refresh -h github.com -s admin:org
set -euo pipefail

ORG="${ORG:-apostel-sam}"
NAME="${RUNNER_NAME:-$(scutil --get LocalHostName)}"
DIR="${RUNNER_DIR:-$HOME/actions-runner-$ORG}"
# Workflows ask for [self-hosted, macOS, ios-pipeline]; the first two labels
# are added by the runner itself.
LABELS="${RUNNER_LABELS:-ios-pipeline}"

say() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

command -v gh >/dev/null || die "gh is not installed"
gh api "orgs/$ORG/actions/runners" --jq .total_count >/dev/null 2>&1 \
  || die "gh cannot manage runners for $ORG. Run: gh auth refresh -h github.com -s admin:org"

github_status() {
  gh api "orgs/$ORG/actions/runners" \
    --jq ".runners[] | select(.name == \"$NAME\") | \"\(.name): \(.status), labels: \([.labels[].name] | join(\", \"))\""
}

case "${1:-install}" in
  status)
    github_status || true
    [ -x "$DIR/svc.sh" ] && (cd "$DIR" && ./svc.sh status) || echo "no runner installed in $DIR"
    exit 0
    ;;
  remove)
    [ -d "$DIR" ] || die "no runner in $DIR"
    cd "$DIR"
    ./svc.sh stop || true
    ./svc.sh uninstall || true
    token="$(gh api -X POST "orgs/$ORG/actions/runners/remove-token" --jq .token)"
    ./config.sh remove --token "$token"
    cd "$HOME" && rm -rf "$DIR"
    say "Runner removed"
    exit 0
    ;;
  install) ;;
  *) die "unknown command: $1" ;;
esac

arch="$(uname -m)"
case "$arch" in
  arm64) asset_arch=osx-arm64 ;;
  x86_64) asset_arch=osx-x64 ;;
  *) die "unsupported architecture: $arch" ;;
esac

if [ ! -x "$DIR/config.sh" ]; then
  say "Downloading the runner into $DIR"
  mkdir -p "$DIR"
  version="$(gh api repos/actions/runner/releases/latest --jq .tag_name)"
  version="${version#v}"
  tarball="$DIR/actions-runner.tar.gz"
  curl -fsSL -o "$tarball" \
    "https://github.com/actions/runner/releases/download/v$version/actions-runner-$asset_arch-$version.tar.gz"
  # The release notes carry the checksum of every asset.
  expected="$(gh api repos/actions/runner/releases/latest --jq .body \
    | sed -n "s/.*BEGIN SHA $asset_arch -->\([0-9a-f]\{64\}\)<.*/\1/p" | head -n1)"
  [ -n "$expected" ] || die "could not find the published checksum for $asset_arch $version"
  actual="$(shasum -a 256 "$tarball" | awk '{print $1}')"
  [ "$expected" = "$actual" ] || { rm -f "$tarball"; die "checksum mismatch for the runner download"; }
  tar xzf "$tarball" -C "$DIR"
  rm -f "$tarball"
fi

cd "$DIR"

if [ ! -f .runner ]; then
  say "Registering $NAME with $ORG"
  token="$(gh api -X POST "orgs/$ORG/actions/runners/registration-token" --jq .token)"
  ./config.sh --unattended --replace \
    --url "https://github.com/$ORG" \
    --token "$token" \
    --name "$NAME" \
    --labels "$LABELS" \
    --work _work
fi

if [ ! -f .service ]; then
  say "Installing the login service"
  ./svc.sh install
fi

# The runner's launch file asks for its own security session (SessionCreate).
# A job in such a session cannot use the signing keys in the login keychain:
# codesign fails with errSecInternalComponent. Run in the user's session.
plist="$(cat .service)"
if /usr/libexec/PlistBuddy -c 'Print :SessionCreate' "$plist" >/dev/null 2>&1; then
  say "Letting jobs use the login keychain"
  ./svc.sh stop >/dev/null 2>&1 || true
  /usr/libexec/PlistBuddy -c 'Delete :SessionCreate' "$plist"
fi
./svc.sh start >/dev/null 2>&1 || true

say "Waiting for GitHub to see the runner"
for _ in $(seq 1 20); do
  if github_status | grep -q ': online'; then
    github_status
    exit 0
  fi
  sleep 3
done
github_status || true
die "the runner did not come online; see $DIR/_diag"
