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

## Support Lean Git

Lean Git is free and open source. If it saves you time, choose **Lean Git → Support Lean Git…** to buy me a coffee or a beer. Every donation helps me keep improving it.

After five separate days of use, Lean Git may show a reminder when you open or return to History. **Not Now** or Escape snoozes it for 30 days. **Don’t Ask Again** turns reminders off on this Mac. **Donate Now** opens Buy Me a Coffee in your browser. When you return, choose **I Donated — Don’t Ask Again** to stop reminders. Lean Git keeps this preference locally and doesn’t check payment records.

## Navigate large repositories

Drag a repository tab to the left or right half of another tab to insert it before or after that tab. A blue line marks the drop position. Right-click a tab for **Move Tab Left** or **Move Tab Right**. The order is saved on your Mac. Reordering keeps the selected checkout, patch and draft in place and updates the ⌘1–9 shortcuts.

Local and remote branches use collapsible folders. For example, `feature/editor/selection` appears under **feature → editor**. Each remote has its own folder. The sidebar remembers expanded folders per checkout and reveals the current branch on open. Filter by any part of the full branch name to search inside closed folders. Use the searchable source and destination pickers to compare branches without opening the whole tree.

## Toolbar indicators

**Changes** counts modified files and flags conflicts. **Sync** shows incoming (↓) and outgoing (↑) commits from local tracking data. Both arrows turn orange when the histories diverge. Click **Sync** to check the remote. If your working tree is clean and your configured upstream is only ahead, Lean Git fast-forwards immediately. Pushes and upstream setup still require review. Press Return to confirm or Escape to cancel. Right-click the current branch and choose **Review pull or push…** to preview even a clean pull.

A blue dot on **Fetch** means you haven’t fetched for this tracked branch in this tab in the last 15 minutes. It’s a reminder to check. Only a remote check can tell you whether new commits are available. The toolbar never polls the network.

## Branches and history

The graph uses a laptop for a local branch, a cloud for a remote-tracking branch and a check for HEAD. The current branch shows its ahead (↑) and behind (↓) counts. A remote tip marked **+6** has six commits to review. The dot separator in **name · +2** indicates two additional labels on the same commit. Hover to see all names. Fetch to update the local view of the remote, then choose **Review ↓6** to inspect the incoming commits without pulling, even outside the loaded rows.

The quick actions above History show **Merge…**, **Compare…**, **Cherry-pick…** and **Revert…**. Select a non-merge commit to preview a cherry-pick or revert. Open **More** for local history actions. Choose **Merge…** or **Compare…** to see the branch pickers and use the back arrow to return. Lean Git remembers the last local pair you compared or previewed for merge when you reopen the same checkout on the same branch. **⌘K** compares the selected pair directly and **⇧⌘M** previews Merge & Push.

Right-click a commit to inspect or copy it, or preview cherry-pick or revert for an ordinary commit. Right-click a branch to reveal, review or switch it. Drag **Local**, **Worktrees**, **Remotes** or **Tags** onto another heading to reorder sections, or right-click a heading to move it. Each checkout remembers its layout and which sections were open.

## Agent review inbox

Open **Review inbox** (⇧⌘I) in a repository and check **Review into**. The inbox lists unmerged branches by most recent commit, even outside the loaded graph. **Agents** includes `agent/`, `agents/`, `co/`, `codex/`, `claude/` and branches checked out in other linked worktrees. Choose **All branches** for other naming conventions. Type part of a branch name or its latest commit subject to narrow the list.

Select a branch to see the incoming commits and combined changes. Opening it leaves it unread. Choose **Mark reviewed** when you are done. If another unread branch is waiting, **Mark & Next** validates the current tips and opens the next unread review from your filtered list. It wraps to the top and skips missing or changed tips. Reopen **Inbox** to refresh the list. Your search, scope and Include reviewed setting stay with the tab for this session. A different source tip appears as **Updated**, including after a rebase. **Include reviewed** shows completed reviews and lets you reopen one to **Mark unread**. The last 1,024 marks are local to this checkout and Mac, keyed by source and destination branch names. Advancing the destination alone keeps the mark. Review is independent of merge and push.

The inbox uses local branches and remote-tracking refs. Fetch first if needed. Matching local and remote tips with the same branch name appear once. A branch disappears when Git can reach its tip from the destination. Squash merges may still appear.

![Agent review inbox in a disposable workspace](brand/marketing/screenshots/inbox.png)

## Review and merge

