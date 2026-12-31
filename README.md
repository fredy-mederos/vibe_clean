<img src="Resources/AppIcon-1024.png" width="80" alt="Vibe Clean icon" align="left" style="margin-right:16px" />

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)<br>[![Latest release](https://img.shields.io/github/v/release/fredy-mederos/vibe_clean)](https://github.com/fredy-mederos/vibe_clean/releases/latest)

<br clear="left"/>

# Vibe Clean

A small menu bar app that shows how much disk space is left, how fast it's shrinking, and lets
you pick developer junk to clean: Xcode DerivedData, Gradle caches, project `build/` and
`node_modules/` folders, git worktrees, throwaway simulators and emulators, old IDE versions, package manager
caches, Docker data, plus your own large files and forgotten downloads. It also finds the big folders git ignores in
your projects (renders, exports, drafts), Kotlin/Native and other toolchains, and game engines' export templates
and caches.

To make the numbers add up to what Finder shows, it lists what it can't clean too, kept and dimmed: game engines
(an Unreal Engine install is tens of gigabytes in `/Users/Shared`), the Claude app's data, recent AI conversations,
the Android SDK parts in use, your projects' own files (one line per folder, without what other categories list),
your Photos library, Mail, Messages, the apps' own data and the Trash, macOS and what it downloaded, your apps, and
Other data: the rest of the disk folder by folder (your Documents and Downloads, hidden tool folders like `.codex`,
what each app keeps in your Library, `/tmp`, macOS's logs and caches, Homebrew), with a "?" line for what only macOS
reads (Spotlight's index, file versions). The whole disk card at the end of the list splits the used space into what
Vibe Clean can clean, what it only lists, macOS and apps, your projects' files, Photos and the apps' data, other data,
and everything else (what no line can name, mostly how APFS counts shared data), with a button to System Settings →
Storage. The categories go biggest first (Sort: Largest or By kind). Every scan also looks for projects made since, so a new repository shows up with
its worktrees and build folders.

Photos, Mail, other apps' data and most of the Library are private on macOS. Vibe Clean measures them with **Vibe Clean Measure**, a
helper inside the app that you give Full Disk Access (the Allow… button under that category). The helper is
sandboxed to read the whole disk and write nowhere, so the permission can't change or delete anything; Vibe Clean
itself never gets it. Vibe Clean runs its own copy of the helper from `~/Library/Application Support/KeepMyMacClean`
and launchd starts it, so macOS checks the helper's permission rather than Vibe Clean's (inside the app, macOS
judges it as Vibe Clean). The permission follows the Developer ID signature, so it stays across updates.
Without it, those lines say they can't be measured instead of guessing.

External disks get the same treatment while they're connected: each has its own ring next to the Mac's, its projects,
worktrees, renders and big files are listed and cleaned with the same rules, and it has its own "where the space goes"
card. Click a ring to see only that disk. Its other folders are listed for their size, and what you move to the Trash
goes to that disk's own Trash. Disk images, network folders and Time Machine disks aren't shown, and Settings →
External disks turns any other one off. The menu bar, the trend, the alerts and the weekly summary are about the Mac's
own disk.

Cleaning is always manual: nothing is deleted until you select it and confirm.

<p align="center">
  <img src="screenshots/vibe-clean.png" alt="Vibe Clean's menu bar window: free space, what can be cleaned by category, and the projects' build folders" width="400" />
</p>

## Download

**[Download VibeClean.dmg](https://github.com/fredy-mederos/vibe_clean/releases/latest/download/VibeClean.dmg)**
(the latest release, for macOS 14 or later on Apple silicon and Intel), open it and drag Vibe Clean into
Applications. Every version is on the [releases page](https://github.com/fredy-mederos/vibe_clean/releases).

Vibe Clean was called KeepMyMacClean until version 1.2.0. If you had it, move KeepMyMacClean to the Trash after
installing Vibe Clean: your settings and free-space history carry over (they stay in
`~/Library/Application Support/KeepMyMacClean`). Then check Settings → Open at login once.

It tells you when there's a new version: the bottom of the menu bar window shows the version and Check
for Updates, which turns into a green Update Available when GitHub has a newer release (it asks when
the app starts and once a day). Settings → Updates shows the same, with Download.

## Build and run

```bash
./scripts/build-app.sh --install   # builds "dist/Vibe Clean.app", copies it to ~/Applications, launches it
swift run KeepMyMacClean           # quick dev run (no notifications or login item outside a .app)
swift test                         # unit tests (use a fake home folder, never touch real files)
make test                          # the architecture checks (fl-check, when it's installed), then the tests
swift run kmmc scan                # read-only: print what the app would find
swift run kmmc discover            # read-only: show where your projects were found
swift run kmmc history             # read-only: free-space samples and the current trend
swift run kmmc digest [--sample]   # read-only: the weekly summary (needs 2 days of history; --sample fakes a week)
swift run kmmc projects            # read-only: stack, description and git activity of each project
swift run kmmc worktrees           # read-only: each git worktree, whether it's merged, and what's offered
```

The app icon is drawn in code: `swift scripts/make-icon.swift` writes `Resources/AppIcon.icns` (and a 1024 px
PNG preview), which `build-app.sh` copies into the bundle.

`build-app.sh` stamps each build: the version in `Resources/Info.plist` (`scripts/version.sh` prints or sets it),
the build number (commit count), the short commit hash (`+` when built with uncommitted changes) and the build
date. Settings → About shows them, the same rows as Vibe GitTree and Vibe Notepad.

Debug builds check for updates only when asked. `-CheckForUpdates YES` checks at launch as the released app does,
`-UpdateRepository owner/name` tries another repository's releases (one with a newer version shows Update
Available), and `-OpenMenuBarWindow YES` opens the menu bar window at launch:

```bash
CONFIG=debug scripts/build-app.sh
open -n "dist/Vibe Clean.app" --args -UpdateRepository fredy-mederos/devwispr -OpenMenuBarWindow YES
```

## Releasing

Releases are made with `fl-dmg`, from the author's private toolset, configured by the `mac` section of
`.fredylabs.json`. It builds the app for Apple silicon and Intel with `scripts/build-app.sh`, signs it with a
Developer ID (with the hardened runtime), packs it into `dist/VibeClean.dmg`, has Apple notarize it, staples the
ticket, tags the commit with the version and publishes the GitHub release. The `release-vibe-clean` skill
(`skills/`, linked for Claude Code and Codex) walks through it. Installed copies find a release within a day.

Without the toolset, the same disk image by hand:

```bash
CONFIG=release ARCHS="arm64 x86_64" scripts/build-app.sh
codesign --force --options runtime --timestamp --sign "Developer ID Application: Your Name (TEAMID)" "dist/Vibe Clean.app"
mkdir -p dist/dmg && cp -R "dist/Vibe Clean.app" dist/dmg/ && ln -s /Applications dist/dmg/Applications
hdiutil create -volname "Vibe Clean" -srcfolder dist/dmg -format UDZO dist/VibeClean.dmg
```

On first launch the app walks your home folder for projects and remembers their parent folders
(`~/Documents/projects`, `~/AndroidStudioProjects`...); it does the same on external disks. Edit them in Settings. macOS asks once for
access to Documents, Desktop and Downloads.

## How items are classified

| Kind | Meaning | Examples |
|---|---|---|
| Safe | The owning tool recreates it. Cost: a slower next build or a re-download. | DerivedData, project build folders, merged git worktrees, Gradle build cache, npm/pnpm caches, unavailable simulators, throwaway simulators and emulators, Remotion bundles and other temp-folder leftovers, browser caches, the current IDE's indexes |
| Review | Probably not needed, but worth a look. | iOS DeviceSupport, apps and data on a simulator, your own emulators, unmerged worktrees whose commits stay on a branch, folders left in a worktrees folder, old Android Studio versions, Gradle dependencies, CocoaPods specs repo, older SDK platforms, unused Docker images and volumes, Codex and Claude Code conversations older than 30 days |
| Kept | Shown for the space it takes, never offered. | Simulator runtimes, worktrees with work only they have, simulators that are running right now |
| My files | Your own files. Only ever moved to the Trash, with a suggestion for each. | Installers, archives already extracted, APK/IPA builds, videos, folders of smaller videos that add up (screen recordings), VM disks, ML models, old downloads |

Caches are deleted permanently (moving gigabytes of caches to the Trash frees nothing); your own files
go to the Trash.

Sizes are what deleting frees, not what `du` adds up: data a file shares with an APFS clone outside the item
doesn't count, so a worktree's copy of a video cloned from the main checkout shows as ~0, and files cloned
within an item count once.

Every item says why it's listed, what cleaning costs and what happens afterwards (the ⓘ button). Review
rows show the cost inline, colored by level:

| Cost level | Meaning | Examples |
|---|---|---|
| Rebuild | Recreated locally, next build is slower | DerivedData, Gradle build cache |
| Re-download | Fetched again from the network | Gradle dependencies, SDK platforms, simulator runtimes ("~8.8 GB from Apple") when offered |
| Lose an option | No data lost, but a possibility is gone | Toolbox rollback backups, old IDE settings |
| Data loss | Can't be recovered (red, and called out when confirming) | Emulators, Docker volumes and stopped containers, Xcode archives (dSYMs) |

Facts come from your projects where cheap: which Gradle version each project's wrapper uses, which API levels
they compile against, which Podfiles still use the git CocoaPods specs, how many simulators use a runtime.

Simulator runtimes are kept: they're listed with their size and how many simulators use them, but never offered,
because every project's simulators need them and downloading one takes a while. Settings → Cleaning → "Never offer
simulator runtimes" is on by default; turned off, they're offered as Review again.

Throwaway simulators and emulators, the ones named like "<App> tmp …" (Android AVDs: `App_tmp_phone`) that tools
create for one task, are offered whole (`xcrun simctl delete`, the AVD folder) and Safe once they're shut down
and weren't used in the last 2 days; before that they're Review. Other simulators only offer erasing their apps and
data, and other emulators are Review with their data.

Where a tool has its own cleanup command, the app uses it (`xcrun simctl delete unavailable`,
`xcrun simctl runtime delete`, `xcrun simctl erase`). Every path passes `PathGuard` before deletion: it must be
at least two levels inside your home folder and never one of the well-known folders. The exceptions are what's
inside your own temp folder (`/var/folders/…/T`, below) and external disks: only those connected at that moment, at
least two levels in too (a loose file at the top can go to the Trash), and never macOS's own or hidden top folders.

A project folder is only deleted when it passes two checks:

1. **It's a known build folder** in the place its tool puts it: `build/` next to `build.gradle(.kts)` or
   `pubspec.yaml`, `node_modules/` next to `package.json`, `Pods/` next to `Podfile`, `vendor/bundle/` with a
   `Gemfile`, NuGet `packages/` next to a `.sln`, Flutter's `ios/Flutter/*.framework`, Elixir `_build/` and
   `deps/`, `.venv/`, `dist/`, `.playwright-cli/` and so on (`ProjectArtifacts.rules`). Xcode DerivedData
   built with `xcodebuild -derivedDataPath` is found wherever it is and whatever it's called
   (`ios/build/DerivedData`), by what Xcode puts in it: an `info.plist` naming the workspace, `Build/`, and
   its logs or caches.
2. **Git ignores it** (the folder, or every file in it) **and nothing inside is tracked** (`GitIgnoreCheck`).

Git only ever removes folders from the list, never adds them, so gitignored app data (`data/`, `uploads/`,
`captures/`, `.env`) is never offered. Neither is a gitignored worktrees folder like `.claude/worktrees/`:
worktrees have their own category, below. Folders that fail the git check are kept and listed in the ⓘ
popover with the reason. Projects outside git can't be confirmed, so they're Review instead of Safe.
The ⓘ popover lists every folder that will be deleted.

## Git worktrees

Claude Code, Codex, Cursor and Conductor make a git worktree per task: a full checkout with its own
`node_modules/` and build outputs, so they add up fast. The app finds the worktrees of your repositories
wherever they are (`.claude/worktrees/` inside the repository, sibling folders) and the ones those apps keep in
their own folders (`~/.codex/worktrees`, `~/.cursor/worktrees`, `~/conductor/workspaces`, `~/.t3/worktrees`).

A worktree counts as merged, and is offered whole, when removing it loses nothing:

1. **Everything committed in it is in the main branch** (origin's default branch, or `main`, `master`,
   `develop` or `trunk`, local or on origin). `git branch --merged` only sees merges and fast-forwards, so
   the content is compared too, which catches GitHub's rebase and squash merges. Any of these counts:
   its commit is in main's history; main has the same version of every file it changed; every commit has a
   twin in main with the same changes (patch ids without context lines, because after a rebase the lines
   around a change often differ and `git cherry` misses it); or one commit in main has all its changes
   together (a squash merge).
2. **Nothing is uncommitted**: no modified, staged or untracked files. Ignored build outputs don't count.
3. **It isn't locked** (`git worktree lock`) and has no submodules, which `git worktree remove` won't take.

It's removed with `git worktree remove`, after checking it's still on the commit that was scanned; git itself
refuses if any file changed since. The branch stays.

A merged worktree is only Safe when nothing else is lost with it either. It's Review when:

- **It has git-ignored files of its own**: renders, captures, screenshots attached to a PR. Ignored files in
  build output, cache and editor folders (`build/`, `node_modules/`, `.idea/`, DerivedData...) don't count, and
  neither do files the main checkout has too, byte for byte (apps copy `.env` and the like into new
  worktrees; APFS clones are recognized without reading them). Nor do the `local.properties` Android Studio
  writes with only the SDK's location, ignored lock files, or `.DS_Store`. The row says how many and the ⓘ
  names the biggest.
- **Something has it open right now**: a terminal, a Claude Code session, an editor, a running build (one
  `lsof -n -P` pass over your processes, a fraction of a second). The `adb` server, which keeps the folder it
  was started from until you restart, doesn't count.
- **It was used in the last 2 days**, since a session or editor may still come back to it. "Used" means its
  last commit or checkout, or the latest edit to a file that's still uncommitted. Not the index: every
  `git status` from an editor or git app rewrites it, and a Mac you just moved to would otherwise show every
  worktree as used today.

Each worktree's row says at a glance whether its work is in the main branch: a green check ("In main") when every
commit is there and nothing is uncommitted, an orange warning ("Not in main", with "3 commits" or "2 uncommitted"
next to it) when something isn't. The full sentence is in the row's tooltip.

Every worktree is listed, with what it takes on disk, and what's offered depends on what removing it would lose:

- **Merged**, as above: the whole worktree.
- **Not merged, but its commits stay on a branch and nothing is uncommitted**: the whole worktree too, as Review,
  once it wasn't used in the last 2 days and nothing has it open. The row says where the commits stay
  ("its 2 commits stay on feature"); a detached worktree counts when a branch or tag contains its commit.
  Git-ignored files only it has make it Data loss, as above.
- **Otherwise** (uncommitted changes, commits on no branch, in use): its gitignored build folders, with the same
  checks as a project, and the row shows both sizes ("690 MB of 895 MB") and what keeps the worktree
  ("Not in main 2 uncommitted · 1 commit · build only"). With no build folders it's listed as kept, so you still see
  the space it takes. Project build folders skips linked worktrees, so nothing is listed twice.

Repositories are found by their `.git` folder too, so worktrees of a repository with no project files at the top
(notes, docs, labs) are listed. A folder in a repository's `.claude/worktrees/` that git doesn't list as a worktree
(a separate clone, or a worktree whose registration is gone) is offered for the Trash, as Review, since git can't
tell whether its work is saved elsewhere.

With worktrees of more than one repository, they're grouped by repository: each group's row shows how many there
are, what they take, what can be freed and when any of them was last used, its checkbox selects them all, and
tapping it folds them away.

`kmmc worktrees [text]` shows all of this per worktree, for the worktrees whose path contains `text`, and the
leftover folders.

## Lists

Each row shows its size on the right, and when it was last used as a colored tag ("3 days", "2 wk", "5 mo"): orange
while it may still be in use (two days), green after a month, when it's safer to clean, and gray in between; kept
rows never turn green. Hover it for the date. Each category's list can be sorted by
Oldest, Newest or Largest, remembered per category; projects and worktrees start with the oldest, the rest with the
largest. Kept rows have a lock instead of a checkbox and don't count in any total.

DerivedData rows say which project they belong to, and which worktree when they come from one. Folders Xcode left
with only logs and test results are one row per project. Project rows inside a repository carry its name
("game/web").

The last scan is saved in `~/Library/Application Support/KeepMyMacClean/last-scan.json`, so the list shows as
soon as the app opens. Its rows are dimmed and can't be selected until the new scan measures them again.

## Smarter suggestions (optional)

With Settings → Suggestions → "Smarter suggestions (on-device AI)" on (macOS 26+ with Apple Intelligence),
Apple's on-device Foundation Models write a one-line suggestion for each of your own files from its name, type,
folder, size and dates. Suggestions are generated when a row appears, cached in
`~/Library/Application Support/KeepMyMacClean/suggestions.json`, and fall back to the fixed text. The model
only writes text; it never changes what an item is or what cleaning does. Nothing leaves your Mac.

Project rows show what each project is. The app reads the stack (Next.js, Flutter, Android…), the project's own
description (package.json, pubspec.yaml or the README's first paragraph, skipping template text and bare links)
and git activity. With Smarter suggestions on, the model condenses descriptions that are long or not in English
("React escape room prototype inspired by Rusty Lake games"); it never sees dates, so it can't misjudge activity.
Without a description the line is built from the stack and latest commit, because in testing the model only
guessed from the folder name. `swift run kmmc projects` lists what the app knows about each project.

## Free space history

The app samples free space every 30 minutes while it runs and keeps 90 days in
`~/Library/Application Support/KeepMyMacClean/history.json`. The trend ("−2 GB/day · full in ~14 days")
uses the last 7 days and ignores jumps up from cleanups, so cleaning doesn't hide how fast the disk fills.
A full scan runs every 6 hours; categories that grew more than 500 MB in about a week show it.
A notification fires when free space drops below your threshold, or when the current pace fills the disk within a week.

Once there are 2 days of history, the popover shows a summary card ("Free space down 9 GB this week. Xcode and
simulators grew 6.1 GB, mostly Acme build data…") with a shortcut that selects the item that grew the most. With
a full week of history it's also sent as a weekly notification (Settings → Alerts). `swift run kmmc digest`
prints it; `--sample` shows a made-up week.

The summary is written by the app, not a language model: in testing, Apple's on-device model reworded it
accurately but kept dropping the most useful details (which item grew, the pace, what you cleaned).

## Temporary files

Your temp folder (`$TMPDIR`, `/var/folders/…/T`) is where command-line tools work, and some never clean up.
Remotion's `bundle()` copies the whole project, `public/` folder included, for every render; Instruments
leaves raw recordings; Xcode leaves export folders. The app groups these by tool (Safe, with what to quit
first) and lists any other temp file or folder of 100 MB or more that nothing changed for 3 days (Review).
Leftovers changed in the last hour are left out, since a render may still be using them, and so is Apple's
own (`com.apple.*`).

To stop Remotion bundles piling up, delete the folder `bundle()` returns once the render is done and pass
`symlinkPublicDir: true` so `public/` isn't copied each time.

## Layout

The package is split in layers, and dependencies only point inward:

- `Sources/CleanerDomain`: what an item is, how safe it is to clean and what that costs, the order of the lists,
  the free-space history and its trend, the weekly summary, the settings. Foundation only: no disk, clock or
  randomness, so the times it works with are given to it.
- `Sources/CleanerApplication`: `ScanEngine`, which runs the scanners it's given (each lists items quickly and
  returns probes; the engine measures probes in parallel and streams results), and the ports the outer layers
  fill: `CleanupScanner`, `ValueStore`, `ItemCleaning`, `ProjectFinding`, `DiskListing`, `BlockerChecking`.
- `Sources/CleanerInfrastructure`: the adapters. `Scanners/` has one scanner per category (`Scanners.all`), plus
  git worktrees, project discovery, sizing with APFS clones, the cleaner and the stores in Application Support.
- `Sources/KeepMyMacClean`: SwiftUI `MenuBarExtra` app (the code keeps the app's first name), with its version info
  and update checks (`UpdateCheck.swift` is the same file in Vibe GitTree and Vibe Notepad). It works with the
  ports in `AppDependencies`; only `Composition/LiveDependencies.swift` names the adapters.
- `Sources/kmmc`: read-only CLI, its own composition root. `KMMC_MEASURE_HELPER=<Vibe Clean Measure.app>` measures
  the private folders with the helper, as the app does.
- `Sources/VibeCleanMeasure`: the read-only helper given Full Disk Access (`Resources/Measure.entitlements`,
  `Resources/MeasureInfo.plist`), built into `Contents/Helpers` and signed on its own with the Developer ID by
  `scripts/build-app.sh`.
- `Tests/CleanerTests`: Swift Testing suite.
- `Tests/KeepMyMacCleanTests`: the update check's version comparison and GitHub parsing, and which disks are shown.

`make test` holds the layers with `fl-check` (`Tools/known/layers.json`): what each layer may import, no clock,
randomness or disk in the domain and application, the code's shape against a baseline that only shrinks
(`Tools/known/shape.json`), and that these notes name things that exist.

## Roadmap

1. ✅ Menu bar free space, dev cleaners (safe + review), project discovery, low-space alert, open at login
2. ✅ One-click selection of inactive projects and DerivedData, older Android SDK platforms/sources/build tools, Docker (`docker system df` + prune)
3. ✅ Large files and downloads with suggestions (Trash only), free-space history, trend and "days until full", category growth, redesigned popover
4. ✅ Cost of cleaning on every item (reason, cost level, ⓘ details, data-loss warning), optional on-device AI suggestions, build version in Settings
5. ✅ Weekly summary of what changed, with a shortcut to the biggest grower
6. ✅ Project one-liners: stack, description and git activity, condensed on-device when long or not in English
7. Explaining unknown big folders (curated list + optional cloud model)
8. Treemap explorer
9. ✅ Full Disk Access view of hidden space (Photos, Mail, Messages, apps' data, Trash) through a read-only helper

## License

MIT, see [LICENSE](LICENSE).
