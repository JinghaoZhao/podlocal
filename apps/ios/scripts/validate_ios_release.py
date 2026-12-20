#!/usr/bin/env python3
"""Static release gates for PodLocal iOS (mirrors GoRead release checks)."""
from __future__ import annotations

import plistlib
import subprocess
from pathlib import Path

IOS_ROOT = Path(__file__).resolve().parent.parent
EXPECTED_GROUP = ["group.madvincent.ai.podlocal.shared"]


def main() -> None:
    # 1. Verify Xcode project & shared schemes
    pbx = IOS_ROOT / "PodLocal.xcodeproj" / "project.pbxproj"
    assert pbx.is_file(), "Missing PodLocal.xcodeproj/project.pbxproj"
    pbx_text = pbx.read_text(encoding="utf-8")
    assert "DEVELOPMENT_TEAM = P7WLRKTBY3;" in pbx_text
    assert "madvincent.ai.podlocal" in pbx_text
    assert "madvincent.ai.podlocal.shareextension" in pbx_text
    assert "CODE_SIGN_STYLE = Automatic;" in pbx_text
    assert "MARKETING_VERSION = 1.6;" in pbx_text, "Expected MARKETING_VERSION = 1.6"
    assert "CURRENT_PROJECT_VERSION = 10;" in pbx_text, "Expected CURRENT_PROJECT_VERSION = 10"
    assert "SUPPORTS_MACCATALYST = YES;" in pbx_text, "Expected SUPPORTS_MACCATALYST = YES"
    assert (IOS_ROOT / "PodLocal/PodLocalMac.entitlements").is_file(), "Missing PodLocalMac.entitlements"
    for required_swift in [
        "PodLocalMotion.swift",
        "EpisodeDownloadManager.swift",
        "OPMLImportService.swift",
        "NowPlayingSheet.swift",
        "AudiobookshelfClient.swift",
        "PermanentArchiveService.swift",
        "MorningBriefingView.swift",
        "ResourcesVaultView.swift",
        "VoiceAskService.swift",
        "AudioTranscriptionService.swift",
        "ExportIntegrationsService.swift",
        "PodLocalAppIntents.swift",
    ]:
        assert required_swift in pbx_text, f"Missing {required_swift} in pbxproj"

    # 1b. Verify zero deprecated 2025 model slugs in PodLocalModels.swift
    models_text = (IOS_ROOT / "PodLocalShared/Models/PodLocalModels.swift").read_text(encoding="utf-8")
    deprecated_slugs = [
        "gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.0-flash",
        "gpt-4o-mini", '"gpt-4o"', "gpt-5", "gpt-4.1",
        "gpt-4o-mini-transcribe", "whisper-1",
        "claude-3-5-haiku-latest", "claude-3-5-sonnet-latest", "claude-sonnet-4-20250514",
    ]
    for slug in deprecated_slugs:
        assert slug not in models_text, f"Deprecated 2025 model slug found in PodLocalModels.swift: {slug}"
    assert '"anthropic"' not in models_text.lower() and "claude-" not in models_text.lower(), (
        "Anthropic / Claude model support must remain removed from PodLocalModels.swift"
    )

    # 2. Verify App Group entitlements parity across Debug/Release + Main/Extension
    for rel in [
        "PodLocal/PodLocal.entitlements",
        "PodLocal/PodLocalRelease.entitlements",
        "PodLocalShareExtension/PodLocalShareExtension.entitlements",
        "PodLocalShareExtension/PodLocalShareExtensionRelease.entitlements",
    ]:
        data = plistlib.loads((IOS_ROOT / rel).read_bytes())
        assert data.get("com.apple.security.application-groups") == EXPECTED_GROUP, f"App Group mismatch in {rel}"

    # 3. Verify Info.plist TestFlight compliance keys
    info = plistlib.loads((IOS_ROOT / "Configuration/PodLocal-Info.plist").read_bytes())
    assert info.get("ITSAppUsesNonExemptEncryption") is False, "Missing ITSAppUsesNonExemptEncryption = false"
    assert "audio" in info.get("UIBackgroundModes", []), "Missing background audio mode"
    assert info.get("NSAppTransportSecurity", {}).get("NSAllowsLocalNetworking") is True, "Missing NSAllowsLocalNetworking"
    assert info.get("NSLocalNetworkUsageDescription"), "Missing NSLocalNetworkUsageDescription"
    assert info.get("NSMicrophoneUsageDescription"), "Missing NSMicrophoneUsageDescription"
    assert info.get("NSSpeechRecognitionUsageDescription"), "Missing NSSpeechRecognitionUsageDescription"

    # 4. Verify ExportOptions-TestFlight.plist
    exp = plistlib.loads((IOS_ROOT / "ExportOptions-TestFlight.plist").read_bytes())
    assert exp.get("method") == "app-store-connect"
    assert exp.get("teamID") == "P7WLRKTBY3"
    assert exp.get("signingStyle") == "automatic"

    # 5. Verify 1024x1024 opaque AppIcon (zero alpha transparency!)
    icon = IOS_ROOT / "PodLocal/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
    assert icon.is_file(), "Missing AppIcon.png"
    out = subprocess.check_output(["sips", "-g", "pixelWidth", "-g", "pixelHeight", "-g", "hasAlpha", str(icon)], text=True)
    assert "pixelWidth: 1024" in out, out
    assert "pixelHeight: 1024" in out, out
    assert "hasAlpha: no" in out, f"AppIcon must have zero alpha transparency: {out}"

    # 6. Verify bundled demo assets exist
    for fname in ["episodes.json", "demo-apple-silicon-local-podwise.json", "demo-mlx-edge-agents-zh.json"]:
        assert (IOS_ROOT / "PodLocal/Resources/DemoData" / fname).is_file(), f"Missing demo asset {fname}"

    print("PodLocal iOS static release gates PASSED!")


if __name__ == "__main__":
    main()
