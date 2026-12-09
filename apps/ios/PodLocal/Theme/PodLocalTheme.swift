import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum PodLocalTheme {
    /// Adaptive brand accent: rich `#7C3AED` in Light Mode, bright WCAG-AA lavender `#A78BFA` in Dark Mode.
    static let primary: Color = {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.655, green: 0.545, blue: 0.980, alpha: 1.0) // #A78BFA
            }
            return UIColor(red: 0.486, green: 0.227, blue: 0.929, alpha: 1.0) // #7C3AED
        })
        #else
        Color(red: 0.486, green: 0.227, blue: 0.929)
        #endif
    }()

    /// Rich non-adaptive `#7C3AED` for white-foreground filled buttons, pills, and badges (AA contrast in both modes).
    static let primarySolid = Color(red: 0.486, green: 0.227, blue: 0.929) // #7C3AED

    static let secondary: Color = {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.376, green: 0.647, blue: 0.980, alpha: 1.0) // #60A5FA
            }
            return UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1.0) // #2563EB
        })
        #else
        Color(red: 0.145, green: 0.388, blue: 0.922)
        #endif
    }()

    static let bilingualBackground: Color = {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.655, green: 0.545, blue: 0.980, alpha: 0.16)
            }
            return UIColor(red: 0.486, green: 0.227, blue: 0.929, alpha: 0.09)
        })
        #else
        Color(red: 0.486, green: 0.227, blue: 0.929).opacity(0.09)
        #endif
    }()

    static let bilingualBorder: Color = {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.655, green: 0.545, blue: 0.980, alpha: 0.36)
            }
            return UIColor(red: 0.486, green: 0.227, blue: 0.929, alpha: 0.28)
        })
        #else
        Color(red: 0.486, green: 0.227, blue: 0.929).opacity(0.28)
        #endif
    }()

    static let timestampTint = primary
    static let accentGlow = primary.opacity(0.18)
    static let surfaceHighlight = primary.opacity(0.14)
    static let successTint = Color(red: 0.086, green: 0.639, blue: 0.290) // #16A34A
    static let warningTint = Color(red: 0.918, green: 0.565, blue: 0.055) // #EA900E
    static let subtleBorder = Color.primary.opacity(0.10)

    static let brandGradient = LinearGradient(
        colors: [
            Color(red: 0.427, green: 0.157, blue: 0.851),
            Color(red: 0.486, green: 0.227, blue: 0.929),
            Color(red: 0.145, green: 0.388, blue: 0.922)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func gradientForSeed(_ seed: String) -> LinearGradient {
        let hash = abs(seed.hashValue)
        let palettes: [[Color]] = [
            [Color(red: 0.23, green: 0.11, blue: 0.56), Color(red: 0.10, green: 0.07, blue: 0.20)],
            [Color(red: 0.06, green: 0.30, blue: 0.36), Color(red: 0.07, green: 0.09, blue: 0.15)],
            [Color(red: 0.36, green: 0.13, blue: 0.65), Color(red: 0.15, green: 0.39, blue: 0.92)],
            [Color(red: 0.12, green: 0.25, blue: 0.52), Color(red: 0.08, green: 0.12, blue: 0.24)]
        ]
        let chosen = palettes[hash % palettes.count]
        return LinearGradient(colors: chosen, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Maps configured skip intervals to valid Apple SF Symbols with graceful fallback.
    static func skipIconName(backward: Bool, seconds: Double) -> String {
        let prefix = backward ? "gobackward" : "goforward"
        let rounded = Int(seconds.rounded())
        let supported: Set<Int> = [5, 10, 15, 30, 45, 60, 75, 90]
        if supported.contains(rounded) {
            return "\(prefix).\(rounded)"
        }
        return prefix
    }

    static func formatSpeed(_ rate: Float) -> String {
        let rounded = (rate * 100).rounded() / 100
        if rounded.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.0f×", rounded)
        } else if (rounded * 10).truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.1f×", rounded)
        } else {
            return String(format: "%.2f×", rounded)
        }
    }
}

// MARK: - Haptics Helper

@MainActor
enum PodLocalHaptics {
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        #if canImport(UIKit)
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred()
        #endif
    }

    static func selection() {
        #if canImport(UIKit)
        let generator = UISelectionFeedbackGenerator()
        generator.prepare()
        generator.selectionChanged()
        #endif
    }

    static func success() {
        #if canImport(UIKit)
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.success)
        #endif
    }

    static func warning() {
        #if canImport(UIKit)
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.warning)
        #endif
    }
}

// MARK: - Reusable Visual Components

struct PodcastArtworkView: View {
    let urlString: String?
    let title: String
    let size: CGFloat
    var cornerRadius: CGFloat = 12

    private var remoteURL: URL? {
        guard let urlString,
              urlString.hasPrefix("http://") || urlString.hasPrefix("https://") else {
            return nil
        }
        return URL(string: urlString)
    }

    var body: some View {
        Group {
            if let remoteURL {
                AsyncImage(url: remoteURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        fallbackArt
                    }
                }
            } else {
                fallbackArt
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var fallbackArt: some View {
        ZStack {
            PodLocalTheme.gradientForSeed(title)
            VStack(spacing: size * 0.08) {
                HStack(alignment: .center, spacing: max(2, size * 0.045)) {
                    ForEach([0.28, 0.52, 0.72, 0.44, 0.28], id: \.self) { ratio in
                        Capsule()
                            .fill(Color.white.opacity(0.9))
                            .frame(width: max(2.5, size * 0.065), height: max(6, size * 0.42 * ratio))
                    }
                }
            }
        }
    }
}

struct TimestampBadge: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "play.fill")
                    .font(.system(size: 8, weight: .bold))
                Text(label)
                    .font(.caption.monospacedDigit().weight(.semibold))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(PodLocalTheme.timestampTint)
            .background(PodLocalTheme.bilingualBackground)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct PodLocalPillBadge: View {
    let text: String
    var systemImage: String? = nil
    var tint: Color = PodLocalTheme.primary
    var isFilled: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .foregroundStyle(isFilled ? .white : tint)
        .background(
            isFilled ? tint : tint.opacity(0.14),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .strokeBorder(isFilled ? Color.clear : tint.opacity(0.28), lineWidth: 0.75)
        )
    }
}

struct LiveWaveformIndicator: View {
    let isAnimating: Bool
    var color: Color = PodLocalTheme.primary
    var barWidth: CGFloat = 2.5
    var maxHeight: CGFloat = 12

    @State private var phase = false

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            bar(minRatio: 0.32, maxRatio: 0.85, duration: 0.42, delay: 0.0)
            bar(minRatio: 0.45, maxRatio: 1.00, duration: 0.36, delay: 0.14)
            bar(minRatio: 0.28, maxRatio: 0.78, duration: 0.48, delay: 0.08)
        }
        .frame(height: maxHeight)
        .onAppear {
            if isAnimating {
                phase = true
            }
        }
        .onChange(of: isAnimating) { _, active in
            phase = active
        }
    }

    private func bar(minRatio: CGFloat, maxRatio: CGFloat, duration: Double, delay: Double) -> some View {
        let heightRatio: CGFloat = isAnimating ? (phase ? maxRatio : minRatio) : minRatio
        return Capsule()
            .fill(color)
            .frame(width: barWidth, height: max(3, maxHeight * heightRatio))
            .animation(
                isAnimating
                    ? .easeInOut(duration: duration).repeatForever(autoreverses: true).delay(delay)
                    : .easeOut(duration: 0.2),
                value: phase
            )
    }
}