1. Open one or more local repositories with **⌘O**. Switch tabs with **⌘1–9** or **⌘P**. Click a branch to reveal its latest commit without switching branches.
2. Click the **eye** beside another local or remote-tracking branch. Review its committed work against your current branch without switching or fetching. To remember another destination for this source, choose it and click **Compare**. The center lists up to 300 incoming commits, with the full count. The inspector shows the combined changes since the common ancestor. Select a commit to inspect it, choose **All files** to return or **Done** to leave the review. Refresh if a tip moves.
3. Drag a local branch onto another in the sidebar or between unambiguous graph rows. Choose **Compare** or **Merge & Push…**. You can also preview a local merge when the destination is checked out, or a rebase when the source is checked out. Check the named remote, exact commits and resulting files. The preview fetches the destination. Dropping alone never publishes anything.
4. Confirm **Merge & Push**. For example, dragging `staging` onto `master` creates a two-parent merge commit even when a fast-forward is possible. Only the resulting master commit is pushed. Staging and its local edits stay in place.
5. Follow the preview, checkout, push and verification steps in the banner. **Preparing isolated Git index** means Git can skip copying the full project into a temporary checkout. Repositories with hooks or filters keep the full checkout. Click the clock to see where the time went. **Push verified** means the server has the merge commit and Lean Git is finishing local cleanup.

![Committed file diff in Lean Git](brand/marketing/screenshots/diff.png)

## Trace and edit history

History and Changes emphasize the first two folders of each path. Right-click a file to copy its name, repository-relative path or absolute path. **Open in Lean VS Code** and **Reveal in Finder** use the current working copy, which may differ from the selected commit. These actions require a regular file in this checkout. History and path copying still work for deleted files.

Click a file and switch between **Unified** and **Side by side**. Unified patches show old and new line numbers. Recent file lists and patches are cached in memory. Use **⌘R** to clear the review cache and reread the repository. Choose **Blame & History** to find who last changed a line at the selected revision. Click an ID to open that commit, including commits outside the loaded graph. File history follows renames for up to 300 commits. For a deletion the viewer uses the earlier revision.

![Line attribution in a synthetic Swift project](brand/marketing/screenshots/blame.png)

Right-click another branch to merge it locally into your current branch or rebase your current branch onto it. Check the exact tips and replay order. Move commits or use **Fixup** to fold a change into its predecessor. Use **Repository** or the graph’s **…** menu to cherry-pick or revert a selected ordinary commit. Start with a clean checkout. Each action saves the original tip. Nothing is pushed.

![Ordering three commits before a local rebase](brand/marketing/screenshots/rebase.png)

For a paused operation, choose **Repository → Resolve & Continue**. The sides scroll together. Highlighted spans show differing text and the result highlights the active block. Move between blocks with the arrows or **⌥⌘↑** and **⌥⌘↓**. Choose **Use current**, **Use incoming** or **Use both** (left then right) with **⌥⌘1**, **⌥⌘2** or **⌥⌘3**. **Undo** reverses an edit before staging. Check the editable result, then choose **Save & Stage File**. **Whole file** lets you replace the entire result, including automatically merged changes. During a rebase, the left side is the new base plus work already replayed. The right side is the commit being replayed. Review the index before continuing. Abort can discard manual edits. Read the [recovery guide](docs/recovery.md) first.

![Comparing versions during an externally started merge](brand/marketing/screenshots/resolution.png)

## Everyday work

| Action | Shortcut | What happens |
|---|---|---|
| Review inbox | ⇧⌘I | Find unmerged agent work for the selected destination |
| Changes & Commit | ⇧⌘G | Show staged and unstaged files, including untracked files, in the main window |
| New Branch | ⇧⌘B | Create a local branch at the current commit without switching |
| Fetch | ⇧⌘F | Refresh remote-tracking branches without pruning |
| Sync | ⇧⌘S | Fast-forward clean incoming changes or open the sync review |
| Resolve & Continue | ⇧⌘R | Review conflicts and resume a recognized local operation |
| Refresh | ⌘R | Read local history and branches again |
| Find commits | ⌘F | Search loaded commits by subject, author or commit ID |
| Review then commit | ⌘↩ | In Changes, show the staged patch, then press again to commit it |
| Back to History | Esc | Leave Changes, or close an open history patch |

Choose **View Changes** above the history graph or press **⇧⌘G** to see uncommitted files. If edits block a pull, **View Changes** is the default action in the sync sheet. Review your edits, then run Sync again when ready.

**Discard Hunk…** reverses one text hunk. **Discard File…** removes all unstaged edits to the selected file. Both require confirmation and leave staged changes intact. To discard a staged edit, unstage it first and review the resulting diff. For deleted files, **Restore File…** brings back the indexed version. Discarding a new file moves it into recovery. These actions require a supported preview. Use **Discarded Files** to open this checkout’s recovery folder in Finder. Lean Git keeps the previous file under its original relative path in a separate folder for each discard, in Application Support. Copies stay on your Mac until you remove them.

