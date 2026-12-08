import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import SwiftUI
import Vision

enum ScreenshotTool: String, CaseIterable, Identifiable {
    case select
    case rectangle
    case ellipse
    case arrow
    case pen
    case mosaic
    case text

    var id: Self { self }

    var title: String {
        switch self {
        case .select: return "调整选区"
        case .rectangle: return "矩形"
        case .ellipse: return "椭圆"
        case .arrow: return "箭头"
        case .pen: return "画笔"
        case .mosaic: return "马赛克"
        case .text: return "文字"
        }
    }

    var symbol: String {
        switch self {
        case .select: return "viewfinder"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .pen: return "pencil.tip"
        case .mosaic: return "checkerboard.rectangle"
        case .text: return "textformat"
        }
    }

    static var annotationTools: [ScreenshotTool] {
        [.rectangle, .ellipse, .arrow, .pen, .mosaic, .text]
    }
}

enum ScreenshotColor: String, CaseIterable, Identifiable {
    case coral
    case amber
    case mint
    case sky
    case lavender
    case white

    var id: Self { self }

    var label: String {
        switch self {
        case .coral: return "红色"
        case .amber: return "黄色"
        case .mint: return "绿色"
        case .sky: return "蓝色"
        case .lavender: return "紫色"
        case .white: return "白色"
        }
    }

    var color: Color {
        switch self {
        case .coral: return Color(red: 1.00, green: 0.34, blue: 0.36)
        case .amber: return Color(red: 1.00, green: 0.78, blue: 0.24)
        case .mint: return Color(red: 0.26, green: 0.86, blue: 0.58)
        case .sky: return Color(red: 0.30, green: 0.72, blue: 1.00)
        case .lavender: return Color(red: 0.74, green: 0.54, blue: 1.00)
        case .white: return Color.white
        }
    }

    var nsColor: NSColor {
        switch self {
        case .coral: return NSColor(red: 1.00, green: 0.34, blue: 0.36, alpha: 1)
        case .amber: return NSColor(red: 1.00, green: 0.78, blue: 0.24, alpha: 1)
        case .mint: return NSColor(red: 0.26, green: 0.86, blue: 0.58, alpha: 1)
        case .sky: return NSColor(red: 0.30, green: 0.72, blue: 1.00, alpha: 1)
        case .lavender: return NSColor(red: 0.74, green: 0.54, blue: 1.00, alpha: 1)
        case .white: return NSColor.white
        }
    }
}

enum ScreenshotAnnotation: Identifiable, Equatable {
    case rectangle(id: UUID, rect: CGRect, color: ScreenshotColor, lineWidth: CGFloat)
    case ellipse(id: UUID, rect: CGRect, color: ScreenshotColor, lineWidth: CGFloat)
    case arrow(id: UUID, start: CGPoint, end: CGPoint, color: ScreenshotColor, lineWidth: CGFloat)
    case pen(id: UUID, points: [CGPoint], color: ScreenshotColor, lineWidth: CGFloat)
    case mosaic(id: UUID, rect: CGRect, blockSize: CGFloat)
    case text(id: UUID, origin: CGPoint, content: String, color: ScreenshotColor, fontSize: CGFloat)

    var id: UUID {
        switch self {
        case .rectangle(let id, _, _, _),
             .ellipse(let id, _, _, _),
             .arrow(let id, _, _, _, _),
             .pen(let id, _, _, _),
             .mosaic(let id, _, _),
             .text(let id, _, _, _, _):
            return id
        }
    }
}

struct DetectedWindowRect: Identifiable, Equatable {
    let id: CGWindowID
    let ownerName: String
    let rect: CGRect // Screen-local SwiftUI top-left coordinates
}

struct CapturedScreen {
    let screen: NSScreen
    let cgImage: CGImage
    let nsImage: NSImage
    let screenSize: CGSize
    let scaleFactor: CGFloat
    let windows: [DetectedWindowRect]

    /// Converts a screen-local SwiftUI top-left rect into AppKit global screen coordinates.
    func globalAppKitRect(for localRect: CGRect) -> NSRect {
        NSRect(
            x: screen.frame.origin.x + localRect.origin.x,
            y: screen.frame.maxY - localRect.maxY,
            width: localRect.width,
            height: localRect.height
        )
    }

