#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swiftc -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$scratch/modules}" \
  PodLocalShared/Models/PodLocalModels.swift PodLocalShared/Services/PodLocalAPIClient.swift \
  PodLocal/Services/{Transcript,NotionBlocks,AISynthesisService,AudioTranscriptionService,AskAIService,LocalLibraryStore,EpisodeExporter,ExportIntegrationsService}.swift \
  Tests/ServiceTests.swift -o "$scratch/test-services"
"$scratch/test-services"
