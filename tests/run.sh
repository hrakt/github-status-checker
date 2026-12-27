#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc Sources/PullRequest.swift Sources/GitHubResponse.swift tests/main.swift -o build/tests
./build/tests
