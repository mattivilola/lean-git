Lean Git 0.8.0 brings local edits into History and makes incoming updates quicker.

- Click **View Changes** above the graph or press **⇧⌘G** to see uncommitted files, review diffs and choose what to stage.
- Use **Discard Hunk** or **Discard File** to undo unstaged edits. Lean Git asks first, keeps staged changes intact and saves a recovery copy under **Discarded Files**.
- **Sync** now fast-forwards immediately when your checkout is clean and your configured upstream has only incoming commits. To preview first, right-click the current branch and choose **Review pull or push…**.
- If local edits block a pull, press Return to open **View Changes**. Pushes still require confirmation. Press Return to confirm or Escape to cancel.

Requires an Apple silicon Mac, macOS 26 or later and Git. [Guide](https://leangit.com/guide/) · [Recovery](https://github.com/mattivilola/lean-git/blob/main/docs/recovery.md)
