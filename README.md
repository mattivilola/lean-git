<picture>
  <source media="(prefers-color-scheme: dark)" srcset="brand/marketing/crt-family/lean-git/wordmark-on-dark@2x.png">
  <img alt="Lean Git" width="207" src="brand/marketing/crt-family/lean-git/wordmark-on-light@2x.png">
</picture>

**Review branches, merge work and keep your checkout.** Lean Git is a native macOS Git client for developers working across several repositories and linked worktrees. It uses Swift, AppKit, SwiftUI and your installed Git. It works with private repositories and requires no Lean Git account.

[leangit.com](https://leangit.com/) · [Download for Mac](https://github.com/mattivilola/lean-git/releases/latest/download/LeanGit.zip) · [Release notes](https://github.com/mattivilola/lean-git/releases) · [Safety and recovery](docs/recovery.md) · [Benchmarks](Benchmarks/RESULTS.md)

[![Donate to Lean Git on Buy Me a Coffee](.github/donate.svg)](https://buymeacoffee.com/mattivilola)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="brand/marketing/screenshots/review.png">
  <img alt="Seven repository tabs, a colorful commit graph, local branches, worktrees and the file inspector" src="brand/marketing/screenshots/history.png">
</picture>

## Install

Requires Apple silicon, macOS 26 or later and Git from Xcode or Command Line Tools. Unzip the download, move **Lean Git** to Applications and open it. Use the Lean Git menu to check for updates, change automatic checks or enable background downloads. The official build uses Apple Developer ID signing, notarization and signed Sparkle updates.

This is an early preview. Start with a trusted checkout. Hooks, filters and credential helpers can run during Git operations. Keep other writers paused when switching a busy checkout.

## Review and merge

1. Open one or more local repositories with **⌘O**. Switch tabs with **⌘1–9** or **⌘P**. Click a branch to reveal its latest commit without switching branches.
2. Select a source and destination and choose **Compare**. The inspector shows the branch diff since its merge base. Open a file to see the patch. Press Escape to return.
3. Drag a local branch onto another in the sidebar or graph, or choose **Merge & Push…**. Check the named remote, exact commits and resulting files. The preview fetches the destination. Dropping alone never publishes anything.
4. Confirm **Merge & Push**. For example, dragging `staging` onto `master` creates a two-parent merge commit even when a fast-forward is possible. Only the resulting master commit is pushed. Staging and its local edits stay in place.

![Committed file diff in Lean Git](brand/marketing/screenshots/diff.png)

## Check activity and resource use

The bottom bar shows the current branch, unique commits from the last 24 hours, local branches and linked worktrees. It counts merge commits and counts shared history once across local and remote-tracking branches, tags and HEAD. It uses local Git data and committer time.

Memory shows the app’s physical footprint in decimal MB. CPU averages the previous sampling interval, with 100% representing one full core. Both exclude separate Git processes. The meter samples approximately every five seconds while the window is visible. Hide it in **Review → Show Status Bar**.

## Switch with edits

Click the arrow beside a local branch. **Save & Switch** keeps staged, unstaged and non-ignored untracked changes with the original branch. Returning restores the saved work when its identity and base still match. **Carry & Switch** explicitly asks Git to take edits along. If the branch already has a worktree, the arrow opens that checkout.

A save creates persistent local Git objects and a stash. Read [how recovery works](docs/recovery.md) before using it with sensitive files or a mirrored repository.

## Scope of this preview

- The destination needs a same-name upstream and matching local and remote tips. Conflicts, divergent histories and a target owned by another checkout require manual resolution.
- The graph starts with 300 rows and expands on demand to 10,000. Search covers loaded history. Merge commit details use the first parent. Renames appear as removal and addition.
- Diffs show committed changes only, with a 2 MiB preview limit per file and clipping above 8 KiB per line. Staging, editing commits, rebasing and resolving conflicts still require another tool.
- Lean Git has no analytics. Update checks contact GitHub. Repository operations use your configured remotes.

## Build and test

Use Swift 6.2+, the macOS 26+ SDK, Git and Python 3.10+. SwiftPM resolves the pinned Sparkle package. Local builds use an ad hoc signature and keep update checks off.

| Command | Purpose |
|---|---|
| `make build` | Create `dist/Lean Git.app` |
| `make run` | Build and launch the app |
| `make demo` | Open seven generated repositories with a disposable local remote |
| `make test` | Run release-mode tests in disposable repositories |
| `make capture` | Capture the fixture window in light and dark and report local timings |
| `make benchmark` | Measure the optimized Git reader |

See the [distribution guide](docs/releasing.md), [brand artwork](brand/marketing/README.md) and [measurement notes](Benchmarks/RESULTS.md). Please include reproducible steps and Git and macOS versions in bug reports. Remove private repository content, credentials and identifying paths.

## License

Copyright © 2026 ILO Applications S.L. Lean Git is licensed under [AGPL-3.0-only](LICENSE). Sparkle and its bundled components retain their [third-party notices](release/SPARKLE-LICENSE.txt).
