import SwiftUI

enum PodLocalTheme {
    static let primary = Color(red: 0.486, green: 0.227, blue: 0.929) // #7C3AED
    static let secondary = Color(red: 0.145, green: 0.388, blue: 0.922) // #2563EB
    static let bilingualBackground = Color(red: 0.486, green: 0.227, blue: 0.929).opacity(0.09)
    static let bilingualBorder = Color(red: 0.486, green: 0.227, blue: 0.929).opacity(0.28)
    static let timestampTint = Color(red: 0.486, green: 0.227, blue: 0.929)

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
}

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
