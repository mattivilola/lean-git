# Engineering measurements

Apple silicon, macOS 27.2.1, Swift 6.4 and Rust 1.98.1. Local development machine under variable load. These are engineering checks. Do not publish them as comparisons with other apps.

## Merge & Push · development build after 0.7.2 · 23 December 2026

Run `LEANGIT_BENCH_MERGE=1 LEANGIT_BENCH_GROUPS=10 swift test -c release --filter benchmarkMergeCheckout`. Use 90 groups for the larger test. Each group has 100 files sharing a 13 KiB blob. The source changes one existing file and adds 27. The test compares two destinations starting at the same commit, sparse first. An explicit hook directory selects the full checkout. The remote is a local bare repository. Timings cover confirmation through verified push and cleanup, excluding preview and fixture setup.

| Destination | Method | Prepare | Cleanup | Total |
|---|---|---:|---:|---:|
| 1,001 files | Sparse | 0.69 s | 0.63 s | 5.51 s |
| 1,001 files | Full | 53.06 s | 11.66 s | 68.44 s |
| 9,001 files | Sparse | 0.49 s | 0.42 s | 3.52 s |
| 9,001 files | Full | Timed out at 300 s | — | Incomplete |

One sample per cell under variable system load. The large run used the initial implementation alongside three integration tests, and stopped when the full checkout timed out. The smaller paired run used the final implementation in isolation. Both completed methods produced the same tree and left staged, unstaged and untracked work intact. These runs show local filesystem costs on this machine. They do not predict network latency or typical speedups.

## 0.7.0 · seven synthetic repositories · 23 December 2026

We ran the capture harness once per optimized development build, first 0.6.0 and then 0.7.0, on the same seven synthetic repositories with 335 commits each. Updates were off and the status bar was visible. A separate capture with an open menu was excluded. The app now reuses sidebar rows and waits for repository data before creating the split view on startup.

| Metric | 0.6.0 | 0.7.0 |
|---|---:|---:|
| Workspace initialization to first files | 587.5 ms | 563.4 ms |
| App footprint after one repository and screenshots | 75.2 MB | 74.7 MB |
| Scroll and display calls, median / p95 (75 calls) | 2.22 / 2.89 ms | 1.28 / 1.83 ms |
| Warm tab switches, median / p95 (30 switches) | 74.33 / 91.11 ms | 94.39 / 113.94 ms |
| Slowest warm switch | 91.93 ms | 254.26 ms |
| App footprint after switching among seven tabs | 79.3 MB | 79.8 MB |
| Quiet CPU over 30 seconds, percent of one core | 0.144% | 0.174% |

First files are sampled every 100 ms and exclude process startup. The 24 ms difference is smaller than the sampling interval. Memory and CPU cover only the app process, excluding Git. Footprint changed by at most 0.5 MB in this pair. Warm switches end when the correct cached table appears, before background revalidation. They took 20 ms longer at the median and warrant further profiling. A single pair under variable load cannot establish a general speedup or a sustained CPU change.

## 0.6.0 · seven synthetic repositories · 22 December 2026

One optimized development run of `make capture` with the same seven local repositories, 335 commits each. Updates were off and the status bar was visible. Launch starts at workspace initialization and excludes process startup. A warm switch ends at the correct cached table, before background revalidation. Memory and CPU describe the app process only. CPU is a percentage of one core.

```text
Workspace init to first files (100ms sampling): 694.4 ms
Single loaded repo after captures: 76.7 MB
Table scroll and display calls: n=75 median 0.67 p95 0.92 max 1.44 ms
Warm switches to correct populated table: n=30 median 52.88 p95 65.83 max 84.03 ms
Seven tabs after switches: 81.9 MB
30 second foreground quiet sample (app only): 0.059%
```

This sample reached the first file list earlier than the 0.5.0 sample. The seven-tab footprint was 10.0 MB higher and the warm-switch p95 was 1.69 ms longer. A prior 0.6.0 development run recorded 790.0 ms to the first files, 54.99 ms median warm switches, 66.60 ms p95 and 77.5 MB. Results vary with load. Use repeated launches for a startup comparison. The first file read now overlaps window setup, and the initial activation no longer requests a second repository refresh. Opening the inbox uses one Git reachability query and one destination check regardless of the number of branches.

## 0.5.0 · seven synthetic repositories

