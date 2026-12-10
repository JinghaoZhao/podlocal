import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum PodLocalTheme {
    enum Radius {
        static let heroArtwork: CGFloat = 22
        static let sheetCard: CGFloat = 18
        static let card: CGFloat = 15
        static let nested: CGFloat = 10
    }

    // MARK: - Acoustic Editorial Studio Surfaces

    /// Warm editorial canvas in Light Mode (`#FAF9F6`), deep acoustic studio in Dark Mode (`#0E0F14`).
    static let canvasBackground: Color = {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.055, green: 0.059, blue: 0.078, alpha: 1.0) // #0E0F14
            }
            return UIColor(red: 0.980, green: 0.976, blue: 0.965, alpha: 1.0) // #FAF9F6
        })
        #else
        Color(red: 0.980, green: 0.976, blue: 0.965)
        #endif
    }()

    /// Crisp elevated card surface (`#FFFFFF` light / `#181A22` dark).
    static let cardSurface: Color = {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.094, green: 0.102, blue: 0.133, alpha: 1.0) // #181A22
            }
            return UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 1.0) // #FFFFFF
        })
        #else
        Color.white
        #endif
    }()

    /// Secondary pill/well surface (`#F2F0EB` light / `#232632` dark).
    static let elevatedSurface: Color = {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.137, green: 0.149, blue: 0.196, alpha: 1.0) // #232632
            }
            return UIColor(red: 0.949, green: 0.941, blue: 0.922, alpha: 1.0) // #F2F0EB
        })
        #else
        Color(red: 0.949, green: 0.941, blue: 0.922)
        #endif
    }()

    // MARK: - Brand & Semantic Accents

    /// "Acoustic Iris" — AI actions, active playback & synced cursor (`#5B3DF5` light / `#9E8CFF` dark, WCAG AA+).
    static let primary: Color = {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.620, green: 0.549, blue: 1.000, alpha: 1.0) // #9E8CFF
            }
            return UIColor(red: 0.357, green: 0.239, blue: 0.961, alpha: 1.0) // #5B3DF5
        })
        #else
        Color(red: 0.357, green: 0.239, blue: 0.961)
        #endif
    }()

    /// Rich non-adaptive `#5B3DF5` for white-foreground filled buttons, active pills, and Play controls.
    static let primarySolid = Color(red: 0.357, green: 0.239, blue: 0.961) // #5B3DF5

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

    /// "Warm Brass" — Human Clips, Bookmarks, #1 Chart Rank, and Sponsor ticks (`#B45309` light / `#F5B731` dark).
    static let clipTint: Color = {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.961, green: 0.718, blue: 0.192, alpha: 1.0) // #F5B731
            }
            return UIColor(red: 0.706, green: 0.325, blue: 0.035, alpha: 1.0) // #B45309
        })
        #else
        Color(red: 0.706, green: 0.325, blue: 0.035)
        #endif
    }()

    /// Adaptive WCAG-AA Emerald tint for Offline Ready & Completed states (`#15803D` light / `#4ADE80` dark).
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
                return UIColor(red: 0.620, green: 0.549, blue: 1.000, alpha: 0.13)
            }
            return UIColor(red: 0.357, green: 0.239, blue: 0.961, alpha: 0.07)
        })
        #else
        Color(red: 0.357, green: 0.239, blue: 0.961).opacity(0.07)
        #endif
    }()

    static let bilingualBorder: Color = {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.620, green: 0.549, blue: 1.000, alpha: 0.30)
            }
            return UIColor(red: 0.357, green: 0.239, blue: 0.961, alpha: 0.20)
        })
        #else
        Color(red: 0.357, green: 0.239, blue: 0.961).opacity(0.20)
        #endif
    }()

    static let subtleBorder: Color = {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor.white.withAlphaComponent(0.08)
            }
            return UIColor.black.withAlphaComponent(0.07)
        })
        #else
        Color.primary.opacity(0.08)
        #endif
    }()

    static let timestampTint = primary
    static let accentGlow = primary.opacity(0.16)
    static let surfaceHighlight = primary.opacity(0.12)
    static let successTint = Color(red: 0.086, green: 0.639, blue: 0.290) // #16A34A (solid white-text fill)
    static let warningTint = Color(red: 0.918, green: 0.565, blue: 0.055) // #EA900E

    /// Disciplined 2-stop Acoustic Iris gradient (`#6649F7` → `#4A32D4`).
    static let brandGradient = LinearGradient(
        colors: [
            Color(red: 0.400, green: 0.286, blue: 0.969), // #6649F7
            Color(red: 0.290, green: 0.196, blue: 0.831)  // #4A32D4
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func gradientForSeed(_ seed: String) -> LinearGradient {
        let hash = abs(seed.hashValue)
        let palettes: [[Color]] = [
            [Color(red: 0.25, green: 0.15, blue: 0.58), Color(red: 0.10, green: 0.08, blue: 0.22)],
            [Color(red: 0.08, green: 0.29, blue: 0.36), Color(red: 0.07, green: 0.09, blue: 0.16)],
            [Color(red: 0.38, green: 0.24, blue: 0.78), Color(red: 0.20, green: 0.15, blue: 0.48)],
            [Color(red: 0.14, green: 0.24, blue: 0.48), Color(red: 0.08, green: 0.11, blue: 0.22)]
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
            .podLocalPressable(scale: 0.92)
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
                        .podLocalAnimation(PodLocalMotion.quick, value: clamped)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(PodLocalTheme.primary)
                        .frame(width: 7, height: 7)
                }
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
            }
            .podLocalPressable(scale: 0.92)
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
            .podLocalPressable(scale: 0.92)
            .accessibilityLabel("Download failed: \(message). Tap to retry.")
        }
    }
}

