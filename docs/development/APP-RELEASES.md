# Building and releasing the Mac and iPhone apps

`.github/workflows/apps.yml` builds both on GitHub's Mac runners. A version of everything, the Docker
image and a Mac DMG that is not notarized, is a tag `v*` (`release.yml`).

| When                                                                   | What you get                                                                                                   |
| ---------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------- |
| A push to any branch, or a pull request from a fork, that touches them | Both apps tested, and `Moneyrill-mac-unsigned` (a DMG) under the run's Artifacts for 14 days                   |
| A tag `v0.1.0`                                                         | The Docker image, **public at once**, and a **draft** release with the changelog and an unsigned Mac DMG       |
| A tag `app-v0.2.0`                                                     | The same, then two **draft** releases: the signed and notarized Mac DMG, and `Moneyrill.ipa` for the App Store |

Nothing is published or sent to the App Store by itself.

## Releasing a version

1. Give the version its section in `CHANGELOG.md` (`## [0.1.0] - date`; `./scripts/release-notes.sh 0.1.0` shows the release's text)
   and set `MARKETING_VERSION` in both `project.yml` files. Run `./scripts/verify.sh --full`, and merge.
2. On `main`: `git tag v0.1.0 && git push origin v0.1.0`. The Mac app is built first; if that fails nothing is published.
3. On the Releases page open the draft, try the DMG, then publish it.

## Releasing the signed apps

Needs [signing](#setting-up-signing-once).

```sh
git tag app-v0.2.0 && git push origin app-v0.2.0
```

1. **Mac:** on the repository's Releases page, open the draft "Moneyrill for Mac 0.2.0", try the DMG, then publish it.
2. **iPhone:** open the draft "iPhone 0.2.0", download `Moneyrill.ipa` and drop it into Apple's
   [Transporter](https://apps.apple.com/app/transporter/id1450874784). It appears in App Store Connect after a few minutes,
   for TestFlight or to submit for review. Then delete the draft; do not publish it.

The tag sets the version. The build number is the UTC date and time, so App Store Connect always sees a newer one. To
build again under the same tag, delete its drafts and re-run the workflow.

An unsigned DMG works, but macOS blocks it on the first start: allow it in System Settings → Privacy &
Security → Open Anyway. A build signed another way asks again for its Keychain items.

## Setting up signing (once)

Signing needs an Apple Developer Program membership and seven secrets. Put them in a GitHub **environment** named `apple`
(Settings → Environments), not in the repository's own secrets, and limit it under "Deployment branches and tags" to tags
matching `app-v*`. Adding yourself as a required reviewer makes every signed build wait for your approval. Pull requests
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
