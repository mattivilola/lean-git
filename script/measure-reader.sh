#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/reader
swiftc -O -module-cache-path .build/ModuleCache -emit-module -emit-library -module-name GitCore Sources/GitCore/*.swift -o .build/reader/libGitCore.dylib
swiftc -parse-as-library -O -module-cache-path .build/ModuleCache -I .build/reader -L .build/reader -lGitCore Benchmarks/reader.swift -o .build/reader/measure
tabs="$(python3 script/fixtures.py)"
.build/reader/measure "${tabs%%:*}"
