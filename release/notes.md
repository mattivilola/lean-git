Lean Git 0.4.0 adds local history editing and conflict resolution for Apple silicon Macs running macOS 26 or later.

- Preview a local merge or rebase. Reorder up to 200 non-merge commits and fold fixes into earlier work.
- Compare both sides and the common base of a text conflict. Edit and stage the result, then continue or abort a recognized Lean Git operation, even after reopening.
- Inspect blame and follow a file across renames. Jump from a line to the commit that changed it.
- Read committed patches side by side, stage or unstage individual text lines, reuse recent messages and amend an unpublished commit.
- Cherry-pick or revert an ordinary commit. Lean Git preserves the original tip locally before changing history.
- Start reading the active checkout while the window opens, reuse unchanged history and pause repository watching when hidden.

Open trusted checkouts and pause concurrent writers. Local history actions never push. A conflicting Merge & Push preview stops before changing either branch. Open the destination, merge locally and review the push separately. Keep Git available for complex histories, binary conflicts and externally started operations.

[Guide](https://leangit.com/guide/) · [Recovery](https://github.com/mattivilola/lean-git/blob/v0.4.0/docs/recovery.md)
