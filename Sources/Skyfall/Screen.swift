import AppKit
import CryptoKit
import ImageIO
import ScreenCaptureKit

struct Window: Equatable {
    let target: Target
    let number: CGWindowID
    let bounds: CGRect

    static let changed = Failure("Window, contents or focus changed. Start a new request.")

    @MainActor static func current(_ target: Target) throws -> Window {
        guard Target.front == target,
            let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [JSON],
            let window = windows.first(where: {
                $0[kCGWindowOwnerPID as String] as? pid_t == target.pid
                    && $0[kCGWindowLayer as String] as? Int == 0
            }),
            let number = window[kCGWindowNumber as String] as? CGWindowID,
            let dictionary = window[kCGWindowBounds as String] as? NSDictionary,
            let bounds = CGRect(dictionaryRepresentation: dictionary),
            bounds.width > 1, bounds.height > 1
        else { throw Failure("Focus a visible window in another app first.") }
        return Window(target: target, number: number, bounds: bounds)
    }

    // Single-window capture excludes popovers. Reject a covered point even if
    // the covering window and the approved one belong to the same application.
    func isExposed(at point: CGPoint, in windows: [JSON]) -> Bool {
        for info in windows {
            guard let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: dictionary)
            else { return false }
            if !rect.contains(point) { continue }
            return (info[kCGWindowNumber as String] as? CGWindowID) == number
                && (info[kCGWindowOwnerPID as String] as? pid_t) == target.pid && rect == bounds
        }
        return false
    }

    @MainActor func capture() async throws -> Frame {
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            throw Failure("Allow Screen & System Audio Recording in Privacy & Security, then reopen Skyfall.")
        }
        let focus = try Desktop.focus(target)
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard
            let window = content.windows.first(where: {
                $0.windowID == number && $0.owningApplication?.processID == target.pid && $0.frame == bounds
            }), try Self.current(target) == self
        else { throw Self.changed }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let scale = min(1280 / max(bounds.width, bounds.height), CGFloat(filter.pointPixelScale))
        config.width = max(1, Int((bounds.width * scale).rounded()))
        config.height = max(1, Int((bounds.height * scale).rounded()))
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        try Task.checkCancellation()
        let snapshot = try await Snapshot.prepare(image)
        try Task.checkCancellation()
        guard try Self.current(target) == self, try CFEqual(Desktop.focus(target), focus)
        else { throw Self.changed }
        return Frame(window: self, focus: focus, snapshot: snapshot)
    }
}

// Standardize once to packed sRGB. The preview, digest and upload use exactly
// the same pixels. Verification does not need to encode another PNG.
struct Snapshot {
    let image: CGImage
    let digest: SHA256.Digest

    static func prepare(_ image: CGImage) async throws -> Self { try Self(image) }

    init(_ source: CGImage) throws {
        let width = source.width
        let height = source.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 4 * width,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw Failure("Could not prepare window image.") }
        context.setBlendMode(.copy)
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let bytes = context.data, let image = context.makeImage() else { throw Window.changed }
        var hash = SHA256()
        hash.update(data: Data("\(width)x\(height):".utf8))
        withExtendedLifetime(context) {
            hash.update(bufferPointer: UnsafeRawBufferPointer(start: bytes, count: 4 * width * height))
        }
        digest = hash.finalize()
        self.image = image
    }

    func png() async throws -> Data {
        try Task.checkCancellation()
        let output = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil)
        else { throw Failure("Could not prepare PNG.") }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw Failure("Could not encode PNG.") }
        return output as Data
    }
}

struct Frame {
    let window: Window
    let focus: AXUIElement
    let snapshot: Snapshot

    func matches(_ other: Frame) -> Bool {
        window == other.window && CFEqual(focus, other.focus) && snapshot.digest == other.snapshot.digest
    }
}

struct Review {
    let id: UUID
    let action: Action
    let frame: Frame
    let request: Sharing
    var canContinue: Bool { request.history.count < 3 }
}

struct Approval {
    let id: UUID
    let window: Window
    let focus: AXUIElement
    var searchOnly = false
    var current: @MainActor () -> Bool = { true }
}

struct Sharing {
    let id: UUID
    let prompt: String
    let window: Window
    let planner: Planner
    var history: [String] = []
    var previous: SHA256.Digest?

    var instruction: String {
        if history.isEmpty { return prompt }
        return prompt + "\nAlready dispatched: " + history.joined(separator: ", ")
            + ". Check the new image. Return done if complete, otherwise propose only the next step."
    }
}
