import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppState.self) private var appState

    @State private var activeProviderID: String = SharedConfigStore.shared.aiProviderID
    @State private var editingPreset: AIProviderPreset?

    @State private var targetLanguage: String = SharedConfigStore.shared.targetLanguage
    @State private var defaultSpeed: Float = SharedConfigStore.shared.defaultPlaybackRate
    @State private var skipBackSec: Double = SharedConfigStore.shared.skipBackwardSeconds
    @State private var skipForwardSec: Double = SharedConfigStore.shared.skipForwardSeconds

    @State private var serverURL: String = SharedConfigStore.shared.serverURL
    @State private var serverToken: String = SharedConfigStore.shared.serverToken
    @State private var isTestingServer = false
    @State private var serverTestResult: String?
    @State private var serverTestOK = false
    @State private var copiedCLIHint = false

    private let speedOptions: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5]
    private let skipBackOptions: [Double] = [10, 15, 30]
    private let skipForwardOptions: [Double] = [15, 30, 45]

    private var activePreset: AIProviderPreset {
        AIProviderPreset.preset(for: activeProviderID)
    }

    private var isActiveAIReady: Bool {
        _ = appState.settingsVersion
        return SharedConfigStore.shared.isProviderReady(activeProviderID)
    }

    var body: some View {
        NavigationStack {
            List {
                // 1. Top Status Hero Card
                Section {
                    statusHeroCard
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                        .listRowBackground(Color.clear)
                }

                // 2. Visual AI Provider Cards grouped by AIProviderCategory
                ForEach(AIProviderCategory.allCases) { category in
                    let providers = AIProviderPreset.all.filter { $0.category == category }
                    Section {
                        ForEach(providers) { preset in
                            Button {
                                editingPreset = preset
                            } label: {
                                AIProviderRowCard(
                                    preset: preset,
                                    isActive: preset.id == activeProviderID,
                                    isReady: SharedConfigStore.shared.isProviderReady(preset.id),
                                    configuredModel: SharedConfigStore.shared.customModel(for: preset.id)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text(category.rawValue)
                    } footer: {
                        if category == .freeTier {
                            Text("Tap any provider to paste an API key, pick a model, and run a live connection test. Google Gemini & Groq both offer generous free tiers.")
                        }
                    }
                }

                // 3. Playback Preferences
                Section("Playback Preferences") {
                    Picker("Default Playback Speed", selection: $defaultSpeed) {
                        ForEach(speedOptions, id: \.self) { rate in
                            Text(String(format: "%.2g×", rate)).tag(rate)
                        }
                    }
                    .onChange(of: defaultSpeed) { _, newRate in
                        SharedConfigStore.shared.defaultPlaybackRate = newRate
                        appState.player.setPlaybackRate(newRate)
                        appState.notifySettingsChanged()
                    }

                    Picker("Skip Back", selection: $skipBackSec) {
                        ForEach(skipBackOptions, id: \.self) { sec in
                            Text("\(Int(sec)) seconds").tag(sec)
                        }
                    }
                    .onChange(of: skipBackSec) { _, val in
                        SharedConfigStore.shared.skipBackwardSeconds = val
                        appState.notifySettingsChanged()
                    }

                    Picker("Skip Forward", selection: $skipForwardSec) {
                        ForEach(skipForwardOptions, id: \.self) { sec in
                            Text("\(Int(sec)) seconds").tag(sec)
                        }
                    }
                    .onChange(of: skipForwardSec) { _, val in
                        SharedConfigStore.shared.skipForwardSeconds = val
                        appState.notifySettingsChanged()
                    }
                }

                // 4. Reading & Bilingual Translation
                Section {
                    Picker("Target Translation Language", selection: $targetLanguage) {
                        ForEach(TargetLanguageOption.all) { opt in
                            Text("\(opt.nativeLabel) (\(opt.label))").tag(opt.code)
                        }
                    }
                    .onChange(of: targetLanguage) { _, val in
                        SharedConfigStore.shared.targetLanguage = val
                        appState.notifySettingsChanged()
                    }
                } header: {
                    Text("Reading & Bilingual Notes")
                } footer: {
                    Text("Used when generating standalone Podwise AI notes on iPhone. Choose \"Original Only\" to skip bilingual translation.")
                }

                // 5. Self-Hosted Mac / NAS / Docker Server (Optional)
                Section {
                    TextField("http://192.168.1.10:8765 or Tailscale URL", text: $serverURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    if Self.isLocalhostURL(serverURL) {
                        Label(
                            "On iPhone, localhost points to the phone itself. Use your Mac/NAS LAN IP (e.g. http://192.168.1.10:8765) or Tailscale IP.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }

                    SecureField("Optional Bearer Token (Keychain)", text: $serverToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    HStack {
                        Button {
                            saveAndTestServer()
                        } label: {
                            HStack(spacing: 8) {
                                if isTestingServer {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "antenna.radiowaves.left.and.right")
                                }
                                Text("Test Server Connection")
                                    .fontWeight(.semibold)
                            }
                        }
                        .disabled(isTestingServer || serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Spacer()

                        if !serverURL.isEmpty {
                            Button("Disconnect", role: .destructive) {
                                serverURL = ""
                                serverToken = ""
                                SharedConfigStore.shared.serverURL = ""
                                SharedConfigStore.shared.serverToken = ""
                                serverTestResult = nil
                                appState.notifySettingsChanged()
                                Task { await appState.syncWithServer() }
                            }
                            .font(.footnote)
                        }
                    }

                    if let serverTestResult {
                        Label(
                            serverTestResult,
                            systemImage: serverTestOK ? "checkmark.circle.fill" : "xmark.octagon.fill"
                        )
                        .font(.footnote)
                        .foregroundStyle(serverTestOK ? .green : .red)
                    }

                    Button {
                        UIPasteboard.general.string = "podlocal ui --host 0.0.0.0 --port 8765"
                        copiedCLIHint = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copiedCLIHint = false
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Start Server on Mac / NAS / Docker")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text("podlocal ui --host 0.0.0.0 --port 8765")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.primary)
                            }
                            Spacer()
                            Image(systemName: copiedCLIHint ? "checkmark" : "doc.on.doc")
                                .font(.caption)
                                .foregroundStyle(copiedCLIHint ? .green : PodLocalTheme.primary)
                        }
                    }
                    .buttonStyle(.plain)
                } header: {
                    Text("Self-Hosted PodLocal Server (Optional)")
                } footer: {
                    Text("Connect over Wi-Fi LAN or Tailscale to sync your full library, stream local audio, and run 75× RT Apple Silicon MLX transcription.")
                }

                // 6. About & Open Source
                Section("About PodLocal") {
                    if let repoURL = URL(string: "https://github.com/JinghaoZhao/podlocal") {
                        Link(destination: repoURL) {
                            Label("Open-Source on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                    }
                    if let demoURL = URL(string: "https://zhaojinghao.com/podlocal/") {
                        Link(destination: demoURL) {
                            Label("Live Web Demo", systemImage: "globe")
                        }
                    }
                    HStack {
                        Text("Privacy")
                        Spacer()
                        Text("Zero Telemetry · Local Keychain")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .safeAreaInset(edge: .bottom) {
                if appState.player.currentTrack != nil {
                    Color.clear.frame(height: 72)
                }
            }
            .navigationTitle("Settings")
            .sheet(item: $editingPreset) { preset in
                ProviderSetupSheet(
                    preset: preset,
                    isActiveProvider: preset.id == activeProviderID,
                    onUpdated: { newlyActivated in
                        if newlyActivated {
                            activeProviderID = preset.id
                            SharedConfigStore.shared.aiProviderID = preset.id
                        }
                        appState.notifySettingsChanged()
                    }
                )
            }
            .onAppear {
                activeProviderID = SharedConfigStore.shared.aiProviderID
                targetLanguage = SharedConfigStore.shared.targetLanguage
                defaultSpeed = SharedConfigStore.shared.defaultPlaybackRate
                skipBackSec = SharedConfigStore.shared.skipBackwardSeconds
                skipForwardSec = SharedConfigStore.shared.skipForwardSeconds
                serverURL = SharedConfigStore.shared.serverURL
                serverToken = SharedConfigStore.shared.serverToken
                #if DEBUG
                if let previewID = appState.previewProviderSheetID {
                    editingPreset = AIProviderPreset.preset(for: previewID)
                    appState.previewProviderSheetID = nil
                }
                #endif
            }
        }
    }

    // MARK: - Top Status Hero Card

    private var statusHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                editingPreset = activePreset
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(PodLocalTheme.brandGradient)
                            .frame(width: 44, height: 44)
                        Image(systemName: activePreset.iconName)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("ACTIVE AI BRAIN")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(activePreset.name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(SharedConfigStore.shared.customModel(for: activePreset.id))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    HStack(spacing: 4) {
                        Circle()
                            .fill(isActiveAIReady ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                        Text(isActiveAIReady ? "Ready" : "Add Key")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        (isActiveAIReady ? Color.green : Color.orange).opacity(0.14),
                        in: Capsule()
                    )
                    .foregroundStyle(isActiveAIReady ? .green : .orange)
                }
            }
            .buttonStyle(.plain)

            Divider()

            HStack(spacing: 10) {
                statusPill(
                    icon: appState.serverConnected ? "checkmark.icloud.fill" : "iphone",
                    text: appState.serverConnected ? "Server Synced" : "Standalone Mode",
                    tint: appState.serverConnected ? .green : PodLocalTheme.primary
                )

                statusPill(
                    icon: "globe",
                    text: "Lang: \(TargetLanguageOption.label(for: targetLanguage))",
                    tint: .blue
                )

                Spacer()
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(PodLocalTheme.primary.opacity(0.18), lineWidth: 1)
        )
    }

    private func statusPill(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(tint.opacity(0.12), in: Capsule())
        .foregroundStyle(tint)
    }

    private static func isLocalhostURL(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        return lower.contains("localhost") || lower.contains("127.0.0.1")
    }

    // MARK: - Server Probe

    private func saveAndTestServer() {
        let normalized = SharedConfigStore.normalizeServerURL(serverURL)
        serverURL = normalized
        SharedConfigStore.shared.serverURL = normalized
        SharedConfigStore.shared.serverToken = serverToken
        appState.notifySettingsChanged()

        isTestingServer = true
        serverTestResult = nil

        Task {
            defer { isTestingServer = false }
            let client = PodLocalAPIClient(baseURL: normalized, token: serverToken)
            do {
                let health = try await client.checkHealth()
                serverTestOK = true
                serverTestResult = "Connected (\(health.status)) — syncing library…"
                await appState.syncWithServer()
            } catch {
                serverTestOK = false
                serverTestResult = error.localizedDescription
            }
        }
    }
}

// MARK: - AI Provider Row Card

private struct AIProviderRowCard: View {
    let preset: AIProviderPreset
    let isActive: Bool
    let isReady: Bool
    let configuredModel: String

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isActive ? PodLocalTheme.primarySolid : PodLocalTheme.bilingualBackground)
                    .frame(width: 38, height: 38)
                Image(systemName: preset.iconName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isActive ? .white : PodLocalTheme.primary)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(preset.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(preset.badge)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            preset.category == .freeTier
                                ? Color.green.opacity(0.14)
                                : PodLocalTheme.bilingualBackground,
                            in: Capsule()
                        )
                        .foregroundStyle(preset.category == .freeTier ? .green : PodLocalTheme.primary)
                }

                Text(preset.tagline)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    Text(configuredModel)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)

                    if isReady {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                            Text(preset.requiresAPIKey ? "Key Saved" : "Configured")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.green)
                    }
                }
            }

            Spacer(minLength: 4)

            if isActive {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(PodLocalTheme.primary)
            } else {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

// MARK: - Provider Setup Sheet

private struct ProviderSetupSheet: View {
    @Environment(\.dismiss) private var dismiss

    let preset: AIProviderPreset
    let isActiveProvider: Bool
    let onUpdated: (Bool) -> Void

    @State private var model: String = ""
    @State private var baseURL: String = ""
    @State private var apiKeyInput: String = ""
    @State private var showAPIKey = false
    @State private var savedKeyMask: String = ""
    @State private var showAdvanced: Bool = false
    @State private var isTesting = false
    @State private var testResult: AISynthesisService.ConnectionTestResult?
    @State private var makeActive: Bool = true

    var body: some View {
        NavigationStack {
            Form {
                // Header Summary
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(PodLocalTheme.brandGradient)
                                .frame(width: 46, height: 46)
                            Image(systemName: preset.iconName)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(preset.name)
                                    .font(.headline)
                                Text(preset.badge)
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(PodLocalTheme.bilingualBackground, in: Capsule())
                                    .foregroundStyle(PodLocalTheme.primary)
                            }
                            Text(preset.tagline)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)

                    Toggle("Use as Active AI Provider", isOn: $makeActive)
                        .tint(PodLocalTheme.primary)
                }

                // API Key Section
                if preset.requiresAPIKey {
                    Section {
                        HStack(spacing: 8) {
                            Group {
                                if showAPIKey {
                                    TextField(
                                        savedKeyMask.isEmpty ? "Paste \(preset.name) API Key" : "Saved: \(savedKeyMask)",
                                        text: $apiKeyInput
                                    )
                                } else {
                                    SecureField(
                                        savedKeyMask.isEmpty ? "Paste \(preset.name) API Key" : "Saved: \(savedKeyMask)",
                                        text: $apiKeyInput
                                    )
                                }
                            }
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                            Button {
                                showAPIKey.toggle()
                            } label: {
                                Image(systemName: showAPIKey ? "eye.slash" : "eye")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(showAPIKey ? "Hide API Key" : "Show API Key")

                            Button {
                                if let pasted = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                                   !pasted.isEmpty {
                                    apiKeyInput = pasted
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "doc.on.clipboard")
                                        .font(.caption)
                                    Text("Paste")
                                        .font(.caption.weight(.semibold))
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        if !savedKeyMask.isEmpty {
                            HStack {
                                Label("Stored securely in iOS Keychain (\(savedKeyMask))", systemImage: "lock.shield.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    SharedConfigStore.shared.setAIAPIKey("", for: preset.id)
                                    savedKeyMask = ""
                                    apiKeyInput = ""
                                    onUpdated(false)
                                }
                                .font(.caption)
                            }
                        }

                        if let url = URL(string: preset.keyURL) {
                            Link(destination: url) {
                                HStack {
                                    Label(preset.keyCTA, systemImage: "key.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(PodLocalTheme.primary)
                                    Spacer()
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text("API Key")
                    } footer: {
                        if preset.supportsWhisper {
                            Text("Bonus: \(preset.name) also supports Whisper audio transcription when generating Podwise notes on iPhone!")
                        }
                    }
                } else {
                    Section {
                        Label("No API key required for local Ollama / LM Studio / vLLM endpoints.", systemImage: "checkmark.shield.fill")
                            .font(.footnote)
                            .foregroundStyle(.green)
                        if let url = URL(string: preset.keyURL) {
                            Link(destination: url) {
                                Label(preset.keyCTA, systemImage: "arrow.down.circle")
                                    .foregroundStyle(PodLocalTheme.primary)
                            }
                        }
                    } header: {
                        Text("Local Endpoint")
                    }
                }

                // Model Quick-Pick Chips + Input
                Section("Model") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(preset.suggestedModels, id: \.self) { candidate in
                                let selected = model == candidate
                                Button {
                                    model = candidate
                                } label: {
                                    Text(candidate)
                                        .font(.caption.monospaced().weight(selected ? .bold : .medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            selected ? PodLocalTheme.primarySolid : Color(.tertiarySystemGroupedBackground),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(selected ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    TextField("Custom Model ID", text: $model)
                        .font(.subheadline.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                // Advanced Base URL (Auto-expanded for Ollama / Custom)
                Section {
                    DisclosureGroup("Advanced (Base URL)", isExpanded: $showAdvanced) {
                        TextField("API Base URL", text: $baseURL)
                            .font(.subheadline.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)

                        if baseURL.lowercased().contains("localhost") || baseURL.lowercased().contains("127.0.0.1") {
                            Label(
                                "On iPhone, localhost refers to the phone itself — use your Mac/NAS LAN or Tailscale IP (e.g. http://192.168.1.10:11434/v1).",
                                systemImage: "exclamationmark.triangle.fill"
                            )
                            .font(.caption)
                            .foregroundStyle(.orange)
                        }

                        if baseURL != preset.defaultBaseURL {
                            Button("Reset to Default URL") {
                                baseURL = preset.defaultBaseURL
                            }
                            .font(.caption)
                        }
                    }
                }

                // Live Connection Test
                Section("Verify Connection") {
                    Button {
                        runConnectionTest()
                    } label: {
                        HStack {
                            Spacer()
                            if isTesting {
                                ProgressView()
                                    .controlSize(.small)
                                    .padding(.trailing, 6)
                                Text("Testing \(preset.name)…")
                            } else {
                                Image(systemName: "bolt.horizontal.circle.fill")
                                Text("Test AI Connection")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isTesting)

                    if let res = testResult {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: res.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(res.ok ? .green : .red)
                            Text(res.message)
                                .font(.footnote)
                                .foregroundStyle(res.ok ? .green : .red)
                        }
                    }
                }
            }
            .navigationTitle(preset.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        persistChanges()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                let store = SharedConfigStore.shared
                model = store.customModel(for: preset.id)
                baseURL = store.customBaseURL(for: preset.id)
                savedKeyMask = KeychainStore.masked(store.aiAPIKey(for: preset.id))
                showAdvanced = !preset.requiresAPIKey
                makeActive = isActiveProvider || !store.isActiveAIReady
            }
        }
    }

    private func effectiveAPIKey() -> String {
        let typed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        return SharedConfigStore.shared.aiAPIKey(for: preset.id)
    }

    private func persistChanges() {
        let store = SharedConfigStore.shared
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        store.setCustomModel(cleanModel.isEmpty ? preset.defaultModel : cleanModel, for: preset.id)
        store.setCustomBaseURL(cleanURL.isEmpty ? preset.defaultBaseURL : cleanURL, for: preset.id)

        let typedKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typedKey.isEmpty {
            store.setAIAPIKey(typedKey, for: preset.id)
            savedKeyMask = KeychainStore.masked(typedKey)
            apiKeyInput = ""
        }

        if makeActive {
            store.aiProviderID = preset.id
            store.aiModel = store.customModel(for: preset.id)
            store.aiBaseURL = store.customBaseURL(for: preset.id)
        }
        onUpdated(makeActive)
    }

    private func runConnectionTest() {
        isTesting = true
        testResult = nil

        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let testModel = trimmedModel.isEmpty ? preset.defaultModel : trimmedModel
        let testURL = trimmedURL.isEmpty ? preset.defaultBaseURL : trimmedURL
        let key = effectiveAPIKey()

        Task {
            let result = await AISynthesisService.testConnection(
                preset: preset,
                baseURL: testURL,
                model: testModel,
                apiKey: key
            )
            isTesting = false
            testResult = result
        }
    }
}
