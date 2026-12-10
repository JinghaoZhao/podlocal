import SwiftUI

struct MorningBriefingView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if appState.isGeneratingBriefing && appState.morningBriefing == nil {
                        loadingCard
                    } else if let digest = appState.morningBriefing {
                        headlineHeroCard(digest)

                        if !digest.mustListen.isEmpty {
                            mustListenSection(digest.mustListen)
                        }

                        if !digest.crossShowThemes.isEmpty {
                            themesSection(digest.crossShowThemes)
                        }

                        if !digest.skipOrSkim.isEmpty {
                            skimListSection(digest.skipOrSkim)
                        }
                    } else {
                        ContentUnavailableView(
                            "Your Morning Briefing",
                            systemImage: "sun.max.fill",
                            description: Text("Generate a 2-minute digest of your newest episodes, cross-show themes, and what to listen to first.")
                        )
                        .padding(.top, 28)

                        Button {
                            Task { await appState.refreshMorningBriefing() }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                Text("Generate Briefing Now")
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(PodLocalTheme.primarySolid)
                    }
                }
                .padding(16)
                .padding(.bottom, 24)
            }
            .background(PodLocalTheme.canvasBackground)
            .navigationTitle("Morning Briefing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        PodLocalHaptics.impact(.light)
                        Task { await appState.refreshMorningBriefing() }
                    } label: {
                        if appState.isGeneratingBriefing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(appState.isGeneratingBriefing)
                    .accessibilityLabel("Refresh Briefing")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task {
                if appState.morningBriefing == nil {
                    await appState.refreshMorningBriefing()
                }
            }
        }
    }

    private var loadingCard: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
                .tint(PodLocalTheme.primary)
            Text("Curating your daily podcast briefing…")
                .font(.subheadline.weight(.semibold))
            Text("Synthesizing must-listen picks and shared themes across your subscriptions and library.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .podLocalPulse(isActive: appState.isGeneratingBriefing)
    }

    private func headlineHeroCard(_ digest: MorningBriefingDigest) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sun.max.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(PodLocalTheme.brandGradient, in: Circle())

                VStack(alignment: .leading, spacing: 1) {
                    Text("DAILY PODCAST BRIEFING")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(PodLocalTheme.primary)
                    Text(digest.generatedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if appState.isGeneratingBriefing {
                    ProgressView()
                        .controlSize(.mini)
                }
            }

            Text(digest.headline)
                .font(.title3.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)

            if let first = digest.mustListen.first {
                Button {
                    PodLocalHaptics.impact(.medium)
                    appState.playBriefingPick(first)
                    dismiss()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                        Text("Play Top Pick")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(PodLocalTheme.primarySolid, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .podLocalPressable(scale: 0.97)
            }
        }
        .padding(16)
        .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(PodLocalTheme.primary.opacity(0.18), lineWidth: 1)
        )
    }

    private func mustListenSection(_ picks: [BriefingPick]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Must-Listen Picks")
                .font(.headline)

            ForEach(Array(picks.enumerated()), id: \.element.id) { idx, pick in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(idx + 1)")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(PodLocalTheme.primarySolid, in: Circle())

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(pick.podcastTitle)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(PodLocalTheme.primary)
                                    .lineLimit(1)
                                if let dur = pick.durationFormatted, !dur.isEmpty {
                                    Text("· \(dur)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text(pick.title)
                                .font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(pick.reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
                            PodLocalHaptics.impact(.light)
                            appState.playBriefingPick(pick)
                            dismiss()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "play.fill")
                                    .font(.caption2)
                                Text("Play Now")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(PodLocalTheme.primarySolid, in: Capsule())
                        }
                        .podLocalPressable(scale: 0.95)

                        Button {
                            PodLocalHaptics.impact(.light)
                            queuePick(pick)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "text.insert")
                                    .font(.caption2)
                                Text("Play Next")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PodLocalTheme.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(PodLocalTheme.bilingualBackground, in: Capsule())
                        }
                        .podLocalPressable(scale: 0.95)

                        Spacer()
                    }
                }
                .padding(14)
                .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private func themesSection(_ themes: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Cross-Show Themes")
                .font(.headline)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(themes, id: \.self) { theme in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.caption)
                            .foregroundStyle(PodLocalTheme.primary)
                            .padding(.top, 2)
                        Text(theme)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func skimListSection(_ items: [BriefingPick]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Quick Skim / Save for Later")
                .font(.headline)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(items) { pick in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "forward.end.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(pick.podcastTitle) · \(pick.title)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            if !pick.reason.isEmpty {
                                Text(pick.reason)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PodLocalTheme.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func queuePick(_ pick: BriefingPick) {
        if let detail = appState.episodeDetails[pick.episodeID] {
            appState.playNext(detail)
        } else if let inboxEp = appState.inboxEpisodes.first(where: { $0.id == pick.episodeID }) {
            appState.playNext(inboxEp)
        } else {
            appState.showBanner("Open the show in Discover to add to Up Next.")
        }
    }
}
