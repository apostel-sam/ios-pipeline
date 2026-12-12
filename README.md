# ios-pipeline

One setup for every iOS app in `apostel-sam`: the Mac runner, the pull request
check and (next) the release path. An app's repository holds a few lines that
point here, so changing the setup is one edit in this repository.

## The runner

One self-hosted runner on the MacBook serves the whole organisation.

```bash
scripts/setup-runner.sh          # download, register, start at login
scripts/setup-runner.sh status
scripts/setup-runner.sh remove
```

It needs `gh` with the `admin:org` scope
(`gh auth refresh -h github.com -s admin:org`). The runner installs into
`~/actions-runner-apostel-sam` and carries the label `ios-pipeline`.

The runner is a personal Mac, so the organisation requires approval before any
workflow run from an outside contributor. Keep it that way.

## Pull request check

In the app's repository, `.github/workflows/ci.yml`:

```yaml
name: CI
on:
  pull_request:
  push:
    branches: [main]

concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

jobs:
  pr:
    uses: apostel-sam/ios-pipeline/.github/workflows/pr.yml@main
    with:
      project: MyApp.xcodeproj
      scheme: MyApp
      # working-directory: ios
      # xcodegen: true
```

Pin Xcode with a `.xcode-version` file (`27.2`) at the repository root or next
to the project. The check fails with the reason when this Mac has a different
version.

## TestFlight release

One workflow archives, signs, uploads, tags the commit `testflight/<build>`,
records the release in T-Minus and sets TestFlight's What to Test from the
pending notes. The header of
[`.github/workflows/testflight.yml`](.github/workflows/testflight.yml) has the
few lines an app's repository needs.

Signing happens on the Mac, so no repository holds signing secrets:

```bash
scripts/setup-signing.sh <key-id> <issuer-id>   # App Store Connect API key, Admin role
scripts/setup-signing.sh status
```

The key file stays in `~/.appstoreconnect/private_keys/`. Without this setup
the workflow signs with the Apple account signed in to Xcode.

Each app's repository has one secret, `TMINUS_KEY` (the project's full ingest
key from T-Minus), for the release notes. Set the app's workflow as the
project's release target in T-Minus and its Ship button starts a release.

An app on more than one platform lists the others in `also`; they ship with the
same version and build number, and nothing uploads until every one of them
archived:

```yaml
      also: |
        MyAppTV | generic/platform=tvOS
        MyAppMac | generic/platform=macOS
```

In a repository that holds more than the app, set `paths` (`paths: ios`), so a
change to the website alone doesn't ship a build.

Run the workflow with `dry-run` to archive unsigned without uploading.

Every release also makes sure the app has an internal TestFlight group that
gets all builds, with the team's account holder in it, so a new app's first
build reaches your phone without a visit to App Store Connect. The group is
called "Sam"; add `TESTFLIGHT_GROUP=` or `TESTFLIGHT_TESTERS=a@b.c,d@e.f` to
`~/.config/ios-pipeline/asc.env` to change the name or add team members.

## Not here yet

- Fallback to Xcode Cloud when the Mac is offline or fails the preflight
- New-app bootstrap (bundle id, app record)
- App Store release checklist
