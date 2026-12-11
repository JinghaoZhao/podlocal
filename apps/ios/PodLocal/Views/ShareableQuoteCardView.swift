import SwiftUI
import UIKit

/// Payload for rendering a shareable editorial podcast quote card.
struct QuoteCardPayload: Identifiable, Equatable {
    let id = UUID()
    let quote: String
    let translation: String?
    let speaker: String?
    let timestamp: String?
    let episodeTitle: String
    let podcastTitle: String
    let isUserClip: Bool
}

enum QuoteCardStyle: String, CaseIterable, Identifiable {
    case paper = "Paper"
    case midnight = "Midnight"

    var id: String { rawValue }
}

/// Editorial Acoustic Studio quote card designed for clean 3x PNG export.
struct QuoteCardCanvas: View {
    let payload: QuoteCardPayload
    let style: QuoteCardStyle
    let includeTranslation: Bool

    private var isDark: Bool { style == .midnight }
    private var bgTop: Color {
        isDark
            ? Color(red: 0.055, green: 0.059, blue: 0.078)
            : Color(red: 0.980, green: 0.976, blue: 0.965)
    }
    private var bgBottom: Color {
        isDark
            ? Color(red: 0.094, green: 0.102, blue: 0.133)
            : Color(red: 0.949, green: 0.941, blue: 0.922)
    }
    private var primaryText: Color {
        isDark ? Color(red: 0.961, green: 0.961, blue: 0.969) : Color(red: 0.067, green: 0.094, blue: 0.153)
    }
    private var secondaryText: Color {
        isDark ? Color(red: 0.631, green: 0.655, blue: 0.722) : Color(red: 0.322, green: 0.345, blue: 0.400)
    }
    private var accentColor: Color {
        if payload.isUserClip {
            return isDark
                ? Color(red: 0.961, green: 0.718, blue: 0.192)
                : Color(red: 0.706, green: 0.325, blue: 0.035)
        }
        return isDark
            ? Color(red: 0.620, green: 0.549, blue: 1.000)
            : Color(red: 0.357, green: 0.239, blue: 0.961)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                Capsule()
                    .fill(accentColor)
                    .frame(width: 24, height: 4)

                Text(payload.podcastTitle.isEmpty ? "Podcast Highlight" : payload.podcastTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if let ts = payload.timestamp, !ts.isEmpty {
                    Text(ts)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(accentColor.opacity(0.14), in: Capsule())
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("“\(payload.quote)”")
                    .font(.system(size: 19, weight: .semibold, design: .serif))
                    .foregroundStyle(primaryText)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)

                if includeTranslation, let tr = payload.translation, !tr.isEmpty {
                    Text(tr)
                        .font(.subheadline)
                        .foregroundStyle(secondaryText)
                        .lineSpacing(4)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(accentColor.opacity(isDark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                if let speaker = payload.speaker, !speaker.isEmpty {
                    Text("— \(speaker)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(primaryText.opacity(0.9))
                }
                Text(payload.episodeTitle)
                    .font(.caption)
                    .foregroundStyle(secondaryText)
                    .lineLimit(2)
            }

            Divider()
                .overlay(secondaryText.opacity(0.22))

            HStack(spacing: 6) {
                Image(systemName: "waveform")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(accentColor)
                Text("PodLocal")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(primaryText)
                Text("·")
                    .font(.caption)
                    .foregroundStyle(secondaryText)
                Text("podlocal.madvincent.app")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(secondaryText)
                Spacer()
            }
        }
        .padding(24)
        .frame(width: 360, alignment: .leading)
        .background(
            LinearGradient(colors: [bgTop, bgBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(secondaryText.opacity(0.16), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// Interactive preview & 1-tap PNG share sheet for any highlight or user clip.
struct ShareableQuoteCardSheet: View {
    let payload: QuoteCardPayload

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var style: QuoteCardStyle = .paper
    @State private var includeTranslation: Bool = true
    @State private var renderedImage: UIImage?
    @State private var copiedText: Bool = false

    private var hasTranslation: Bool {
        guard let tr = payload.translation else { return false }
        return !tr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var sharePlainText: String {
        var lines: [String] = ["“\(payload.quote)”"]
        if includeTranslation, let tr = payload.translation, !tr.isEmpty {
            lines.append(tr)
        }
        let attribution = [payload.speaker, payload.episodeTitle, payload.timestamp]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        if !attribution.isEmpty {
            lines.append("— \(attribution)")
        }
        lines.append("Curated with PodLocal (https://podlocal.madvincent.app)")
        return lines.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    QuoteCardCanvas(
                        payload: payload,
                        style: style,
                        includeTranslation: hasTranslation && includeTranslation
                    )
                    .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
                    .padding(.top, 8)

                    VStack(spacing: 12) {
                        Picker("Card Style", selection: $style) {
                            ForEach(QuoteCardStyle.allCases) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)

                        if hasTranslation {
                            Toggle("Include Translation", isOn: $includeTranslation)
                                .font(.subheadline)
                        }
                    }
                    .padding(.horizontal, 4)

                    HStack(spacing: 12) {
                        if let uiImage = renderedImage {
                            let transferable = Image(uiImage: uiImage)
                            ShareLink(
                                item: transferable,
                                preview: SharePreview(
                                    payload.episodeTitle,
                                    image: transferable
                                )
                            ) {
                                Label("Share Image Card", systemImage: "square.and.arrow.up")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(PodLocalTheme.primary)
                        }

                        Button {
                            UIPasteboard.general.string = sharePlainText
                            PodLocalHaptics.success()
                            PodLocalMotion.perform(PodLocalMotion.quick, reduceMotion: reduceMotion) {
                                copiedText = true
                            }
                        } label: {
                            Label(copiedText ? "Copied" : "Copy Quote", systemImage: copiedText ? "checkmark" : "doc.on.doc")
                                .font(.subheadline.weight(.semibold))
                                .contentTransition(.symbolEffect(.replace))
                                .padding(.vertical, 12)
                                .padding(.horizontal, 14)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(20)
            }
            .background(PodLocalTheme.canvasBackground)
            .navigationTitle("Share Highlight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                style = systemScheme == .dark ? .midnight : .paper
                renderSnapshot()
            }
            .onChange(of: style) { _, _ in renderSnapshot() }
            .onChange(of: includeTranslation) { _, _ in renderSnapshot() }
        }
    }

    @MainActor
    private func renderSnapshot() {
        let renderer = ImageRenderer(
            content: QuoteCardCanvas(
                payload: payload,
                style: style,
                includeTranslation: hasTranslation && includeTranslation
            )
            .padding(16)
            .background(style == .midnight ? Color.black : Color(red: 0.94, green: 0.93, blue: 0.91))
        )
        renderer.scale = 3.0
        renderedImage = renderer.uiImage
    }
}

/// High-delight, one-time, permanently dismissible open-source support card.
/// Never shown on launch — only revealed after the user completes a real export or synthesis.
enum PodLocalDelightTracker {
    static let valueMomentsKey = "podlocal.earnedValueMoments"
    static let dismissedStarKey = "podlocal.dismissedStarPrompt"

    static func recordValueMoment() {
        let current = UserDefaults.standard.integer(forKey: valueMomentsKey)
        UserDefaults.standard.set(current + 1, forKey: valueMomentsKey)
    }

    static var shouldShowGentleStarPrompt: Bool {
        UserDefaults.standard.integer(forKey: valueMomentsKey) >= 1
            && !UserDefaults.standard.bool(forKey: dismissedStarKey)
    }

    static func dismissPermanently() {
        UserDefaults.standard.set(true, forKey: dismissedStarKey)
    }
}

struct GentleStarPromptCard: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(PodLocalDelightTracker.valueMomentsKey) private var valueMoments: Int = 0
    @AppStorage(PodLocalDelightTracker.dismissedStarKey) private var dismissed: Bool = false

    var body: some View {
        if valueMoments >= 1 && !dismissed {
            HStack(spacing: 12) {
                Image(systemName: "star.circle.fill")
                    .font(.title2)
                    .foregroundStyle(PodLocalTheme.clipTint)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Enjoying PodLocal?")
                        .font(.subheadline.weight(.semibold))
                    Text("PodLocal is free & open source. A GitHub star helps more listeners find it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                VStack(spacing: 6) {
                    Button("Star") {
                        PodLocalHaptics.success()
                        PodLocalDelightTracker.dismissPermanently()
                        if let url = URL(string: "https://github.com/JinghaoZhao/podlocal") {
                            openURL(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(PodLocalTheme.primary)

                    Button("Dismiss") {
                        PodLocalMotion.perform(PodLocalMotion.quick, reduceMotion: reduceMotion) {
                            PodLocalDelightTracker.dismissPermanently()
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PodLocalTheme.Radius.card, style: .continuous)
                    .strokeBorder(PodLocalTheme.clipTint.opacity(0.28), lineWidth: 1)
            )
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }
}
