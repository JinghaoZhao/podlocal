import SwiftUI

struct ResourcesVaultView: View {
    enum ResourceCategoryFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case book = "Books"
        case paper = "Papers"
        case tool = "Tools"
        case link = "Links"

        var id: String { rawValue }

        func matches(_ category: String) -> Bool {
            switch self {
            case .all: return true
            case .book: return category.lowercased() == "book"
            case .paper: return category.lowercased() == "paper"
            case .tool: return category.lowercased() == "tool"
            case .link: return !["book", "paper", "tool"].contains(category.lowercased())
            }
        }
    }

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedCategory: ResourceCategoryFilter = .all
    @State private var searchText = ""

    private var filteredEntries: [AppState.VaultResourceEntry] {
        let base = appState.allMentionedResources.filter { selectedCategory.matches($0.resource.category) }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter { entry in
            entry.resource.title.localizedCaseInsensitiveContains(q)
                || entry.resource.context.localizedCaseInsensitiveContains(q)
                || entry.episodeTitle.localizedCaseInsensitiveContains(q)
                || entry.podcastTitle.localizedCaseInsensitiveContains(q)
        }
    }

    private var obsidianExportFileURL: URL? {
        let all = filteredEntries
        guard !all.isEmpty else { return nil }
        let md = EpisodeExporter.exportResourcesVaultToObsidian(
            all.map { (episodeTitle: $0.episodeTitle, podcastTitle: $0.podcastTitle, resource: $0.resource) }
        )
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("podlocal-resources-vault.md")
        try? md.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ResourceCategoryFilter.allCases) { cat in
                            let selected = selectedCategory == cat
                            let count = appState.allMentionedResources.filter { cat.matches($0.resource.category) }.count
                            Button {
                                PodLocalHaptics.selection()
                                PodLocalMotion.perform(PodLocalMotion.quick, reduceMotion: reduceMotion) {
                                    selectedCategory = cat
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(cat.rawValue)
                                    if count > 0 {
                                        Text("\(count)")
                                            .font(.caption2.monospacedDigit().weight(.bold))
                                            .contentTransition(.numericText())
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(
                                                selected ? Color.white.opacity(0.22) : Color.secondary.opacity(0.14),
                                                in: Capsule()
                                            )
                                    }
                                }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(
                                    selected ? PodLocalTheme.primarySolid : PodLocalTheme.elevatedSurface,
                                    in: Capsule()
                                )
                                .foregroundStyle(selected ? .white : .primary)
                            }
                            .podLocalPressable(scale: 0.95)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                if filteredEntries.isEmpty {
                    ContentUnavailableView(
                        "No Mentioned Resources",
                        systemImage: "books.vertical",
                        description: Text("Books, papers, and tools mentioned across your podcast episodes appear here automatically.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(filteredEntries) { entry in
                                resourceCard(entry)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .padding(.bottom, 24)
                    }
                }
            }
            .background(PodLocalTheme.canvasBackground)
            .searchable(text: $searchText, prompt: "Search books, papers & tools…")
            .navigationTitle("Resources Vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let fileURL = obsidianExportFileURL {
                    ToolbarItem(placement: .topBarLeading) {
                        ShareLink(item: fileURL) {
                            HStack(spacing: 4) {
                                Image(systemName: "square.and.arrow.up")
                                Text("Export Markdown")
                            }
                            .font(.subheadline.weight(.medium))
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private func resourceCard(_ entry: AppState.VaultResourceEntry) -> some View {
        let res = entry.resource
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: res.iconName)
                        .font(.caption2.weight(.semibold))
                    Text(res.displayCategory)
                        .font(.caption2.weight(.bold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(PodLocalTheme.bilingualBackground, in: Capsule())
                .foregroundStyle(PodLocalTheme.primary)

                Spacer()

                if let ts = res.time, !ts.isEmpty {
                    TimestampBadge(label: ts) {
                        PodLocalHaptics.impact(.light)
                        Task {
                            if let detail = await appState.loadDetail(for: entry.episodeID) {
                                appState.playEpisode(detail, seekTo: res.start ?? TimeFormatting.parseTimestamp(ts))
                                dismiss()
                            }
                        }
                    }
                }
            }

            Text(res.title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)

            if !res.context.isEmpty {
                Text(res.context)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Text("\(entry.podcastTitle) · \(entry.episodeTitle)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)

                Spacer()

                if let rawURL = res.url, let url = URL(string: rawURL) {
                    Link(destination: url) {
                        HStack(spacing: 3) {
                            Text("Open")
                            Image(systemName: "arrow.up.right")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PodLocalTheme.primary)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PodLocalTheme.subtleBorder, lineWidth: 0.75)
        )
    }
}
