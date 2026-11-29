import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import VisionKit

/// The few pieces of an app layer that the board uses, mapped onto MeetingBook's system look. The board keeps calling them by
/// their old names, so the ported files stay close to their source.
enum Palette {
    static let background = Color(uiColor: .systemBackground)
    static let border = Color(uiColor: .separator)
    static let onComposer = Color(uiColor: .secondarySystemFill)
    static let textPrimary = Color(uiColor: .label)
    static let textSecondary = Color(uiColor: .secondaryLabel)
    static let textMuted = Color(uiColor: .tertiaryLabel)
    static let accent = Color.accentColor
    /// The paper stays white in dark mode, so selection and handles take the light variant of the tint.
    static var boardAccent: Color { Color(uiColor: UIColor.tintColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))) }
}

extension Font {
    static func text(_ size: CGFloat, relativeTo style: Font.TextStyle = .body, bold: Bool = false) -> Font { .system(style, weight: bold ? .bold : .regular) }
    static func headline(_ size: CGFloat, relativeTo style: Font.TextStyle = .title, bold: Bool = true) -> Font { .system(style, weight: bold ? .bold : .regular) }
    static let footnoteText = Font.text(13, relativeTo: .footnote)
}

/// Limits on what the board takes in. They keep a single picture or file small enough for the board document.
enum BoardLimits {
    static let maxImageEdge = 2576
    static let maxImageBase64Bytes = 4_718_592
    static let maxTextCharacters = 60_000
    /// All pictures and files of one board together, and so also one file. The rest of `BoardPNG.assetLimit` holds the rendering and the board itself.
    static let maxFileBytes = 30_000_000

    static func shortened(_ text: String) -> String {
        guard text.count > maxTextCharacters else { return text }
        return String(text.prefix(maxTextCharacters)) + "[gekürzt: \(maxTextCharacters) von \(text.count) Zeichen]"
    }
}

/// Upright JPEGs within the limits, read without decoding more pixels than needed.
enum ImagePrep {
    /// nil when the bytes are no readable picture.
    static func jpegWithinLimits(_ data: Data, maxEdge: Int = BoardLimits.maxImageEdge, maxBase64Bytes: Int = BoardLimits.maxImageBase64Bytes, quality: Double = 0.8) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        var edge = min(maxEdge, max(width, height))
        // Halving until the encoded size fits: the first attempt always runs, so a picture under 64 px still counts.
        repeat {
            guard let image = upright(source, maxEdge: edge), let jpeg = jpeg(image, quality: quality) else { return nil }
            if (jpeg.count + 2) / 3 * 4 <= maxBase64Bytes { return jpeg }
            edge /= 2
        } while edge >= 64
        return nil
    }

    static func jpeg(_ image: CGImage, quality: Double = 0.8) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// The transform option applies the EXIF orientation, otherwise a photo lies on its side.
    private static func upright(_ source: CGImageSource, maxEdge: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                        kCGImageSourceThumbnailMaxPixelSize: maxEdge] as CFDictionary)
    }
}

/// Temporary files for previews, sharing and export, each in its own folder so it keeps its name.
enum TemporaryFiles {
    static func fileURL(named name: String, prefix: String = "board") throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // ".." would make `remove` point at the folder above the temporary one.
        let safe = name.isEmpty || name == "." || name == ".." || name.contains("/") ? "file" : name
        return folder.appending(path: safe, directoryHint: .notDirectory)
    }

    static func remove(_ url: URL) { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}

/// The system document camera. Each page comes back as a JPEG within the limits.
struct ScannerView: UIViewControllerRepresentable {
    let onFinish: ([Data]) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        private let onFinish: ([Data]) -> Void
        init(onFinish: @escaping ([Data]) -> Void) { self.onFinish = onFinish }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            onFinish((0..<scan.pageCount).compactMap { scan.imageOfPage(at: $0).jpegData(compressionQuality: 0.9).flatMap { ImagePrep.jpegWithinLimits($0) } })
        }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { onFinish([]) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { onFinish([]) }
    }
}

/// Reports the active fold of a folding device in window coordinates, nil while it lies flat and always nil before iOS 27.1.
struct FoldReader: UIViewRepresentable {
    let onChange: (CGRect?) -> Void

    func makeUIView(context: Context) -> FoldView { FoldView(onChange: onChange) }
    func updateUIView(_ view: FoldView, context: Context) { view.onChange = onChange }

    final class FoldView: UIView {
        var onChange: (CGRect?) -> Void
        private var reported: CGRect??

        init(onChange: @escaping (CGRect?) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            // Folding does not have to change this view's size, so the hinge tells when to ask again.
            if #available(iOS 27.1, *) { addInteraction(UIHingeInteraction { [weak self] _, _ in self?.report() }) }
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() { super.layoutSubviews(); report() }
        override func didMoveToWindow() { super.didMoveToWindow(); report() }

        private func report() {
            guard window != nil else { return }
            var fold: CGRect?
            if #available(iOS 27.1, *) { fold = reservedRegions(kind: .division).first { $0.isActive && !$0.frame.isEmpty }.map { convert($0.frame, to: nil) } }
            guard reported != .some(fold) else { return }
            reported = .some(fold)
            // Not during the layout pass that asked.
            DispatchQueue.main.async { [onChange] in onChange(fold) }
        }
    }
}

/// Whether the app may open the camera at all: without a usage text iOS ends the app on the first request.
enum BoardCamera {
    static var allowed: Bool { Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil }
}

#if DEBUG
/// The board's UI test hook. `MEETINGBOOK_TEST_BOARD` names the screen a test wants.
struct DemoState {
    let screen: String
    static func fromArguments() -> DemoState? { ProcessInfo.processInfo.environment["MEETINGBOOK_TEST_BOARD"].map(DemoState.init) }
}
#endif

/// The name of a diagram picture from its stored Mermaid source. MeetingBook has no diagram sheet; boards that carry such
/// pictures still name them.
enum MermaidWidget {
    static func kindName(_ source: String) -> String {
        var lines = source.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("%%") }
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { lines.removeFirst(end + 1) }
        let head = lines.first?.lowercased() ?? ""
        let names = [("sequence", "Sequenzdiagramm"), ("classdiagram", "Klassendiagramm"), ("erdiagram", "ER-Diagramm"),
                     ("gantt", "Gantt-Diagramm"), ("statediagram", "Zustandsdiagramm"), ("pie", "Kreisdiagramm"),
                     ("mindmap", "Mindmap"), ("timeline", "Zeitleiste"), ("gitgraph", "Git-Graph"), ("journey", "User Journey"),
                     ("quadrant", "Quadrantendiagramm"), ("xychart", "XY-Diagramm"), ("flowchart", "Flussdiagramm"), ("graph", "Flussdiagramm")]
        return names.first { head.hasPrefix($0.0) }?.1 ?? "Mermaid-Diagramm"
    }
}
