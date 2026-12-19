# Contributing to Soon

Soon welcomes focused bug fixes, meeting-service integrations, reliability improvements, translations, and documentation updates.

## GitHub Workflow

Use [GitHub issues](https://github.com/allison-fang/Soon/issues) for public bugs and feature requests. Keep pull requests small enough to review in one pass, and describe:

* What changed and why
* User-visible behavior changes
* Tests or validation commands you ran
* Any dependency, entitlement, signing, URL scheme, script, workflow, or base-localization changes

## Pull Requests

Soon is a fork, so `gh` targets `leits/MeetingBar` by default. Pass `--repo allison-fang/Soon` to every `gh` command.

Branch from `master` and merge with a merge commit. Give each pull request exactly one label, since release notes are built from them:

| Label | Use for | In release notes |
| --- | --- | --- |
| `enhancement` | A new or changed feature | Yes |
| `bug` | A fix | Yes |
| `internal` | Developer-only changes, such as SoonDev | No |
| `documentation` | README and docs only | No |
| `release` | Version bumps | No |

Update the label if later commits change the scope.

Never commit:

* `XCConfig/DevTeamOverride.xcconfig`, which holds the Google credentials
* `default.profraw`, `dist/` or other build output
* Stray files under `MeetingBar/`. Xcode bundles everything in that folder into the app, committed or not.

## Bug Reports

Good bug reports include:

* Soon version and macOS version
* Calendar provider: macOS Calendar or Google Calendar
* Meeting service when relevant: Zoom, Google Meet, Microsoft Teams, Webex, etc.
* Steps to reproduce
* Expected behavior and actual behavior
* Whether manual refresh, relaunch, or reconnect changes the result
* Sanitized event title, description, location, URL fields, screenshots, or logs when useful

## Building Locally

Soon is a macOS app built with Xcode, Swift 6, AppKit, SwiftUI, and Xcode-managed Swift Package dependencies.

For local signing, create `XCConfig/DevTeamOverride.xcconfig` with your Apple development team. This file is git-ignored, so you do not need to change the Xcode project:

```xcconfig
DEVELOPMENT_TEAM = <your development team id>
```

The same git-ignored override can also provide real `GOOGLE_CLIENT_NUMBER`, `GOOGLE_CLIENT_SECRET`, and `GOOGLE_AUTH_KEYCHAIN_NAME` values for local Google Calendar sign-in. Do not commit credentials. The checked-in `Project.xcconfig` values are placeholders for builds without configured Google OAuth.

Xcode loads `Project-Debug.xcconfig` / `Project-Release.xcconfig` as the project's Base Configuration. Before compiling the app, the `Validate xcconfig` build phase fails if any Google OAuth build setting is missing, empty, or unresolved. Placeholder values are permitted for CI/build verification, but cannot authorize Google Calendar.

Run `make test-config` to check the validator's success/failure cases.

Common validation commands:

```bash
make build            # Debug build
make test             # SwiftPM logic tests + Xcode app-hosted tests with coverage
make test-logic       # Hostless SwiftPM logic tests only
make lint             # SwiftLint
make validate-strings # Verify English localization keys used by .loco()
```

Unsigned local Debug builds may print entitlement or signing warnings because code signing is disabled. That warning is expected for local verification; signed Release builds still need a real signing check.

## Releasing

Releases are published from a Mac that has:

- a self-signed code-signing certificate named "Soon Code Signing" in the login keychain (Keychain Access > Certificate Assistant > Create a Certificate…, Identity Type: Self-Signed Root, Certificate Type: Code Signing). Every release must be signed with the same certificate, or installed copies ask for Calendar and Keychain access again after updating;
- real Google OAuth values in `XCConfig/DevTeamOverride.xcconfig`;
- `gh` signed in with permission to create releases.

Bump `MARKETING_VERSION` in a PR, merge it, then on an up-to-date `master` run:

```bash
Scripts/release.sh notes.md
```

It builds a universal Release app, signs it, zips it as `Soon.zip` and publishes a GitHub release tagged `v<version>` with `notes.md` as the release notes. `Scripts/install.sh` installs from the latest release.

## Architecture And Dependencies

Read [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) before changing app flow, calendar providers, meeting-link detection, notifications, status-bar rendering, settings, package dependencies, entitlements, or release-sensitive configuration.

Direct app dependencies are Xcode Swift Package references pinned by `MeetingBar.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`. `Package.swift` defines the hostless `MeetingBarLogic` package used for fast policy tests. Do not update only `Package.resolved`; change the Xcode package requirement intentionally and review the resolved diff.

Describe user-visible changes in the PR so they can go into [Soon's release notes](https://github.com/allison-fang/Soon/releases). Do not update an in-repository changelog for each contribution. Refer to [`docs/TESTING.md`](docs/TESTING.md) for choosing the appropriate test layer. For new source strings, update `MeetingBar/Resources /Localization /en.lproj/Localizable.strings`, add the key to every other language, and run `make validate-strings`. List machine-translated strings in the PR as unreviewed.

### Style values

There is no shared token file yet. Reuse these before adding a number to a view:

* `MenuStyleConstants` in `MeetingBar/UI/StatusBar/StatusBarItemController.swift`: menu bar font and icon sizes
* `MeetingBar/UI/StatusBar/TimelineLayout.swift`: timeline measurements
* `MeetingBar/UI/StatusBar/TimelinePalette.swift`: timeline colours and contrast

## License

By contributing, you agree that your contributions are licensed under the Apache License 2.0.