One optimized development run of `make capture` with 335 sample commits in each repository, updates off and the status bar on. Timing starts at workspace initialization and excludes process startup. A warm switch ends when the correct cached table appears, before background revalidation. Memory and CPU describe the app process only, excluding Git subprocesses. CPU is a percentage of one core. Load varies and a short quiet interval cannot predict battery life.

```text
Workspace init to first files (100ms sampling): 1377.8 ms
Single loaded repo after captures: 68.7 MB
Table scroll and display calls: n=75 median 1.47 p95 1.87 max 2.99 ms
Warm switches to correct populated table: n=30 median 56.04 p95 64.14 max 72.07 ms
Seven tabs after switches: 71.9 MB
30 second foreground quiet sample (app only): 0.072%
```

The previous 0.4.1 sample recorded a 65.27 ms median and 101.21 ms p95 switch, 73.5 MB after switching and 1159.0 ms to the first files. The 0.5.0 switch sample was faster and the launch sample was slower. These single runs cannot establish a change in startup performance. The process-budget test verifies a more direct improvement. Each tab overview now uses one Git process, down from two.

## 0.4.0 · seven synthetic repositories

Run `make capture` on macOS. This is one optimized development run on Apple silicon using the same 335-commit sample history in seven local repositories. Updates are off. The resource meter remains on during capture. These are app-process measurements. Git subprocesses are excluded from CPU and physical footprint.

| Measurement | Result |
|---|---:|
| Workspace initialization to first files, one launch, 100 ms polling | 1166.9 ms |
| App footprint after capturing the first repository | 72.4 MB |
| Synchronous scroll and display, 75 calls | 0.84 ms median, 1.08 ms p95 |
| Warm switches until the correct populated table appears, 30 samples | 58.18 ms median, 79.38 ms p95, 94.80 ms max |
| App physical footprint after switching among seven repositories | 73.9 MB |
| Quiet foreground interval, 30 seconds | 0.680% of one core |

When returning to an open repository, Lean Git shows the cached graph immediately and schedules a local check after 220 ms. The tab timing measures presentation, excluding completion of that check. The launch figure excludes process startup. A preceding 0.4.0 run with immediate refresh measured 132.00 ms median and 161.49 ms p95 for tab switching, 96.0 MB with seven tabs and 0.118% foreground CPU. These short runs vary with system load. They do not establish a general speedup, battery result or comparison with another client.

## Release preview · 0.2.0

The optimized 0.2.0 development bundle uses the release UI and Git engine, with Sparkle disabled. Run `make capture` on macOS to reproduce this workload. Seven local repositories share a synthetic history of 335 commits. The capture harness keeps the status bar sampling even if the demo window is covered.

| Metric | Last local run | Design target |
|---|---:|---:|
| Workspace initialization to first file list, one launch | 1606.7 ms | ≤ 1.5 s to usable graph on a large repository |
| Warm tab switches, 30 samples | 65.78 ms median, 93.36 ms p95, 98.03 ms max | ≤ 100 ms p95 |
| Synchronous scroll and display, 75 calls | 1.44 ms median, 2.03 ms p95, 3.42 ms max | ≤ 5 ms p95 main-thread frame work |
| Physical footprint after captures, one loaded checkout | 92.8 MB | < 100 MB settled |
| Physical footprint after seven tabs | 97.1 MB | < 200 MB settled |
| Quiet app with meter active, 30 seconds | 0.262% of one core | ≤ 0.1% background over five minutes |

**For the website** — “Lean Git used about 97 MB with seven sample repositories open in our local test.” Retain the workload and link to this page. Memory and CPU exclude separate Git processes. The launch figure excludes process startup and has 100 ms sampling resolution. Measure cold launches, a large public repository and sustained background use before making broader claims. We have no competitor or battery comparison.

The previous run with active meters, before delaying and caching the activity query, recorded 2,578 ms to first files, 118 ms median and 173 ms p95 switching, 69.7 MB after seven tabs and 0.558% CPU over 30 seconds. An earlier build without a status bar recorded 70 ms median and 95 ms p95 switching and 68.4 MB. Variable machine load and window visibility affect results. Single runs cannot establish the effect of a specific change.

## Swift vs Rust

