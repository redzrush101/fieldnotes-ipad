import Foundation

#if canImport(SwiftUI)
import SwiftUI
#endif
#if canImport(LinkPresentation)
import LinkPresentation
#endif
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Detection

/// Finds links in note text with `NSDataDetector`.
enum LinkDetector {
    struct DetectedLink: Identifiable, Equatable {
        let url: URL
        let range: NSRange

        var id: String {
            "\(range.location)-\(url.absoluteString)"
        }
    }

    /// Every link in `text`, in document order, with normalized URLs.
    static func links(in text: String) -> [DetectedLink] {
        guard !text.isEmpty,
              let detector = try? NSDataDetector(
                  types: NSTextCheckingResult.CheckingType.link.rawValue
              ) else {
            return []
        }

        let nsText = text as NSString
        let matches = detector.matches(
            in: text,
            range: NSRange(location: 0, length: nsText.length)
        )
        return matches.compactMap { match in
            guard let url = normalized(match.url) else { return nil }
            return DetectedLink(url: url, range: match.range)
        }
    }

    static func firstLink(in text: String) -> DetectedLink? {
        links(in: text).first
    }

    private static func normalized(_ url: URL?) -> URL? {
        guard let url else { return nil }
        if url.scheme == nil {
            return URL(string: "https://\(url.absoluteString)")
        }
        return url
    }
}

// MARK: - Preview card

#if canImport(LinkPresentation) && canImport(SwiftUI) && canImport(UIKit)
/// A rich preview for one link.
///
/// Metadata is fetched with `LPMetadataProvider`. While it loads the card
/// shows a progress state; when the fetch fails the card falls back to a plain
/// link chip. Tapping the card reports the URL through `onInsert`.
struct LinkPreviewView: View {
    let url: URL
    let onInsert: (URL) -> Void

    @State private var metadata: LPLinkMetadata?
    @State private var icon: UIImage?
    @State private var isLoading = true

    init(url: URL, onInsert: @escaping (URL) -> Void) {
        self.url = url
        self.onInsert = onInsert
    }

    private var domain: String {
        guard let host = url.host, !host.isEmpty else {
            return url.absoluteString
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var body: some View {
        Group {
            if let metadata {
                loadedCard(metadata)
            } else if isLoading {
                loadingCard
            } else {
                fallbackChip
            }
        }
        .task(id: url) {
            await loadMetadata()
        }
    }

    private func loadedCard(_ metadata: LPLinkMetadata) -> some View {
        Button {
            onInsert(url)
        } label: {
            HStack(spacing: 12) {
                iconView
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(for: metadata))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(domain)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "plus.circle")
                    .font(.title3)
                    .foregroundStyle(.tint)
            }
            .padding(12)
            .background(cardBackground)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Insert link \(title(for: metadata))")
        .accessibilityHint(domain)
    }

    private var loadingCard: some View {
        HStack(spacing: 12) {
            ProgressView()
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(domain)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("Loading preview…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(cardBackground)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Loading preview for \(domain)")
    }

    private var fallbackChip: some View {
        Button {
            onInsert(url)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "link")
                Text(domain)
                    .underline()
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "plus.circle")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.secondary.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Insert link \(domain)")
    }

    @ViewBuilder
    private var iconView: some View {
        if let icon {
            Image(uiImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            Image(systemName: "globe")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .background(
                    Color.secondary.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.secondary.opacity(0.08))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.15))
            }
    }

    private func title(for metadata: LPLinkMetadata) -> String {
        let title = metadata.title?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? domain : title
    }

    @MainActor
    private func loadMetadata() async {
        isLoading = true
        metadata = nil
        icon = nil

        let provider = LPMetadataProvider()
        do {
            let result = try await withCheckedThrowingContinuation { (
                continuation: CheckedContinuation<LPLinkMetadata, Error>
            ) in
                provider.startFetchingMetadata(for: url) { metadata, error in
                    if let metadata {
                        continuation.resume(returning: metadata)
                    } else {
                        continuation.resume(
                            throwing: error ?? LinkPreviewError.metadataUnavailable
                        )
                    }
                }
            }
            guard !Task.isCancelled else { return }
            metadata = result
            isLoading = false
            await loadIcon(from: result.iconProvider)
        } catch {
            guard !Task.isCancelled else { return }
            isLoading = false
        }
    }

    @MainActor
    private func loadIcon(from provider: NSItemProvider?) async {
        guard let provider else { return }
        let image: UIImage? = await withCheckedContinuation { continuation in
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                continuation.resume(returning: object as? UIImage)
            }
        }
        guard !Task.isCancelled else { return }
        icon = image
    }
}

private enum LinkPreviewError: LocalizedError {
    case metadataUnavailable

    var errorDescription: String? {
        "A preview is not available for this link."
    }
}
#endif
