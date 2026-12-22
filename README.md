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

## Navigate large repositories

Drag a repository tab to the left or right half of another tab to insert it before or after that tab. A blue line marks the drop position. Right-click a tab for **Move Tab Left** or **Move Tab Right**. The order is saved on your Mac. Reordering keeps the selected checkout, patch and draft in place and updates the ⌘1–9 shortcuts.

Local and remote branches use collapsible folders. For example, `feature/editor/selection` appears under **feature → editor**. Each remote has its own folder. The sidebar remembers expanded folders per checkout and reveals the current branch on open. Filter by any part of the full branch name to search inside closed folders. Use the searchable source and destination pickers to compare branches without opening the whole tree.

## Review and merge

1. Open one or more local repositories with **⌘O**. Switch tabs with **⌘1–9** or **⌘P**. Click a branch to reveal its latest commit without switching branches.
2. Select a source and destination and choose **Compare**. The inspector shows the branch diff since its merge base. Open a file to see the patch. Press Escape to return.
3. Drag a local branch onto another in the sidebar or graph, or choose **Merge & Push…**. Check the named remote, exact commits and resulting files. The preview fetches the destination. Dropping alone never publishes anything.
4. Confirm **Merge & Push**. For example, dragging `staging` onto `master` creates a two-parent merge commit even when a fast-forward is possible. Only the resulting master commit is pushed. Staging and its local edits stay in place.

![Committed file diff in Lean Git](brand/marketing/screenshots/diff.png)

## Everyday work

| Action | Shortcut | What happens |
|---|---|---|
| Changes & Commit | ⇧⌘G | Open staged and unstaged files, including untracked files |
| New Branch | ⇧⌘B | Create a local branch at the current commit without switching |
| Fetch | ⇧⌘F | Refresh remote-tracking branches without pruning |
| Pull or Push | ⇧⌘S | Review the destination, exact tip IDs and incoming or outgoing commits |
| Refresh | ⌘R | Read local history and branches again |

Select a file to inspect it. Stage or unstage the file, or choose a hunk from the patch. **Review Staged** shows what goes into the next commit. Type a message and choose **Commit Staged**. A failed hook leaves your draft in the current session. Reload the panel after editing files or changing the index elsewhere. Pause other writers while staging and committing.

![Staged patch, unstaged file and commit message in the Changes panel](brand/marketing/screenshots/changes.png)

Use **Stash changes** to save work locally, including untracked files. Choose **Recovery → Restore Here** on the original branch with a clean checkout. Stashes and recovery refs remain available in Git.

Sync uses a same-name upstream or proposes origin for a new branch. Review before publishing. Pull only fast-forwards a clean checkout. Divergent tips require manual reconciliation. Never retry a push with an uncertain outcome until you have fetched and reviewed the remote.

## Check activity and resource use

The bottom bar shows the current branch, unique commits from the last 24 hours, local branches and linked worktrees. It counts merge commits and counts shared history once across local and remote-tracking branches, tags and HEAD. It uses local Git data and committer time.

Memory shows the app’s physical footprint in decimal MB. CPU averages the previous sampling interval, with 100% representing one full core. Both exclude separate Git processes. The meter samples approximately every five seconds while the window is visible. Hide it in **Review → Show Status Bar**.

## Switch with edits

Click the arrow beside a local branch. **Save & Switch** keeps staged, unstaged and non-ignored untracked changes with the original branch. Returning restores the saved work when its identity and base still match. **Carry & Switch** explicitly asks Git to take edits along. If the branch already has a worktree, the arrow opens that checkout.

A save creates persistent local Git objects and a stash. Read [how recovery works](docs/recovery.md) before using it with sensitive files or a mirrored repository.

## Scope of this preview

- Merge & Push needs a same-name upstream and matching local and remote tips. Conflicts, divergent histories and a target owned by another checkout require manual resolution.
- The graph starts with 300 rows and expands on demand to 10,000. Search covers loaded history. Merge commit details use the first parent. Renames appear as removal and addition.
- History previews are limited to 2 MiB per file and clip lines over 8 KiB. Changes supports existing local branches with commits, up to 2 MiB per file and a 4 MiB staged patch. Partial staging is for ordinary text edits with up to 500 hunks. Renames appear as separate files. Use Git for large or unusual changes, submodules, LFS, resolving conflicts, rewriting history and creating the initial commit.
- Lean Git checks for changes before writes. Other programs can still race with Git. Inspect the result after hooks run or if any operation is interrupted.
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

To measure a trusted local checkout without capturing screens, build the development app and run `python3 script/profile.py /path/to/checkout 300`. This opens it three times. The final launch samples app-only CPU for 30 seconds, then hides the app for five minutes. Aggregate results stay in the ignored build directory. See the [daily trial guide](docs/daily-trial.md).

See the [distribution guide](docs/releasing.md), [brand artwork](brand/marketing/README.md) and [measurement notes](Benchmarks/RESULTS.md). Please include reproducible steps and Git and macOS versions in bug reports. Remove private repository content, credentials and identifying paths.

## License

Copyright © 2026 ILO Applications S.L. Lean Git is licensed under [AGPL-3.0-only](LICENSE). Sparkle and its bundled components retain their [third-party notices](release/SPARKLE-LICENSE.txt).
