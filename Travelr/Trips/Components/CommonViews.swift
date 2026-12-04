import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import WeShouldGoDomain

/// Undo bar shown after a delete (spec §8.4: undo over confirmation).
struct UndoToast: View {
    let message: String
    let onUndo: () -> Void

    var body: some View {
        HStack {
            Text(message)
                .lineLimit(2)
            Spacer()
            Button("Undo", action: onUndo)
                .bold()
        }
        .padding()
        .frame(maxWidth: 520)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .padding()
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Undo", onUndo)
    }
}

/// An icon + text badge. Color is never the only signal (spec §8.4).
struct StatusBadge: View {
    let text: String
    let symbol: String
    var tint: Color = .secondary

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.medium))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

struct TripStatusChip: View {
    let status: TripStatus

    var body: some View {
        StatusBadge(text: status.label, symbol: status.symbol, tint: status.tint)
    }
}

struct WarningLabel: View {
    let warning: AssignmentWarning

    var body: some View {
        Label(warning.message, systemImage: warning.isPositive ? "moon.zzz" : "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(warning.isPositive ? Color.green : Color.orange)
    }
}

/// A collapsible card section that remembers its state per device (spec §5.2).
struct CollapsibleSection<Content: View>: View {
    let id: String
    let title: LocalizedStringKey
    let symbol: String
    @ViewBuilder let content: () -> Content

    @AppStorage(DeviceSettingsKey.collapsedCards) private var collapsedStorage = ""

    private var isExpanded: Binding<Bool> {
        Binding(
            get: { !collapsedStorage.split(separator: ",").contains(Substring(id)) },
            set: { expanded in
                var ids = Set(collapsedStorage.split(separator: ",").map(String.init))
                if expanded { ids.remove(id) } else { ids.insert(id) }
                collapsedStorage = ids.sorted().joined(separator: ",")
            }
        )
    }

    var body: some View {
        Section(isExpanded: isExpanded) {
            content()
        } header: {
            Label(title, systemImage: symbol)
        }
    }
}

// MARK: - Images

enum ImageData {
    /// Downscales image data to a JPEG no larger than `maxPixel` on its long side.
    static func downscaled(_ data: Data, maxPixel: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

extension Image {
    init?(data: Data?) {
        guard let data else { return nil }
        #if os(iOS)
        guard let image = UIImage(data: data) else { return nil }
        self.init(uiImage: image)
        #else
        guard let image = NSImage(data: data) else { return nil }
        self.init(nsImage: image)
        #endif
    }
}

/// Cover thumbnail or a placeholder tile.
struct CoverThumbnail: View {
    let data: Data?
    let symbol: String
    var size: CGFloat = 56

    var body: some View {
        Group {
            if let image = Image(data: data) {
                image.resizable().scaledToFill()
            } else {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.quaternary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 10))
        .accessibilityHidden(true)
    }
}