Changes opens in the main window and updates itself as files and the index change. Select a file to inspect it. Stage or unstage the file, use **Stage Hunk** in the patch or click the plus or minus beside a changed line. **Stage All** and **Unstage All** move a whole list. Select several files with ⌘-click or ⇧-click to move them together. After staging, Lean Git moves on to the next change. Replacements have a removal and an addition. Check both. **Review Staged** shows what goes into the next commit. Even if a patch is visible on open or reload, press **⌘Return** once to review and again to commit. Type a message and choose **Commit Staged**. The clock menu beside the draft lets you reuse recent messages or amend the last non-merge commit. Amend changes the commit ID and keeps a local recovery ref. Avoid rewriting published commits. A failed hook leaves your draft in the current session. Changes stays open after a commit. Press Escape to return to History. Use **Reload** only if an edit does not show up. Pause other writers while staging and committing.

![Staged patch, unstaged file and commit message in Changes](brand/marketing/screenshots/changes.png)

Badges show uncommitted files, conflicts and commits ahead or behind the upstream. They appear in each tab, beside **Changes & Commit** and on the current branch. The open tab updates as you work. Other tabs update after launch, and when you return to the app or switch tabs, at most every 15 seconds.

Use **Stash changes** to save work locally, including untracked files. Choose **Recovery → Restore Here** on the original branch with a clean checkout. Stashes and recovery refs remain available in Git.

Sync uses a same-name upstream or proposes origin for a new branch. Review before publishing. Pull only fast-forwards a clean checkout. For divergent tips, review a local merge or rebase first. Never retry a push with an uncertain outcome until you have fetched and reviewed the remote.

## Check activity and resource use

The bottom bar shows the current branch, unique commits from the last 24 hours, local branches and linked worktrees. It counts merge commits and counts shared history once across local and remote-tracking branches, tags and HEAD. It uses local Git data and committer time.

Memory shows the app’s physical footprint in decimal MB. CPU averages the previous sampling interval, with 100% representing one full core. Both exclude separate Git processes. The meter samples approximately every five seconds while the window is visible. Hide it in **Review → Show Status Bar**.

## Switch with edits

Click the arrow beside a local branch. **Save & Switch** keeps staged, unstaged and non-ignored untracked changes with the original branch. Returning restores the saved work when its identity and base still match. **Carry & Switch** explicitly asks Git to take edits along. If the branch already has a worktree, the arrow opens that checkout.

A save creates persistent local Git objects and a stash. Read [how recovery works](docs/recovery.md) before using it with sensitive files or a mirrored repository.

## Scope of this preview

- Merge & Push needs a same-name upstream and matching local and remote tips. If its preview reports conflicts, open the destination, merge locally, resolve and review the push separately.
- The graph starts with 300 rows and expands on demand to 10,000. History is listed by commit date, with children always above their parents. Search covers loaded history. Merge commit details use the first parent. Renames appear as removal and addition.
- History previews are limited to 2 MiB per file and clip lines over 8 KiB. Changes supports existing local branches with commits, up to 2 MiB per file and a 4 MiB staged patch. Partial staging is for ordinary text edits with up to 500 hunks. Renames appear as separate files. Use a hunk for CRLF files or a missing final newline. Use Git for large or unusual changes, submodules, LFS and the initial commit.
- Rebase handles up to 200 non-merge commits with a single merge base. For merge topology, skip, drop or reword, use Git. The editor supports regular UTF-8 conflicts up to 2 MiB per version. Finish externally started operations in the original tool.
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

To measure a trusted local checkout without capturing screens, build the development app and run `python3 script/profile.py /path/to/checkout 300`. This opens it three times. Add a final launch count from 1 to 20 to change the number of runs. The report separates the start of repository reads, graph readiness, main-thread delivery, the first visible table and the first file list. The final launch samples app-only CPU for 30 seconds, then hides the app for five minutes. Aggregate results stay in the ignored build directory. See the [daily trial guide](docs/daily-trial.md).

See the [distribution guide](docs/releasing.md), [brand artwork](brand/marketing/README.md) and [measurement notes](Benchmarks/RESULTS.md). Please include reproducible steps and Git and macOS versions in bug reports. Remove private repository content, credentials and identifying paths.

## License

Copyright © 2026 ILO Applications S.L. Lean Git is licensed under [AGPL-3.0-only](LICENSE). Sparkle and its bundled components retain their [third-party notices](release/SPARKLE-LICENSE.txt).
