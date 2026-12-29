import AppKit
import ImageIO
import JSONViewerCore
import SwiftUI

struct ValuePreview: View {
    let value: JSONValue

    var body: some View {
        if let image = ImageText(value) {
            Divider()
            ImageTextView(image: image)
        } else if let color = ColorText(value) {
            Divider()
            ColorTextView(color: color)
        } else if let decoded = DecodedValue(value) {
            Divider()
            DecodedValueView(decoded: decoded)
        }
    }
}

struct ColorTextView: View {
    let color: ColorText

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.opacity))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.separator))
                .frame(width: 44, height: 22)
            Text("Color")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(8)
        .accessibilityElement(children: .combine)
    }
}

struct EmbeddedPicture: @unchecked Sendable {
    private static let longestSide = 1_200

    let data: Data
    let image: CGImage
    let width: Int
    let height: Int

    init?(_ text: ImageText) {
        guard let data = text.data(),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), EmbeddedPicture.longestSide)
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        self.data = data
        self.image = image
        self.width = width
        self.height = height
    }

    static func read(_ text: ImageText) async -> EmbeddedPicture? {
        await Task.detached(priority: .userInitiated) { EmbeddedPicture(text) }.value
    }
}

struct ImageTextView: View {
    private static let tallest: CGFloat = 160
    private static let shortest: CGFloat = 24

    let image: ImageText
    @State private var picture: EmbeddedPicture?
    @State private var isRead = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if let picture {
                    Button("Copy Image", systemImage: "doc.on.doc") { copy(picture) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Copy the image")
                    Button("Save Image…", systemImage: "square.and.arrow.down") { save(picture) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Save the image to a file")
                }
            }
            Group {
                if let picture {
                    Image(decorative: picture.image, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: CGFloat(picture.width), maxHeight: CGFloat(picture.height))
                } else if isRead {
                    Text("This image could not be read")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: height, alignment: .topLeading)
        }
        .padding(8)
        .task(id: image) {
            picture = nil
            isRead = false
            let read = await EmbeddedPicture.read(image)
            guard !Task.isCancelled else { return }
            picture = read
            isRead = true
        }
    }

    private var height: CGFloat {
        guard let picture else { return isRead ? Self.shortest : Self.tallest }
        return min(max(CGFloat(picture.height), Self.shortest), Self.tallest)
    }

    private var caption: String {
        guard let picture else { return localized("\(image.format.rawValue) image") }
        let size = Int64(picture.data.count).formatted(.byteCount(style: .file))
        return localized("\(image.format.rawValue) image, \(picture.width) × \(picture.height), \(size)")
    }

    private func copy(_ picture: EmbeddedPicture) {
        guard let image = NSImage(data: picture.data) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }

    private func save(_ picture: EmbeddedPicture) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "image.\(image.format.fileExtension)"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try picture.data.write(to: url, options: .atomic)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }
}
