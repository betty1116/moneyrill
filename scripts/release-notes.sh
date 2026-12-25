#!/bin/bash
# The text of a GitHub release: how to get that version, then its section of CHANGELOG.md (release.yml runs this).
#   ./scripts/release-notes.sh 0.1.0
#   ./scripts/release-notes.sh --changes 0.1.0   only the section, for the update window of the Mac app
set -euo pipefail
cd "$(dirname "$0")/.."
only=0
if [ "${1:-}" = "--changes" ]; then only=1; shift; fi
version="${1:?Usage: release-notes.sh [--changes] VERSION}"
blob="https://github.com/betty1116/moneyrill/blob/v$version"
# Links in the changelog are relative to the repository; on a release page they need the whole address.
changes="$(awk -v v="## [$version]" 'index($0, "## [") == 1 { on = index($0, v) == 1; next } on' CHANGELOG.md | sed "s#](docs/#]($blob/docs/#g")"
[ -n "${changes//[[:space:]]/}" ] || { echo "CHANGELOG.md has no section for $version" >&2; exit 1; }
if [ "$only" = 1 ]; then printf '%s\n' "$changes"; exit 0; fi
cat <<EOF
**Mac** (Apple silicon, macOS 26 or later): download \`Moneyrill-$version.dmg\` below and drag Moneyrill to Applications. It is not notarized by Apple yet, so macOS blocks the first start: open System Settings → Privacy & Security, choose **Open Anyway**. macOS may ask again about the Keychain after an update.

**Docker** (amd64, arm64): \`ghcr.io/betty1116/moneyrill:$version\` ([how to run it]($blob/docs/running/docker.md#run-the-published-image)).

**iPhone:** build it with Xcode ([how]($blob/src/app/iOS/README.md)).
$changes

SHA-256 of the download:

EOF
