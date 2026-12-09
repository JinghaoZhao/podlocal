import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState

    @State private var serverURL: String = SharedConfigStore.shared.serverURL
    @State private var serverToken: String = SharedConfigStore.shared.serverToken
    @State private var isTestingServer = false
    @State private var serverTestResult: String?
    @State private var serverTestOK = false

    @State private var selectedProviderID: String = SharedConfigStore.shared.aiProviderID
    @State private var aiModel: String = SharedConfigStore.shared.aiModel
    @State private var aiBaseURL: String = SharedConfigStore.shared.aiBaseURL
    @State private var aiAPIKeyInput: String = ""
    @State private var savedKeyMask: String = ""
    @State private var targetLanguage: String = SharedConfigStore.shared.targetLanguage

    private var currentPreset: AIProviderPreset {
        AIProviderPreset.preset(for: selectedProviderID)
    }

    var body: some View {
        NavigationStack {
            Form {
                // Section 1: Self-Hosted Mac / NAS / Docker PodLocal Server
                Section {
                    TextField("http://192.168.1.10:8765 or Tailscale URL", text: $serverURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    SecureField("Optional Bearer Token (stored in Keychain)", text: $serverToken)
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
                } header: {
                    Text("Self-Hosted PodLocal Server (Optional)")
                } footer: {
                    Text("Run `podlocal ui --host 0.0.0.0 --port 8765` on your Mac, NAS, or Docker (or via Tailscale) to sync your full library, trigger 75× RT MLX transcription, and query Ask Your Library.")
                }

                // Section 2: Direct BYO AI Provider (Standalone iPhone Ask AI)
                Section {
                    Picker("AI Provider", selection: $selectedProviderID) {
                        ForEach(AIProviderPreset.all) { preset in
                            Text("\(preset.name) (\(preset.badge))").tag(preset.id)
                        }
                    }
                    .onChange(of: selectedProviderID) { _, newID in
                        let preset = AIProviderPreset.preset(for: newID)
                        SharedConfigStore.shared.aiProviderID = newID
                        aiModel = preset.defaultModel
                        aiBaseURL = preset.defaultBaseURL
                        SharedConfigStore.shared.aiModel = aiModel
                        SharedConfigStore.shared.aiBaseURL = aiBaseURL
                        aiAPIKeyInput = ""
                        savedKeyMask = KeychainStore.masked(SharedConfigStore.shared.aiAPIKey(for: newID))
                    }

                    TextField("Model ID", text: $aiModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: aiModel) { _, val in
                            SharedConfigStore.shared.aiModel = val
                        }

                    TextField("Base URL", text: $aiBaseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .onChange(of: aiBaseURL) { _, val in
                            SharedConfigStore.shared.aiBaseURL = val
                        }

                    SecureField(
                        savedKeyMask.isEmpty ? "Paste \(currentPreset.name) API Key" : "Saved: \(savedKeyMask) (enter to replace)",
                        text: $aiAPIKeyInput
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    HStack {
                        Button("Save Key to Keychain") {
                            SharedConfigStore.shared.setAIAPIKey(aiAPIKeyInput, for: selectedProviderID)
                            savedKeyMask = KeychainStore.masked(SharedConfigStore.shared.aiAPIKey(for: selectedProviderID))
                            aiAPIKeyInput = ""
                            appState.bannerMessage = "Saved \(currentPreset.name) key securely in iOS Keychain."
                        }
                        .disabled(aiAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Spacer()

                        if !savedKeyMask.isEmpty {
                            Button("Remove Key", role: .destructive) {
                                SharedConfigStore.shared.setAIAPIKey("", for: selectedProviderID)
                                savedKeyMask = ""
                            }
                            .font(.footnote)
                        }
                    }

                    if let keyURL = URL(string: currentPreset.keyURL) {
                        Link(destination: keyURL) {
                            HStack {
                                Label(currentPreset.keyCTA, systemImage: "key.fill")
                                    .foregroundStyle(PodLocalTheme.primary)
                                Spacer()
                                Image(systemName: "arrow.up.right.square")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Direct BYO AI (Works Without a Server)")
                } footer: {
                    Text("Your API key stays exclusively in the iOS Keychain and is sent directly from your iPhone to your chosen AI provider. Leave blank to use 100% offline BM25 cited search.")
                }

                // Section 3: Bilingual Language Preference
                Section("Reading & Bilingual Notes") {
                    Picker("Target Translation Language", selection: $targetLanguage) {
                        ForEach(TargetLanguageOption.all) { opt in
                            Text("\(opt.nativeLabel) (\(opt.label))").tag(opt.code)
                        }
                    }
                    .onChange(of: targetLanguage) { _, val in
                        SharedConfigStore.shared.targetLanguage = val
                    }
                }

                // Section 4: About & Open Source
                Section("About PodLocal") {
                    if let repoURL = URL(string: "https://github.com/JinghaoZhao/podlocal") {
                        Link(destination: repoURL) {
                            Label("Open-Source on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                    }
                    if let demoURL = URL(string: "https://jinghaozhao.github.io/podlocal/") {
                        Link(destination: demoURL) {
                            Label("Live Web Demo", systemImage: "globe")
                        }
                    }
                    HStack {
                        Text("Privacy")
                        Spacer()
                        Text("Zero Telemetry · Local-First")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Settings")
            .onAppear {
                savedKeyMask = KeychainStore.masked(SharedConfigStore.shared.aiAPIKey(for: selectedProviderID))
            }
        }
    }

    private func saveAndTestServer() {
        let normalized = SharedConfigStore.normalizeServerURL(serverURL)
        serverURL = normalized
        SharedConfigStore.shared.serverURL = normalized
        SharedConfigStore.shared.serverToken = serverToken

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
