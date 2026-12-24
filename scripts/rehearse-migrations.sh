#!/bin/sh
# Dress rehearsal for a release: take a FRESH backup of production, run the candidate image's migrations on the copy in
# it, and verify nothing was lost or changed. The live production database is only read. Also is the pre-deploy backup.
#
#   ./scripts/rehearse-migrations.sh [IMAGE]     default: the image deployed to staging
set -eu
cd "$(dirname "$0")/.."
PATH="$HOME/.orbstack/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
image="${1:-$(cat .releases/staging-image)}"
[ -f .releases/production-image ] || { echo 'No production release yet; nothing to rehearse.'; exit 0; }
. ./scripts/instance.sh
[ "$(image_label "$image" org.moneyrill.storage)" = sqlite ] ||
  { echo "$image is from before SQLite and cannot be rehearsed: deploy to staging again." >&2; exit 1; }

echo "1/3 Fresh encrypted backup of production"
made="$(./scripts/backup.sh production)"
printf '%s\n' "$made" | head -1
newest="$(ls -1t backups/encrypted/production-*.db.enc | head -1)"

echo "2/3 Running $image migrations on the copy (production itself is untouched)"
# The image runs the check itself (src/server/internal/rehearsal); its migrations are built in.
result="$(on_backup "$image" secrets/backup.key production rehearsal-check < "$newest" | grep '"result"' | tail -1)" || true

echo "3/3 Result: $result"
case "$result" in
  *'"result":"PASS"'*) echo "Rehearsal passed. The copy is gone." ;;
  *) echo "Rehearsal FAILED. Do not promote this image." >&2; exit 1 ;;
esac
