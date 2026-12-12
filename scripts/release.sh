#!/usr/bin/env bash
# Builds, signs, notarizes and staples dist/VibeClean.dmg, ready to attach to a GitHub release. The release-vibe-clean
# skill (skills/release-vibe-clean) runs this as one step of a whole release.
#
# Usage: APP_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_KEYCHAIN_PROFILE=<profile> scripts/release.sh
# (or the other notary credentials scripts/notarize_dmg.sh takes)
set -euo pipefail
scripts="$(cd "$(dirname "$0")" && pwd)"

"$scripts/create_dmg.sh"
"$scripts/notarize_dmg.sh"