Run `python3 Benchmarks/compare.py`. Each optimized program receives the same bytes and records offsets of NUL-delimited Git fields or newline-delimited diff rows in a reusable array. Five warmups, then 30 timed scans. The harness independently checks the number and sum of offsets for every sample. Input generation, reading stdin and checksum validation are outside the timed interval.

| Synthetic input | Swift median / p95 (ms) | Rust median / p95 (ms) |
|---|---:|---:|
| 200 history rows | 0.0174 / 0.0223 | 0.0092 / 0.0313 |
| 10,000 history rows | 0.4918 / 0.5203 | 0.4453 / 0.4633 |
| 100 KiB patch | 0.0391 / 0.0449 | 0.0401 / 0.0405 |
| 20 MiB patch | 7.9026 / 7.9846 | 8.1423 / 8.2526 |

The largest median advantage for Rust on these inputs was 0.047 ms. Retain Swift for now. This experiment measures indexing byte boundaries only. It cannot determine the speed of text shaping, full parsing, Git traversal or a Rust library integrated with Swift. Repeat on the real bottleneck when an app trace identifies one.

## Git reader

Run `./script/measure-reader.sh`. This compiles the GitCore sources with optimization, generates an isolated fixture with 335 commits, two worktrees and local branch refs, then takes 30 warm samples on the staging to master comparison. Times include Git subprocesses and parsing, exclude UI and network, and use tiny files. The snapshot loads 300 history rows. A repeat on this fixture with direct developer Git discovery and batched ref verification gave the following results.

| Operation | Median (ms) | p95 (ms) | Worst (ms) |
|---|---:|---:|---:|
| Snapshot | 38.771 | 112.061 | 139.909 |
| Comparison | 45.440 | 142.823 | 221.846 |
| File list | 8.659 | 75.104 | 78.913 |
| Patch | 8.637 | 14.134 | 14.431 |
| Graph lanes alone | 0.153 | 0.346 | 0.385 |

An earlier run with the system Git launcher and separate revision validation calls took 55 ms median for the snapshot and 95 ms for comparison. The first run after changing both took 58 ms and 101 ms respectively. Run-to-run variance is too high to attribute a precise improvement to either change. The small graph layout time makes it a low priority for a Rust rewrite.

These checks do not certify the full performance targets below. In particular, repeat with the public large history, wider graphs, large patches and direct frame, memory and energy instrumentation before claiming release performance.

## Local app smoke test

Optimized arm64 app, seven generated checkouts, 300 rows loaded, 1360 × 800 pt content, macOS 27.2.1. The capture command exercises actual app views with generated data. The in-app timing probe starts at workspace initialization, samples readiness every 100 ms and includes the initial file list. It omits process startup. Warm switches begin at selection and end when the correct populated table is present and the window has processed its pending display. This is a local UI proxy for responsiveness, not a GPU presentation timestamp. The scroll probe measures synchronous table scroll and display calls. Neither timing substitutes for a hitch trace in Instruments.

Before retaining the split view across switches, the seven-tab test recorded a median of 103.61 ms and p95 of 129.12 ms across 30 switches, missing the 100 ms target. The workspace reached its first file list in 915 ms in that run. Scroll calls took 1.13 ms p95 over 75 samples. The app footprint after switching was 72.1 MB. The ten-second quiet foreground sample was 0.020% of one core. These are small fixtures, a short settling interval and app-only resource readings. The five-minute background and full-scale release gates are still open.

After preserving the table across switches and replacing the custom NSString drawing code with reusable AppKit text fields, the full fixture sequence completed. A previous run had crashed while drawing diff text. The following measurements are from the fixed build immediately before adding the cobalt brand treatment.

| Probe | Result |
|---|---:|
| Workspace initialization to first file list, one sampled launch | 1,722.6 ms |
| App footprint after one loaded repository and captures | 66.5 MB |
| Table scroll and display, 75 calls, median / p95 | 1.06 / 1.46 ms |
| Seven warm tabs, 30 switches, median / p95 / max | 52.27 / 101.03 / 126.66 ms |
| App footprint after switching | 63.4 MB |
| Quiet foreground CPU, ten seconds | 0.109% |

Tab switching narrowly missed the 100 ms p95 target. The launch sample exceeded 1.5 s, and the short quiet sample exceeded 0.1%. Neither is equivalent to the full release protocol. Recheck under controlled load, profile startup and compare sustained idle use before making performance claims.
