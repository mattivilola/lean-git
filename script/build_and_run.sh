#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-run}
bundle="$PWD/dist/Lean Git.app"
exe="$bundle/Contents/MacOS/LeanGit"
if [[ "$mode" == --package ]]; then
    binary="$PWD/.build/release/LeanGit"
else
    swift build -c release --product LeanGit
    binary="$(swift build -c release --show-bin-path)/LeanGit"
fi
if [[ "$mode" != --capture && "$mode" != --build && "$mode" != --package ]]; then
    for pid in $(pgrep -x LeanGit || true); do
        if [[ "$(ps -p "$pid" -o comm=)" == "$exe" ]]; then kill -TERM "$pid"; fi
    done
fi
python3 script/package.py "$binary"
case "$mode" in
    --package|--build) exit 0 ;;
    --capture)
        fixtures="$(python3 script/fixtures.py)"
        output="$(mktemp -d "$PWD/.build/captures-XXXXXX")"
        echo "Saving verification files in $output"
        mkdir -p "$output"
        /usr/bin/open -n -W --env "LEANGIT_FIXTURES=$fixtures" --env "LEANGIT_CAPTURE=$output" "$bundle"
        test -s "$output/measurements.txt"
        for screen in history review diff; do test -s "$output/$screen.png"; done
        exit 0 ;;
    --demo) /usr/bin/open -n --env "LEANGIT_FIXTURES=$(python3 script/fixtures.py)" "$bundle"; exit 0 ;;
    --debug) exec lldb -- "$exe" ;;
    run|--verify|--logs|--telemetry) /usr/bin/open -n "$bundle" ;;
    *) echo "Use run, --build, --package, --demo, --capture, --debug, --verify, --logs or --telemetry"; exit 2 ;;
esac
case "$mode" in
    --verify) sleep 1; pgrep -x LeanGit ;;
    --logs) /usr/bin/log stream --style compact --predicate 'process == "LeanGit"' ;;
    --telemetry) /usr/bin/log stream --style compact --predicate 'subsystem == "com.iloapps.LeanGit.dev"' ;;
esac
