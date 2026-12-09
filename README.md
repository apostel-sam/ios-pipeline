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

## Not here yet

- Release to TestFlight through T Minus
- Fallback to Xcode Cloud when the Mac is offline or fails the preflight
- New-app bootstrap (bundle id, TestFlight group, tester)
- App Store release checklist
