# Maintainer build and distribution

The ordinary source build is local. Distribution requires Xcode tools, a Developer ID Application certificate, an Apple notarytool Keychain profile, the matching Sparkle signing key and a GitHub login with release rights.

1. Select the notary profile via `NOTARY_KEYCHAIN_PROFILE` (default `lean-git`). If several signing identities are available, set `CODESIGN_IDENTITY` to the intended Developer ID Application identity. Never put credentials or the Sparkle private key in source control.
2. Run `make doctor`. It checks the Developer ID, notary profile and public half of the Sparkle Keychain entry named `LeanGit`. The app uses the checked-in public key. Do not generate a different signing key for later releases.
3. Increase `VERSION`, update `release/notes.md`, test and commit. Run `make release` from a clean tree. This tests the optimized app, stages it, signs Sparkle from the inside out and signs the app with hardened runtime and timestamps.
4. The script submits a ZIP to Apple, retains the receipt under `dist/v<version>`, staples the accepted ticket to the app, verifies Gatekeeper, creates the download ZIP, signs the Sparkle feed and checks the signed archive. Preserve the receipt. If Apple is still processing, rerun with the same version and commit. Reconcile any uncertain submission before retrying.
5. Run `make verify` for the staged and re-extracted apps. Run `make install` to copy the verified bundle into Applications. Quit Lean Git first. A previous installation is retained as a hidden rollback bundle.
6. Only after approval to publish, push the reviewed commit to the GitHub main branch and run `make publish`. This creates a draft GitHub release, downloads and verifies the draft assets and publishes it as latest. If interrupted, inspect the existing draft before taking further action. Recheck the public download and feed after publication.

The official bundle uses a signed feed at `https://github.com/mattivilola/lean-git/releases/latest/download/appcast.xml`. Each enclosure points to a specific release tag. Keep the latest release’s feed and ZIP together. Sparkle checks daily by default. Automatic downloads are optional. The first release establishes the feed. A full update installation can be proven only with a subsequent higher version.

Forks should replace the app identity, signing account, public key and all feed and publication URLs. The release tooling is configured for this project.

The notary upload uses the direct S3 endpoint. If the default profile differs from your existing Apple notary profile, export `NOTARY_KEYCHAIN_PROFILE` before running the release commands. After an interrupted upload, reconcile Apple's record and check the accepted archive SHA-256 against `submission.zip` before continuing.
