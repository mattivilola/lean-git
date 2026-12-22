# How Lean Git protects changes

## Merge & Push

Lean Git compares local commits. An explicit merge preview fetches the destination and checks its remote address and exact tip. A merge requires a same-name upstream, one matching fetch and push URL, and no unrelated local-only destination commits. Already merged work produces no push. The preview lists the net files in the predicted merge result. Protected branches and server hooks can still reject the push.

When the destination is free, Lean Git uses a detached linked worktree in the app’s private operations directory. It verifies both parents and the resulting tree before advancing the local destination with an expected-old-value check. A current destination must be clean and updates in place. If a separate worktree owns the destination, open that checkout first. Lean Git never force-pushes or switches the source as a merge shortcut.

If a push fails, review **Recovery**. **Verify & Retry Push** checks the actual remote before trying the same commit again. It will not repeat the merge. A lost response can mean the server already accepted the push. If refs diverged or the result is uncertain, use **Show in Finder** and inspect the worktree and remote manually. **Handle Manually** archives the pending record. It does not undo a merge or recall a push. An unneeded clean integration checkout may be removed, but unique work is retained.

## Switching branches

The save belongs to the repository, checkout, original branch and base commit. A local journal lives under `~/Library/Application Support/Lean Git/Operations`. Save & Switch creates a private recovery ref and a normal Git stash with a unique ID, including untracked files. A separate ref pins the exact stash object so stash-list reordering does not change the restore target. Restoration uses the original index state and checks the resulting files. It is triggered only during an explicit switch or **Restore Here**.

- Pause editors, agents and other Git tools while switching. A check cannot make multiple filesystem operations atomic against an outside writer.
- Ignored files remain in place. Avoid storing secrets in non-ignored files. A stash and its backups are ordinary local Git objects. A manual mirror push or backup outside Lean Git can copy private refs.
- If the branch moved, was recreated or has new changes, inspect **Recovery**. Do not retry an interrupted application blindly. Check `git status`, `git diff` and `git diff --cached` before applying anything else.
- Copy the stash ID to inspect with `git stash show --include-untracked --stat <id>`. The backup ref stores the worktree snapshot. Its second parent records the staged tree. Review a backup with `git show --stat <backup-ref>`. Restore into a separate clean checkout at the original base if uncertain.
- **Keep Copy · Stop Auto-Restore** retires the automatic restore record. It does not delete the saved objects. Successful saves currently remain in Git for recovery. Review retention manually with `git stash list` and `git for-each-ref refs/lean-git/`. Never blindly drop the newest stash.
- Sparse indexes, unusual path types, edited submodules, missing reflogs, custom filters and file-mode changes can prevent a verified round trip. Use Git directly for these cases. Git snapshots do not preserve extended attributes or arbitrary filesystem metadata.

## Local merge, rebase, cherry-pick, revert and amend

These commands act on the current checkout. They never push. Stop other writers, confirm the branch and back up work before rewriting history. A successful preview of Merge & Push uses a different, isolated workflow. If its preview reports conflicts, open the destination and choose the local merge from the source branch menu. Review the final push separately.

- A local history action pins the previous commit under `refs/lean-git/history/` before invoking Git. To find the old tip, run `git for-each-ref --format='%(refname) %(objectname) %(subject)' refs/lean-git/history/`. Match the full ID from the preview or reflog. Use `git branch rescue/my-review <verified-full-id>` with a new branch name to keep it available. This creates a pointer and leaves the checkout in place.
- After a pause or relaunch, use **Repository → Resolve & Continue**. The app checks Git’s operation markers, the saved record and original tip before offering Continue or Abort. If the operation is external or no longer matches, inspect `git status` and finish in the initiating tool. A rebase may temporarily show detached HEAD. Avoid switching branches during that time.
- Select an unresolved regular text file. Use the arrows to move between blocks. Take either side or both (left then right). These choices edit the result in memory. Use **Undo** before staging. For incomplete or nested markers, edit by hand or use an external resolver.
- Choose **Whole file** to inspect complete versions. Compare the indexed versions with the base and the editable working file. **Use entire file** replaces the whole result, including automatically merged changes. Remove conflict markers and inspect the complete result before saving. To keep a deletion or handle a binary, symlink, custom merge driver or complex rename, resolve and stage it with Git, then reload.
- **Save & Stage File** writes the result and stages only the selected path. Before writing, Lean Git checks the operation, index and on-disk bytes. It keeps the original working bytes in a `conflict-*` file inside the checkout’s private Operations directory. Those bytes may include sensitive text. Keep recovery data private. A failure during staging can leave an edited working file. Review both diffs and reload before retrying.
- Review all index entries. Continuing uses Git’s prepared commit message. Additional commits can pause again. For an empty replay or an unexpected stop, inspect `git status` and decide how to proceed in Git. Never retry a history rewrite blindly.
- **Abort** asks Git to return to its starting point. Copy any edits you need elsewhere first, including staged resolutions. The original tip cannot recover uncommitted edits. A moved branch, unrelated staged file or unmatched operation may block recovery. Inspect the worktree and refs before proceeding manually.