    /// Samples the RGB hex color at a screen-local SwiftUI point.
    func hexColor(at localPoint: CGPoint) -> (hex: String, color: Color)? {
        let px = Int(localPoint.x * CGFloat(cgImage.width) / max(screenSize.width, 1))
        let py = Int(localPoint.y * CGFloat(cgImage.height) / max(screenSize.height, 1))
        guard px >= 0, py >= 0, px < cgImage.width, py < cgImage.height else { return nil }
        guard let pixelImage = cgImage.cropping(to: CGRect(x: px, y: py, width: 1, height: 1)) else { return nil }
        var rgba = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(pixelImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let r = rgba[0], g = rgba[1], b = rgba[2]
        let hex = String(format: "#%02X%02X%02X", r, g, b)
        let color = Color(red: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0)
        return (hex, color)
    }
}

enum ScreenshotError: LocalizedError {
    case permissionDenied
    case displayNotFound
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "需要“屏幕录制”权限才能截屏。请在“系统设置 → 隐私与安全性 → 屏幕录制”中允许 PAS 后重试。"
        case .displayNotFound:
            return "未检测到可截取的显示器。"
        case .captureFailed(let reason):
            return "截屏失败：\(reason)"
        }
    }
}

enum ScreenshotService {
    static var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    static func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    static func openScreenRecordingSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }

    @MainActor
    static func activeScreen() -> NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    @MainActor
    static func captureActiveScreen() async throws -> CapturedScreen {
        guard hasScreenRecordingPermission else {
            _ = requestScreenRecordingPermission()
            throw ScreenshotError.permissionDenied
        }

        guard let screen = activeScreen(),
              let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
            throw ScreenshotError.displayNotFound
        }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw ScreenshotError.captureFailed(error.localizedDescription)
        }

        guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
            throw ScreenshotError.displayNotFound
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excludedWindows = content.windows.filter { $0.owningApplication?.processID == ownPID }
        let filter = SCContentFilter(display: scDisplay, excludingWindows: excludedWindows)

        let scale = max(screen.backingScaleFactor, 1.0)
        let config = SCStreamConfiguration()
        config.width = Int(screen.frame.width * scale)
        config.height = Int(screen.frame.height * scale)
        config.scalesToFit = false
        config.showsCursor = false

        let cgImage: CGImage
        do {
            cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            throw ScreenshotError.captureFailed(error.localizedDescription)
        }

        let nsImage = NSImage(cgImage: cgImage, size: screen.frame.size)
        let windows = detectWindows(on: screen, excludingPID: ownPID)

        return CapturedScreen(
            screen: screen,
            cgImage: cgImage,
            nsImage: nsImage,
            screenSize: screen.frame.size,
            scaleFactor: scale,
            windows: windows
        )
    }

    @MainActor
    static func detectWindows(on screen: NSScreen, excludingPID: pid_t) -> [DetectedWindowRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let screenBounds = CGRect(origin: .zero, size: screen.frame.size)
        var results: [DetectedWindowRect] = []

        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != excludingPID,
                  let windowID = info[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict),
                  cgRect.width >= 30, cgRect.height >= 30 else { continue }

            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1.0
            guard alpha > 0.05 else { continue }

            // Convert Quartz top-left global rect -> AppKit bottom-left global rect -> screen-local SwiftUI top-left rect
            let nsY = primaryHeight - cgRect.origin.y - cgRect.height
            let nsRect = CGRect(x: cgRect.origin.x, y: nsY, width: cgRect.width, height: cgRect.height)
            let localRect = CGRect(
                x: nsRect.origin.x - screen.frame.origin.x,
                y: screen.frame.maxY - nsRect.maxY,
                width: nsRect.width,
                height: nsRect.height
            ).intersection(screenBounds)

            guard !localRect.isNull, localRect.width >= 30, localRect.height >= 30 else { continue }
            let owner = (info[kCGWindowOwnerName as String] as? String) ?? ""
            results.append(DetectedWindowRect(id: windowID, ownerName: owner, rect: localRect))
        }
        return results
    }

    /// Renders the cropped Retina image with all annotations baked in.
    static func renderCroppedImage(
        from sourceImage: CGImage,
        screenSize: CGSize,
        cropRect: CGRect,
        annotations: [ScreenshotAnnotation]
    ) -> CGImage? {
        let clampedCrop = cropRect.standardized.intersection(CGRect(origin: .zero, size: screenSize))
        guard !clampedCrop.isNull, clampedCrop.width >= 2, clampedCrop.height >= 2 else { return nil }

        let scaleX = CGFloat(sourceImage.width) / max(screenSize.width, 1)
        let scaleY = CGFloat(sourceImage.height) / max(screenSize.height, 1)

        let pixelRect = CGRect(
            x: (clampedCrop.minX * scaleX).rounded(),
            y: (clampedCrop.minY * scaleY).rounded(),
            width: max(1, (clampedCrop.width * scaleX).rounded()),
            height: max(1, (clampedCrop.height * scaleY).rounded())
        ).intersection(CGRect(x: 0, y: 0, width: sourceImage.width, height: sourceImage.height))

        guard !pixelRect.isNull, let baseCrop = sourceImage.cropping(to: pixelRect) else { return nil }
        guard !annotations.isEmpty else { return baseCrop }

        let outW = baseCrop.width
        let outH = baseCrop.height
        let colorSpace = baseCrop.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return baseCrop }

        ctx.draw(baseCrop, in: CGRect(x: 0, y: 0, width: outW, height: outH))

        // First apply mosaics directly in pixel coordinates
        for annotation in annotations {
            if case .mosaic(_, let rawRect, let blockSize) = annotation {
                let local = rawRect.standardized.offsetBy(dx: -clampedCrop.minX, dy: -clampedCrop.minY)
                let mosaicPx = CGRect(
                    x: (local.minX * scaleX).rounded(),
                    y: (local.minY * scaleY).rounded(),
                    width: (local.width * scaleX).rounded(),
                    height: (local.height * scaleY).rounded()
                ).intersection(CGRect(x: 0, y: 0, width: outW, height: outH))

                guard !mosaicPx.isNull, mosaicPx.width >= 2, mosaicPx.height >= 2,
                      let patch = baseCrop.cropping(to: mosaicPx) else { continue }

                let cell = max(4, blockSize * scaleX)
                let tinyW = max(1, Int((mosaicPx.width / cell).rounded()))
                let tinyH = max(1, Int((mosaicPx.height / cell).rounded()))
                if let tinyCtx = CGContext(
                    data: nil,
                    width: tinyW,
                    height: tinyH,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) {
                    tinyCtx.interpolationQuality = .low
                    tinyCtx.draw(patch, in: CGRect(x: 0, y: 0, width: tinyW, height: tinyH))
                    if let pixelated = tinyCtx.makeImage() {
                        ctx.saveGState()
                        ctx.interpolationQuality = .none
                        // Convert top-left mosaicPx to CGContext bottom-left Y
                        let drawRect = CGRect(
                            x: mosaicPx.minX,
                            y: CGFloat(outH) - mosaicPx.maxY,
                            width: mosaicPx.width,
                            height: mosaicPx.height
                        )
                        ctx.draw(pixelated, in: drawRect)
                        ctx.restoreGState()
                    }
                }
            }
        }

        // Now draw vector shapes & text in flipped logical coordinates relative to clampedCrop.origin
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(outH))
        ctx.scaleBy(x: scaleX, y: -scaleY)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        for annotation in annotations {
            switch annotation {
            case .rectangle(_, let rect, let color, let lw):
                let local = rect.standardized.offsetBy(dx: -clampedCrop.minX, dy: -clampedCrop.minY)
                ctx.setStrokeColor(color.nsColor.cgColor)
                ctx.setLineWidth(lw)
                let path = CGPath(roundedRect: local, cornerWidth: 3, cornerHeight: 3, transform: nil)
                ctx.addPath(path)
                ctx.strokePath()

            case .ellipse(_, let rect, let color, let lw):
                let local = rect.standardized.offsetBy(dx: -clampedCrop.minX, dy: -clampedCrop.minY)
                ctx.setStrokeColor(color.nsColor.cgColor)
                ctx.setLineWidth(lw)
                ctx.strokeEllipse(in: local)

            case .arrow(_, let start, let end, let color, let lw):
                let s = CGPoint(x: start.x - clampedCrop.minX, y: start.y - clampedCrop.minY)
                let e = CGPoint(x: end.x - clampedCrop.minX, y: end.y - clampedCrop.minY)
                drawArrow(in: ctx, from: s, to: e, color: color.nsColor.cgColor, lineWidth: lw)

            case .pen(_, let points, let color, let lw):
                guard !points.isEmpty else { continue }
                let localPts = points.map { CGPoint(x: $0.x - clampedCrop.minX, y: $0.y - clampedCrop.minY) }
                ctx.setStrokeColor(color.nsColor.cgColor)
                ctx.setFillColor(color.nsColor.cgColor)
                ctx.setLineWidth(lw)
                if localPts.count == 1 {
                    let p = localPts[0]
                    ctx.fillEllipse(in: CGRect(x: p.x - lw * 0.5, y: p.y - lw * 0.5, width: lw, height: lw))
                } else {
                    ctx.beginPath()
                    ctx.move(to: localPts[0])
                    for i in 1..<localPts.count {
                        let prev = localPts[i - 1]
                        let curr = localPts[i]
                        let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                        ctx.addQuadCurve(to: mid, control: prev)
                    }
                    if let last = localPts.last { ctx.addLine(to: last) }
                    ctx.strokePath()
                }

            case .text(_, let origin, let content, let color, let fontSize):
                guard !content.isEmpty else { continue }
                let localOrigin = CGPoint(x: origin.x - clampedCrop.minX, y: origin.y - clampedCrop.minY)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
                let shadow = NSShadow()
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.75)
                shadow.shadowOffset = NSSize(width: 0, height: -1)
                shadow.shadowBlurRadius = 3
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                    .foregroundColor: color.nsColor,
                    .shadow: shadow
                ]
                (content as NSString).draw(at: localOrigin, withAttributes: attrs)
                NSGraphicsContext.restoreGraphicsState()

            case .mosaic:
                break
            }
        }

        ctx.restoreGState()
        return ctx.makeImage() ?? baseCrop
    }

    static func drawArrow(in ctx: CGContext, from start: CGPoint, to end: CGPoint, color: CGColor, lineWidth: CGFloat) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 2 else { return }

        let headLength = max(12, lineWidth * 4.2)
        let headAngle: CGFloat = .pi / 6
        let angle = atan2(dy, dx)

        let shaftEnd = CGPoint(
            x: end.x - cos(angle) * headLength * 0.65,
            y: end.y - sin(angle) * headLength * 0.65
        )

        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(lineWidth)
        ctx.beginPath()
        ctx.move(to: start)
        ctx.addLine(to: shaftEnd)
        ctx.strokePath()

        let p1 = CGPoint(
            x: end.x - headLength * cos(angle - headAngle),
            y: end.y - headLength * sin(angle - headAngle)
        )
        let p2 = CGPoint(
            x: end.x - headLength * cos(angle + headAngle),
            y: end.y - headLength * sin(angle + headAngle)
        )
        ctx.beginPath()
        ctx.move(to: end)
        ctx.addLine(to: p1)
        ctx.addLine(to: p2)
        ctx.closePath()
        ctx.fillPath()
    }

    static func pngData(from cgImage: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
    }

    @discardableResult
    static func copyToPasteboard(_ cgImage: CGImage) -> Bool {
        guard let data = pngData(from: cgImage) else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setData(data, forType: .png)
    }

    @MainActor
    @discardableResult
    static func savePNGWithPanel(_ cgImage: CGImage, defaultFileName: String? = nil) -> URL? {
        guard let data = pngData(from: cgImage) else { return nil }
        let panel = NSSavePanel()
        panel.title = "保存截屏"
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = defaultFileName ?? defaultTimestampedFileName()
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        panel.canCreateDirectories = true
        panel.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    @discardableResult
    static func quickSaveToDesktop(_ cgImage: CGImage) -> URL? {
        guard let data = pngData(from: cgImage),
              let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else { return nil }
        let url = desktop.appendingPathComponent(defaultTimestampedFileName())
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    static func defaultTimestampedFileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "PAS-Screenshot-\(formatter.string(from: date)).png"
    }

    /// Runs on-device Apple Vision OCR (Simplified Chinese + English).
    static func recognizeText(in cgImage: CGImage) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["zh-Hans", "en-US"]
                request.usesLanguageCorrection = true

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                    let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(returning: joined.isEmpty ? nil : joined)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