struct TimestampBadge: View {
    let label: String
    var isActive: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            PodLocalHaptics.impact(.light)
            action()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isActive ? "waveform" : "play.fill")
                    .font(.system(size: 8.5, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                Text(label)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .foregroundStyle(isActive ? .white : PodLocalTheme.timestampTint)
            .background(isActive ? PodLocalTheme.primarySolid : PodLocalTheme.bilingualBackground, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(isActive ? Color.clear : PodLocalTheme.bilingualBorder, lineWidth: 0.75)
            )
        }
        .podLocalPressable(scale: 0.95)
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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = false

    private var shouldAnimate: Bool {
        isAnimating && !reduceMotion
    }

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            bar(staticRatio: 0.45, minRatio: 0.32, maxRatio: 0.85, duration: 0.42, delay: 0.0)
            bar(staticRatio: 0.85, minRatio: 0.45, maxRatio: 1.00, duration: 0.36, delay: 0.14)
            bar(staticRatio: 0.60, minRatio: 0.28, maxRatio: 0.78, duration: 0.48, delay: 0.08)
        }
        .frame(height: maxHeight)
        .onAppear {
            phase = shouldAnimate
        }
        .onChange(of: isAnimating) { _, _ in
            phase = shouldAnimate
        }
        .onChange(of: reduceMotion) { _, _ in
            phase = shouldAnimate
        }
    }

    private func bar(staticRatio: CGFloat, minRatio: CGFloat, maxRatio: CGFloat, duration: Double, delay: Double) -> some View {
        let heightRatio: CGFloat
        if reduceMotion {
            heightRatio = isAnimating ? staticRatio : minRatio
        } else {
            heightRatio = shouldAnimate ? (phase ? maxRatio : minRatio) : minRatio
        }
        return Capsule()
            .fill(color)
            .frame(width: barWidth, height: max(3, maxHeight * heightRatio))
            .animation(
                shouldAnimate
                    ? PodLocalMotion.waveform(duration: duration, delay: delay)
                    : PodLocalMotion.reducedFade,
                value: phase
            )
    }
}
