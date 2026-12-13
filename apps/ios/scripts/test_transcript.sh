#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swiftc -O -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$scratch/modules}" \
  PodLocalShared/Models/PodLocalModels.swift PodLocal/Services/{Transcript,NotionBlocks,AISynthesisService}.swift \
  Tests/TranscriptTests.swift Tests/SynthesisFixtures.swift -o "$scratch/test-transcript"
"$scratch/test-transcript"
