import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Native iOS Share Extension for capturing podcast links from Apple Podcasts,
/// Xiaoyuzhou (小宇宙), Spotify, YouTube, Overcast, Pocket Casts, and Safari.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private var hostingController: UIHostingController<ShareSheetRootView>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let root = ShareSheetRootView(
            loadSharedPayload: { [weak self] in
                guard let self else { return nil }
                return await self.extractSharedURL()
            },
            openInMainApp: { [weak self] urlString, title in
                self?.openPodLocalDeepLink(for: urlString, title: title)
            },
            dismissExtension: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
            }
        )

        let host = UIHostingController(rootView: root)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .systemBackground
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
        self.hostingController = host
    }

    private func extractSharedURL() async -> (url: String, title: String?)? {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else { return nil }

        for item in items {
            let title = item.attributedTitle?.string ?? item.attributedContentText?.string
            guard let providers = item.attachments else { continue }

            for provider in providers {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let loaded = try? await loadItem(from: provider, typeIdentifier: UTType.url.identifier) {
                        if let url = loaded as? URL {
                            return (url.absoluteString, title)
                        }
                        if let str = loaded as? String, let extracted = Self.firstHTTPURL(in: str) {
                            return (extracted, title)
                        }
                    }
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let loaded = try? await loadItem(from: provider, typeIdentifier: UTType.plainText.identifier) as? String,
                       let extracted = Self.firstHTTPURL(in: loaded) {
                        return (extracted, title ?? loaded)
                    }
                }
            }
        }
        return nil
    }

    private func loadItem(from provider: NSItemProvider, typeIdentifier: String) async throws -> NSSecureCoding? {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: item)
                }
            }
        }
    }

    private static func firstHTTPURL(in text: String) -> String? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for match in detector.matches(in: text, options: [], range: range) {
            if let url = match.url,
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                return url.absoluteString
            }
        }
        return nil
    }

    private func openPodLocalDeepLink(for urlString: String, title: String?) {
        var comps = URLComponents()
        comps.scheme = "podlocal"
        comps.host = "add"
        var items = [URLQueryItem(name: "url", value: urlString)]
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "title", value: String(title.prefix(200))))
        }
        comps.queryItems = items
        guard let deepLink = comps.url else { return }

        // Try NSExtensionContext.open first, plus UIResponder chain fallback for reliable iOS Share Sheet handoff
        extensionContext?.open(deepLink) { [weak self] opened in
            if !opened {
                DispatchQueue.main.async {
                    self?.openViaResponderChain(deepLink)
                }
            }
        }
    }

    private func openViaResponderChain(_ url: URL) {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
    }
}

private struct ShareSheetRootView: View {
    let loadSharedPayload: () async -> (url: String, title: String?)?
    let openInMainApp: (String, String?) -> Void
    let dismissExtension: () -> Void

    @State private var extractedURL: String?
    @State private var extractedTitle: String?
    @State private var statusText = "Extracting podcast link…"
    @State private var isWorking = true
    @State private var sentToServer = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill(Color(red: 0.486, green: 0.227, blue: 0.929).opacity(0.14))
                        .frame(width: 64, height: 64)
                    Image(systemName: sentToServer ? "checkmark.circle.fill" : "waveform")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(sentToServer ? .green : Color(red: 0.486, green: 0.227, blue: 0.929))
                }
                .padding(.top, 12)

                VStack(spacing: 6) {
                    Text(statusText)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    if let url = extractedURL {
                        Text(url)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, 16)

                if isWorking {
                    ProgressView()
                } else if let url = extractedURL {
                    VStack(spacing: 10) {
                        Button {
                            openInMainApp(url, extractedTitle)
                            dismissExtension()
                        } label: {
                            Text("Import & Analyze in PodLocal")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(red: 0.486, green: 0.227, blue: 0.929))

                        Button("Done") {
                            dismissExtension()
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 20)
                }

                Spacer()
            }
            .navigationTitle("Send to PodLocal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismissExtension() }
                }
            }
            .task {
                await processIncomingShare()
            }
        }
    }

    private func processIncomingShare() async {
        defer { isWorking = false }
        guard let payload = await loadSharedPayload() else {
            statusText = "No podcast URL found in shared item."
            return
        }

        extractedURL = payload.url
        extractedTitle = payload.title

        var submitted = false
        if let client = PodLocalAPIClient.fromSharedConfig() {
            statusText = "Sending to your Companion Server…"
            if (try? await client.createJob(url: payload.url)) != nil {
                submitted = true
                sentToServer = true
                statusText = "Sent to your Companion Server!"
            }
        }

        let item = PendingSharedItem(
            url: payload.url,
            title: payload.title,
            submittedToServer: submitted
        )
        SharedConfigStore.shared.enqueueSharedItem(item)

        if !submitted {
            statusText = "Saved to PodLocal"
        }
    }
}
