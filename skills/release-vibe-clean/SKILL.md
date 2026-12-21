---
name: release-vibe-clean
description: "Publish a Vibe Clean release: a signed, notarized VibeClean.dmg on GitHub Releases, tagged vX.Y.Z, with fl-dmg from the FredyLabs toolset. Use when asked to release or publish Vibe Clean, cut a new version, or upload a DMG to GitHub. Not for `scripts/build-app.sh --install`, which only installs a local build."
---

# Release Vibe Clean

Vibe Clean releases with `fl-dmg` (the FredyLabs toolset's `mac-release` skill), driven by the `mac` section of
`.fredylabs.json`. Installed copies ask GitHub for the newest release (`Sources/KeepMyMacClean/AppUpdater.swift`) at
launch and once a day, compare its tag (`vX.Y.Z`) with their own version and download the attached `VibeClean.dmg`.
So the tag stays `vX.Y.Z` and the DMG keeps its name.

1. From a worktree on `origin/main` with nothing uncommitted: `fl-dmg release`, a dry run that shows the version
   (the app's when newer than the last tag, else the minor raised), the notes and the steps.
2. Confirm the version and the notes with the user; `--version X.Y.Z` or `--notes <file>` to change them.
3. With their yes: `fl-dmg release --apply`. It runs `make test`, commits `Bump version to X.Y.Z`, builds with
   `scripts/build-app.sh`, signs with the Developer ID, notarizes with the App Store Connect key in
   `~/.appstoreconnect`, pushes, tags, publishes the release and checks GitHub names it the latest.
4. Share the release URL it prints.

`fl-dmg check` says whether this Mac can release (read only); `fl-dmg build --notarize` makes the DMG without
publishing anything.
