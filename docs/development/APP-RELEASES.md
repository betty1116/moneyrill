# Building and releasing the Mac and iPhone apps

`.github/workflows/apps.yml` builds both on GitHub's Mac runners. A version of everything, the Docker
image and the signed, notarized Mac DMG, is a tag `v*` (`release.yml`).

| When                                                                   | What you get                                                                                                             |
| ---------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| A push to any branch, or a pull request from a fork, that touches them | Both apps tested, and `Moneyrill-mac-unsigned` (a DMG) under the run's Artifacts for 14 days                             |
| A tag `v0.1.0`                                                         | The Docker image, **public at once**, and a **draft** release with the changelog, the signed Mac DMG and the update feed |
| A tag `app-v0.2.0`                                                     | The same as a push, then a **draft** release with `Moneyrill.ipa` for the App Store                                      |

Nothing is published or sent to the App Store by itself.

## Releasing a version

1. Give the version its section in `CHANGELOG.md` (`## [0.1.0] - date`; `./scripts/release-notes.sh 0.1.0` shows the release's text)
   and set `MARKETING_VERSION` in both `project.yml` files. Run `./scripts/verify.sh --full`, and merge.
2. On `main`: `git tag v0.1.0 && git push origin v0.1.0`. The Mac app is built first; if that fails nothing is published.
   The run waits for your approval twice: before it signs the Mac app (`apple`) and before it signs the update (`sparkle`).
   If signing or Apple's notarization fails, nothing is published.
3. On the Releases page open the draft, try the DMG, then publish it, as the latest release. From that moment installed apps find it.

## Updates

The Mac app of a release looks for a newer one with Sparkle: once a day, and with Check for Updates. It reads
`releases/latest/download/appcast.xml`, which GitHub answers from the latest published release. `scripts/appcast.mjs` writes
that file in the `feed` job of `release.yml`: version, address, changes and the DMG's signature. The app installs only what is
signed with the key whose public half is in it (`SPARKLE_PUBLIC_KEY` in `release.yml`). So:

- **Every release marked latest needs its `appcast.xml`.** Without it no app finds an update until the next one.
- **A bad release:** delete it or make it a draft again, and no more apps get it. An installed app never goes back to an older
  version: publish a fixed one with a higher number.
- 0.1.0 has no updater: from there, the next version is installed by hand.
- Before a release that changes the updater: `src/app/scripts/test-update.sh`.

The private key, once:

1. On the Mac where you made it (Sparkle's `generate_keys`, which keeps it in the login Keychain), write it to a file:
   `generate_keys -x sparkle.key`. Never put that file in this repository.
2. GitHub → Settings → Environments → New environment, `sparkle`. Under "Deployment branches and tags" allow only tags `v*`,
   and add yourself as a required reviewer. Add the secret `SPARKLE_PRIVATE_KEY` with the text of the file.
3. Keep a copy in a password manager, then delete the file. Lost, installed apps can never be updated again except by hand;
   whoever has it can sign an update they accept.

## Releasing the iPhone app

Needs [signing](#setting-up-signing-once).

```sh
git tag app-v0.2.0 && git push origin app-v0.2.0
```

Approve the run, open the draft "iPhone 0.2.0", download `Moneyrill.ipa` and drop it into Apple's
[Transporter](https://apps.apple.com/app/transporter/id1450874784). It appears in App Store Connect after a few minutes,
for TestFlight or to submit for review. Then delete the draft; do not publish it.

The tag sets the version. The build number is the UTC date and time, so App Store Connect always sees a newer one. To
build again under the same tag, delete its draft and re-run the workflow. The app's privacy manifest
(`src/app/iOS/App/PrivacyInfo.xcprivacy`) must name every API Apple wants a reason for, or Apple refuses the build.

The Mac DMG of a branch (the run's Artifacts) is unsigned: macOS blocks it on the first start, so allow it in System
Settings → Privacy & Security → Open Anyway. A build signed another way asks again for its Keychain items.

## Setting up signing (once)

Signing needs an Apple Developer Program membership and seven secrets. Put them in a GitHub **environment** named `apple`
(Settings → Environments), not in the repository's own secrets, and limit it under "Deployment branches and tags" to tags
matching `v*` (the Mac app) and `app-v*` (the iPhone app). Adding yourself as a required reviewer makes every signed build wait for your approval. Pull requests
from forks never get the secrets.

| Secret                      | Where it comes from                                                                                                |
| --------------------------- | ------------------------------------------------------------------------------------------------------------------ |
| `APPLE_TEAM_ID`             | developer.apple.com → Membership details                                                                           |
| `IOS_BUNDLE_ID`             | The app's bundle id in App Store Connect (`APP_BUNDLE_ID` in `src/app/iOS/Local.xcconfig`)                         |
| `ASC_KEY_ID`                | App Store Connect → Users and Access → Integrations → App Store Connect API → Team Keys: a key with the Admin role |
| `ASC_ISSUER_ID`             | The same page, above the list of keys                                                                              |
| `ASC_KEY`                   | The text of that key's `.p8` file (it can be downloaded only once)                                                 |
| `DEVELOPER_ID_P12`          | The Mac certificate, see below                                                                                     |
| `DEVELOPER_ID_P12_PASSWORD` | The password you gave that file                                                                                    |

The Admin role is what lets the key sign with Apple's own distribution certificate, so the iPhone app needs no
certificate file. The Mac app does: Apple does not offer that for Developer ID with a key.

1. Xcode → Settings → Accounts → your team → Manage Certificates → + → **Developer ID Application**.
2. Keychain Access → My Certificates → right-click that certificate → Export, as a `.p12` with a password.
3. `base64 -i DeveloperID.p12 | pbcopy`, and paste it as `DEVELOPER_ID_P12`.

Keep the `.p12` and `.p8` somewhere safe, such as a password manager, and never in this repository. A signed app names its
developer: anyone who downloads the Mac app can read the name on the certificate.

## On your own Mac

`src/app/scripts/release-mac.sh` and `src/app/scripts/release-ios.sh` are what the workflow runs. The comments at the top of each say
what they need. `src/app/scripts/release-ios.sh --upload` sends the build straight to App Store Connect, without Transporter.
