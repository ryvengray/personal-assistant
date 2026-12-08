import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation

@main
struct ScreenshotChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared

        // 1. Default shortcut check: option+a -> shot
        precondition(ShortcutDefinition.defaultScreenshot.keyCode == UInt32(kVK_ANSI_A), "Default screenshot key must be A")
        precondition(ShortcutDefinition.defaultScreenshot.modifiers == UInt32(optionKey), "Default screenshot modifiers must be Option")
        precondition(ShortcutDefinition.defaultScreenshot.prefill == "shot", "Default screenshot prefill must be shot")
        precondition(ShortcutDefinition.defaultScreenshot.displayText == "⌥A", "Display text must be ⌥A")

        // 2. AssistantStore tool search check
        let store = AssistantStore(registerShortcuts: false)
        store.query = "shot"
        precondition(store.results.contains { if case .tool(let t) = $0 { return t.kind == .screenshot }; return false }, "shot must match screenshot tool")
        store.query = "截屏"
        precondition(store.results.contains { if case .tool(let t) = $0 { return t.kind == .screenshot }; return false }, "截屏 must match screenshot tool")

        // 3. Synthetic Retina image crop & annotation rendering (rect, ellipse, arrow, pen, mosaic, text)
        let width = 800
        let height = 600
        let screenSize = CGSize(width: 400, height: 300) // 2x Retina
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            preconditionFailure("Failed to create test CGContext")
        }
        ctx.setFillColor(NSColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let sourceImage = ctx.makeImage() else {
            preconditionFailure("Failed to create synthetic CGImage")
        }

        let cropRect = CGRect(x: 50, y: 40, width: 200, height: 150)
        let annotations: [ScreenshotAnnotation] = [
            .rectangle(id: UUID(), rect: CGRect(x: 60, y: 50, width: 80, height: 60), color: .coral, lineWidth: 3),
            .ellipse(id: UUID(), rect: CGRect(x: 100, y: 70, width: 60, height: 40), color: .sky, lineWidth: 2),
            .arrow(id: UUID(), start: CGPoint(x: 70, y: 150), end: CGPoint(x: 180, y: 120), color: .mint, lineWidth: 3),
            .pen(id: UUID(), points: [CGPoint(x: 65, y: 65), CGPoint(x: 90, y: 95), CGPoint(x: 120, y: 80)], color: .amber, lineWidth: 3),
            .mosaic(id: UUID(), rect: CGRect(x: 140, y: 80, width: 70, height: 40), blockSize: 10),
            .text(id: UUID(), origin: CGPoint(x: 75, y: 120), content: "Hello PAS", color: .white, fontSize: 18)
        ]

        guard let rendered = ScreenshotService.renderCroppedImage(
            from: sourceImage,
            screenSize: screenSize,
            cropRect: cropRect,
            annotations: annotations
        ) else {
            preconditionFailure("renderCroppedImage returned nil")
        }
        precondition(rendered.width == 400 && rendered.height == 300, "Expected 2x Retina cropped dimensions 400x300, got \(rendered.width)x\(rendered.height)")

        guard let png = ScreenshotService.pngData(from: rendered), png.count > 100 else {
            preconditionFailure("PNG encoding failed")
        }

        // 4. Timestamp filename check
        let fileName = ScreenshotService.defaultTimestampedFileName()
        precondition(fileName.hasPrefix("PAS-Screenshot-") && fileName.hasSuffix(".png"), "Unexpected filename format: \(fileName)")

        print("PASS: screenshot default shortcut (⌥A), launcher routing, 2x Retina crop + all annotations (rect/ellipse/arrow/pen/mosaic/text) rendering, and PNG export")
    }
}
