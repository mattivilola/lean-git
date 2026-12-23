# Lean Git · Lean CRT family

Lean Git uses a cobalt enclosure, dark navy screen and phosphor-blue branch glyph. The other family marks are Lean Term’s green terminal prompt, Lean Memo’s violet spoken note and Lean VS Code’s teal braces. Use the CRT for identity, with native macOS controls and typography for the workspace. Do not recolor diff additions, deletions or warning states to match the brand.

| Asset | Location |
|---|---|
| Original transparent ImageGen output | [source/lean-git-crt.png](source/lean-git-crt.png) |
| Outlined Helvetica Neue Bold lettering | [source/wordmark-outlines.json](source/wordmark-outlines.json) |
| Light and dark colors | [tokens.json](tokens.json) |
| macOS icon | [LeanGit.icns](crt-family/lean-git/LeanGit.icns) and [AppIcon.iconset](crt-family/lean-git/AppIcon.iconset) |
| App icon master | [1024 px PNG](crt-family/lean-git/app-icon-1024.png) |
| Wordmarks | [Light surface](crt-family/lean-git/wordmark-on-light.svg) and [dark surface](crt-family/lean-git/wordmark-on-dark.svg), plus transparent @2x PNGs |
| Web | [Logo](crt-family/lean-git/logo-mark.svg), [favicon](crt-family/lean-git/favicon.ico), [touch icon](crt-family/lean-git/apple-touch-icon.png) and size exports |
| App screenshots | [History](screenshots/history.png), [review inbox](screenshots/inbox.png), [branch review](screenshots/review.png), [file diff](screenshots/diff.png) and [staged changes](screenshots/changes.png) |

## Production notes

The original was generated on 22 December 2026 using the three sibling projects’ existing 512 px icons as visual references. The design brief preserved the straight-on rounded CRT enclosure, inset glass, illuminated upper-left rim and stepped pixel geometry. Lean Git adds three square nodes and one fork, with no text on the glass. The source is unchanged. The distribution artwork uses sRGB PNG frames with transparent margins.

The outlined lettering follows the Lean Term Core Text recipe at 32 points with −0.55 tracking. The mark is 64 units high and the baseline starts at (78, 44). The outlines are portable and no font file is bundled.

Run `python3 brand/marketing/export.py` from the project root to regenerate the checked-in sizes, self-contained SVGs, ICNS and SHA-256 manifest. This requires ImageMagick. An ordinary Swift build uses the checked-in ICNS only. The screenshots use local synthetic repositories and can be recreated with `./script/build_and_run.sh --capture`. Review captures before replacing any marketing screenshots.

Use [leangit.com](https://leangit.com) as the destination for X posts. Use only synthetic repository captures. The 0.7.1 gallery shows the tracking graph, review inbox, branch comparison and diff. The history example uses a synthetic branch seven commits behind its upstream. The 0.6.0 screenshots cover in-window staging and aligned conflict choices. The conflict example starts from an externally initiated merge.
