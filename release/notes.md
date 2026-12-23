Lean Git 0.7.3 speeds up Merge & Push when you stay on your branch.

- For eligible merges, Git prepares an isolated index and skips copying the full project. Your staged, unstaged and untracked work stays in place.
- Watch for **Preparing isolated Git index** in the progress banner. Click the clock to see how long each step took.
- Git still creates and signs the merge commit according to your settings. Lean Git checks the result against the preview and verifies the push. Repositories with hooks, filters or other settings that require files on disk keep the full checkout.

Requires an Apple silicon Mac, macOS 26 or later and Git. [Guide](https://leangit.com/guide/) · [Recovery](https://github.com/mattivilola/lean-git/blob/main/docs/recovery.md)
