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

    /// Adaptive WCAG-AA amber tint for User Clips & demo/notice badges (`#B45309` light / `#FBBF24` dark).
    static let clipTint: Color = {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.984, green: 0.749, blue: 0.141, alpha: 1.0) // #FBBF24
            }
            return UIColor(red: 0.706, green: 0.325, blue: 0.035, alpha: 1.0) // #B45309
        })
        #else
        Color(red: 0.706, green: 0.325, blue: 0.035)
        #endif
    }()

    /// Adaptive WCAG-AA success tint (`#15803D` light / `#4ADE80` dark).
    static let adaptiveSuccess: Color = {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.290, green: 0.871, blue: 0.502, alpha: 1.0) // #4ADE80
            }
            return UIColor(red: 0.082, green: 0.502, blue: 0.239, alpha: 1.0) // #15803D
        })
        #else
        Color(red: 0.082, green: 0.502, blue: 0.239)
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
    static let successTint = Color(red: 0.086, green: 0.639, blue: 0.290) // #16A34A (solid white-text fill)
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

    static func formatFileSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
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

// MARK: - In-Memory Artwork Image Cache (Zero Scroll Flicker)

#if canImport(UIKit)
@MainActor
final class ArtworkImageCache {
    static let shared = ArtworkImageCache()

    private let cache = NSCache<NSString, UIImage>()
    private var inFlightTasks: [String: Task<UIImage?, Never>] = [:]

    private init() {
        cache.countLimit = 140
        cache.totalCostLimit = 45 * 1024 * 1024 // ~45 MB decoded artwork memory cap
    }

    func cachedImage(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func loadImage(from url: URL) async -> UIImage? {
        let key = url.absoluteString
        if let existing = cache.object(forKey: key as NSString) {
            return existing
        }

        if let running = inFlightTasks[key] {
            return await running.value
        }

        let task = Task<UIImage?, Never> {
            do {
                let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 20)
                let (data, response) = try await URLSession.shared.data(for: request)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    return nil
                }
                guard let image = UIImage(data: data) else { return nil }
                let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
                cache.setObject(image, forKey: key as NSString, cost: max(cost, data.count))
                return image
            } catch {
                return nil
            }
        }

        inFlightTasks[key] = task
        let result = await task.value
        inFlightTasks.removeValue(forKey: key)
        return result
    }
}
#endif

// MARK: - Reusable Visual Components

struct PodcastArtworkView: View {
    let urlString: String?
    let title: String
    let size: CGFloat
    var cornerRadius: CGFloat = 12

    #if canImport(UIKit)
    @State private var loadedImage: UIImage?
    @State private var loadedKey: String?
    #endif

    private var remoteURL: URL? {
        guard let urlString,
              urlString.hasPrefix("http://") || urlString.hasPrefix("https://") else {
            return nil
        }
        return URL(string: urlString)
    }

    var body: some View {
        Group {
            #if canImport(UIKit)
            if let remoteURL {
                let key = remoteURL.absoluteString
                if let cached = ArtworkImageCache.shared.cachedImage(for: key) {
                    Image(uiImage: cached)
                        .resizable()
                        .scaledToFill()
                } else if loadedKey == key, let loadedImage {
                    Image(uiImage: loadedImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    fallbackArt
                        .task(id: key) {
                            if let image = await ArtworkImageCache.shared.loadImage(from: remoteURL) {
                                loadedKey = key
                                loadedImage = image
                            }
                        }
                }
            } else {
                fallbackArt
            }
            #else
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
            #endif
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

struct EpisodeProgressBar: View {
    let progress: Double
    var height: CGFloat = 3

    private var clamped: Double {
        guard progress.isFinite else { return 0 }
        return min(max(progress, 0), 1)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.10))
                if clamped > 0 {
                    Capsule()
                        .fill(clamped >= 0.995 ? AnyShapeStyle(PodLocalTheme.adaptiveSuccess) : AnyShapeStyle(PodLocalTheme.brandGradient))
                        .frame(width: max(height, geo.size.width * clamped))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct DownloadProgressButton: View {
    let state: DownloadState
    let onStart: () -> Void
    let onCancel: () -> Void
    let onDelete: () -> Void

    var body: some View {
        switch state {
        case .notDownloaded:
            Button {
                PodLocalHaptics.impact(.light)
                onStart()
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Download for offline listening")

        case .downloading(let progress):
            let clamped = progress.isFinite ? min(max(progress, 0.05), 1.0) : 0.1
            Button {
                PodLocalHaptics.impact(.light)
                onCancel()
            } label: {
                ZStack {
                    Circle()
                        .stroke(PodLocalTheme.primary.opacity(0.22), lineWidth: 2.2)
                        .frame(width: 22, height: 22)
                    Circle()
                        .trim(from: 0, to: clamped)
                        .stroke(PodLocalTheme.primary, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 22, height: 22)
                        .animation(.linear(duration: 0.2), value: clamped)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(PodLocalTheme.primary)
                        .frame(width: 7, height: 7)
                }
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Downloading \(Int(clamped * 100)) percent. Tap to cancel.")

        case .downloaded(let fileSizeBytes):
            Menu {
                Text("Downloaded · \(PodLocalTheme.formatFileSize(fileSizeBytes))")
                Button(role: .destructive) {
                    PodLocalHaptics.warning()
                    onDelete()
                } label: {
                    Label("Remove Download", systemImage: "trash")
                }
            } label: {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(PodLocalTheme.adaptiveSuccess)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Downloaded for offline playback. Tap for options.")

        case .failed(let message):
            Button {
                PodLocalHaptics.impact(.light)
                onStart()
            } label: {
                Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(PodLocalTheme.warningTint)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Download failed: \(message). Tap to retry.")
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
