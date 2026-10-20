//
//  Markup.swift
//  Grabbit
//

import CoreGraphics
import Foundation
import SwiftUI
import UIKit

nonisolated enum AnnotationTool: String, CaseIterable, Identifiable, Sendable {
    case select, spotlight, crop, text, emoji, zoom

    var id: String { rawValue }

    /// Crop is the only persistent mode; spotlight / sticker / text are insert actions.
    static let screenshotTools: [AnnotationTool] = [.crop, .spotlight, .emoji, .text]
    /// Zoom is the only persistent mode; text is an insert action.
    static let videoTools: [AnnotationTool] = [.zoom, .text]

    var symbol: String {
        switch self {
        case .select: return "lasso"
        case .spotlight: return "squareshape.dotted.squareshape"
        case .crop: return "crop"
        case .text: return "textformat"
        case .emoji: return "face.smiling"
        case .zoom: return "plus.magnifyingglass"
        }
    }

    var title: String {
        switch self {
        case .select: return "Select"
        case .spotlight: return "Spotlight"
        case .crop: return "Crop"
        case .text: return "Text"
        case .emoji: return "Sticker"
        case .zoom: return "Zoom"
        }
    }
}

struct AnnotationSnapshot: Equatable {
    var marks: [Markup]
    var selectedID: UUID?
    var image: UIImage? = nil

    static func == (lhs: AnnotationSnapshot, rhs: AnnotationSnapshot) -> Bool {
        lhs.marks == rhs.marks && lhs.selectedID == rhs.selectedID && lhs.image === rhs.image
    }
}

/// Floating trash control that appears near a held sticker, text, or spotlight.
struct AnnotationDeleteToast: View {
    var action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            Image(systemName: "trash.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DesignTokens.Color.danger)
                .frame(width: 48, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(DesignTokens.Color.surface, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(DesignTokens.Color.separator.opacity(0.6), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.14), radius: 8, y: 2)
        .accessibilityLabel("Delete")
    }
}

struct Markup: Identifiable, Equatable {
    var id = UUID()
    var kind: AnnotationTool
    /// Normalized rect, origin at the top-left of the image.
    var rect: CGRect
    var text: String = ""
    /// Remote Slackmoji image. Empty for Unicode stickers.
    var stickerURL: String = ""
    /// Radians, clockwise, around the rect's center in image space.
    var rotation: CGFloat = 0
    var color: UInt32 = 0xFFFFFF
    var fontStyle: String = TextFontStyle.sans.rawValue
    var textAlignment: String = TextAlignmentStyle.center.rawValue
    var textBackground: String = TextBackgroundStyle.none.rawValue
    /// Darkness of the area outside the spotlight. Shared across every spotlight on the image.
    var dimOpacity: CGFloat = SpotlightMetrics.dimDefault
    /// Gaussian blur, in image points, of the area outside the spotlight.
    var blurRadius: CGFloat = SpotlightMetrics.blurDefault
    var startTime: Double = 0
    var visibleDuration: Double = 2
    var zoomScale: CGFloat = 2

    func contains(_ point: CGPoint) -> Bool {
        rect.insetBy(dx: -0.02, dy: -0.02).contains(point)
    }

    func isVisible(at time: Double) -> Bool {
        time >= startTime && time <= startTime + visibleDuration
    }
}

extension CGRect {
    /// Keeps a normalized mark fully inside the unit image (no letterbox overhang).
    func clampedToUnitImage() -> CGRect {
        let width = min(max(width, 0), 1)
        let height = min(max(height, 0), 1)
        return CGRect(
            x: min(max(origin.x, 0), 1 - width),
            y: min(max(origin.y, 0), 1 - height),
            width: width,
            height: height
        )
    }
}

enum SpotlightMetrics {
    static let dimNotches: [CGFloat] = [0, 0.05, 0.15, 0.30, 0.60]
    static let blurNotches: [CGFloat] = [0, 1, 2, 5, 10]
    static let dimDefault: CGFloat = 0.30
    static let blurDefault: CGFloat = 5

    static func dimIndex(for value: CGFloat) -> Int {
        notchIndex(for: value, in: dimNotches, fallback: 3)
    }

    static func blurIndex(for value: CGFloat) -> Int {
        notchIndex(for: value, in: blurNotches, fallback: 3)
    }

    private static func notchIndex(for value: CGFloat, in notches: [CGFloat], fallback: Int) -> Int {
        let match = notches.enumerated().min { abs($0.element - value) < abs($1.element - value) }
        return match?.offset ?? fallback
    }
}

enum MarkupRenderer {
    static func flatten(image: UIImage, marks: [Markup], stickerImages: [String: UIImage] = [:]) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { context in
            let canvas = CGRect(origin: .zero, size: image.size)
            image.draw(in: canvas)
            let spots = marks.filter { $0.kind == .spotlight && $0.rect.width > 0.01 && $0.rect.height > 0.01 }
            drawSpotlightSuppression(spots, image: image, in: canvas, context: context.cgContext)
            for mark in marks where mark.kind == .text || mark.kind == .emoji {
                drawLabel(mark, in: image.size, stickerImages: stickerImages, context: context.cgContext)
            }
        }
    }

    static func cropped(_ image: UIImage, to normalized: CGRect) -> UIImage {
        let rect = pixelRect(normalized, in: image.size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        let renderer = UIGraphicsImageRenderer(size: rect.size, format: format)
        return renderer.image { _ in
            image.draw(at: CGPoint(x: -rect.origin.x, y: -rect.origin.y))
        }
    }

    static func pixelRect(_ normalized: CGRect, in size: CGSize) -> CGRect {
        CGRect(
            x: normalized.origin.x * size.width,
            y: normalized.origin.y * size.height,
            width: normalized.width * size.width,
            height: normalized.height * size.height
        )
    }

    static func aspectFit(_ imageSize: CGSize, in bounds: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    private static func drawLabel(_ mark: Markup, in size: CGSize, stickerImages: [String: UIImage], context: CGContext) {
        let rect = pixelRect(mark.rect, in: size)
        if mark.kind == .text {
            TextMarkupDrawing.drawFitting(mark, around: rect, canvasSize: size, context: context)
            return
        }
        context.saveGState()
        defer { context.restoreGState() }
        if mark.rotation != 0 {
            context.translateBy(x: rect.midX, y: rect.midY)
            context.rotate(by: mark.rotation)
            context.translateBy(x: -rect.midX, y: -rect.midY)
        }
        if !mark.stickerURL.isEmpty, let sticker = stickerImages[mark.stickerURL] ?? URL(string: mark.stickerURL).flatMap(SlackmojiImageCache.shared.cached) {
            sticker.draw(in: aspectFit(sticker.size, in: rect))
            return
        }
        let fontSize = max(22, min(rect.width, rect.height) * 0.78)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: fontSize),
            .paragraphStyle: paragraph,
        ]
        let attributed = NSAttributedString(string: mark.text, attributes: attributes)
        let textSize = attributed.boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        ).integral.size
        let drawRect = CGRect(
            x: rect.midX - textSize.width / 2,
            y: rect.midY - textSize.height / 2,
            width: textSize.width,
            height: textSize.height
        )
        attributed.draw(in: drawRect)
    }

    static func blurred(_ image: UIImage, radius: CGFloat) -> UIImage? {
        guard radius > 0, let ci = CIImage(image: image) else { return nil }
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius * image.scale, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage else { return nil }
        let cropped = output.cropped(to: ci.extent)
        guard let cg = ciContext.createCGImage(cropped, from: ci.extent) else { return nil }
        return UIImage(cgImage: cg, scale: image.scale, orientation: image.imageOrientation)
    }

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private static func drawSpotlightSuppression(_ spots: [Markup], image: UIImage, in canvas: CGRect, context: CGContext) {
        guard !spots.isEmpty else { return }
        let dim = spots.map(\.dimOpacity).max() ?? 0
        let blur = spots.map(\.blurRadius).max() ?? 0
        guard dim > 0 || blur > 0 else { return }
        context.saveGState()
        context.addRect(canvas)
        for spot in spots {
            context.addRect(pixelRect(spot.rect, in: image.size))
        }
        context.clip(using: .evenOdd)
        if blur > 0, let blurred = blurred(image, radius: blur) {
            blurred.draw(in: canvas)
        }
        if dim > 0 {
            context.setFillColor(UIColor.black.withAlphaComponent(dim).cgColor)
            context.fill(canvas)
        }
        context.restoreGState()
    }
}

enum TextFontStyle: String, CaseIterable, Identifiable {
    case sans, serif, mono, strong

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sans: "Geist"
        case .serif: "Lora"
        case .mono: "Mono"
        case .strong: "Impact"
        }
    }

    func uiFont(size: CGFloat) -> UIFont {
        switch self {
        case .sans:
            return UIFont(name: "Geist-Bold", size: size)
                ?? .systemFont(ofSize: size, weight: .bold)
        case .serif:
            if let lora = UIFont(name: "Lora-Bold", size: size) { return lora }
            let base = UIFont.systemFont(ofSize: size, weight: .bold)
            if let descriptor = base.fontDescriptor.withDesign(.serif) {
                return UIFont(descriptor: descriptor, size: size)
            }
            return base
        case .mono:
            return UIFont(name: "GeistMono-Bold", size: size)
                ?? .monospacedSystemFont(ofSize: size, weight: .bold)
        case .strong:
            // Impact isn't shipped on iOS; use it when present, else condensed black.
            return UIFont(name: "Impact", size: size)
                ?? .systemFont(ofSize: size, weight: .black, width: .condensed)
        }
    }

    func swiftUIFont(size: CGFloat) -> Font {
        switch self {
        case .sans:
            .custom("Geist-Bold", size: size)
        case .serif:
            .custom("Lora-Bold", size: size)
        case .mono:
            .custom("GeistMono-Bold", size: size)
        case .strong:
            if UIFont(name: "Impact", size: size) != nil {
                .custom("Impact", size: size)
            } else {
                .system(size: size, weight: .black)
            }
        }
    }
}

enum TextAlignmentStyle: String, CaseIterable, Identifiable {
    case left, center, right

    var id: String { rawValue }

    var ns: NSTextAlignment {
        switch self {
        case .left: .left
        case .center: .center
        case .right: .right
        }
    }

    var swiftUI: TextAlignment {
        switch self {
        case .left: .leading
        case .center: .center
        case .right: .trailing
        }
    }

    var symbol: String {
        switch self {
        case .left: "text.alignleft"
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        }
    }

    var next: TextAlignmentStyle {
        switch self {
        case .left: .center
        case .center: .right
        case .right: .left
        }
    }
}

enum TextBackgroundStyle: String, CaseIterable {
    case none, outline, highlight, solid

    var next: TextBackgroundStyle {
        switch self {
        case .none: .outline
        case .outline: .highlight
        case .highlight: .solid
        case .solid: .none
        }
    }

    var symbol: String {
        switch self {
        case .none: "character"
        case .outline: "a.circle"
        case .highlight: "character.textbox"
        case .solid: "a.square.fill"
        }
    }
}

extension Markup {
    var resolvedFont: TextFontStyle {
        if let style = TextFontStyle(rawValue: fontStyle) { return style }
        // Older annotation marks used Classic / Modern / Script / Typewriter.
        switch fontStyle {
        case "classic", "modern": return .sans
        case "script": return .serif
        case "typewriter": return .mono
        default: return .sans
        }
    }
    var resolvedAlignment: TextAlignmentStyle { TextAlignmentStyle(rawValue: textAlignment) ?? .center }
    var resolvedBackground: TextBackgroundStyle { TextBackgroundStyle(rawValue: textBackground) ?? .none }
}

enum TextMarkupDrawing {
    static let textColors: [UInt32] = [0xFFFFFF, 0x171717, 0xFF4A45, 0xFF8A38, 0xF0A800, 0x2EC87A, 0x00B4D4, 0x5080FF, 0x9D66F0, 0xF04E88]

    static func fontSize(canvasHeight: CGFloat) -> CGFloat {
        // Purely proportional so fitted rects stay valid when the composer stage and
        // annotation canvas use different absolute heights (letterboxed / chrome).
        max(1, canvasHeight * 0.052)
    }

    static func foregroundHex(color: UInt32, background: TextBackgroundStyle) -> UInt32 {
        switch background {
        case .none, .outline:
            return color
        case .highlight, .solid:
            return isLight(color) ? 0x171717 : 0xFFFFFF
        }
    }

    /// Black or white stroke that contrasts with the fill color.
    static func outlineHex(forFill color: UInt32) -> UInt32 {
        isLight(color) ? 0x171717 : 0xFFFFFF
    }

    /// Composer padding that matches bake-time layout insets + glyph bleed.
    static func composerContentInset(
        fontSize: CGFloat,
        background: TextBackgroundStyle,
        font: TextFontStyle
    ) -> EdgeInsets {
        let pad = padding(background: background, fontSize: fontSize)
        let bleed = glyphBleed(fontSize: fontSize, background: background, font: font)
        return EdgeInsets(
            top: pad.top + bleed,
            leading: pad.left + bleed,
            bottom: pad.bottom + bleed,
            trailing: pad.right + bleed
        )
    }

    static func isLight(_ hex: UInt32) -> Bool {
        let red = Double((hex >> 16) & 0xFF)
        let green = Double((hex >> 8) & 0xFF)
        let blue = Double(hex & 0xFF)
        return (0.299 * red + 0.587 * green + 0.114 * blue) > 170
    }

    static func fittedRect(
        text: String,
        color: UInt32,
        font: TextFontStyle,
        alignment: TextAlignmentStyle,
        background: TextBackgroundStyle,
        anchor: CGPoint,
        canvasSize: CGSize
    ) -> CGRect {
        guard canvasSize.width > 1, canvasSize.height > 1 else {
            return CGRect(x: 0.2, y: 0.4, width: 0.6, height: 0.1)
        }
        var probe = Markup(kind: .text, rect: .zero, text: text, color: color)
        probe.fontStyle = font.rawValue
        probe.textAlignment = alignment.rawValue
        probe.textBackground = background.rawValue
        let size = measuredSize(text: text, mark: probe, fontSize: fontSize(canvasHeight: canvasSize.height), maxWidth: canvasSize.width * 0.86)
        let width = min(0.96, max(0.12, size.width / canvasSize.width))
        let height = min(0.96, max(0.05, size.height / canvasSize.height))
        return CGRect(
            x: anchor.x - width / 2,
            y: anchor.y - height / 2,
            width: width,
            height: height
        ).clampedToUnitImage()
    }

    static func image(
        for mark: Markup,
        displaySize: CGSize,
        canvasHeight: CGFloat,
        maxTextWidth: CGFloat? = nil
    ) -> UIImage? {
        guard displaySize.width > 1, displaySize.height > 1 else { return nil }
        let trimmed = mark.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fontSize = fontSize(canvasHeight: canvasHeight)
        // Remeasure at the current canvas height so a tight stored rect can't clip glyphs
        // when fonts/outline need more room than the original fit baked in.
        // Prefer the canvas text width for wrapping so lines don't reflow tighter than fit time.
        let measureWidth = max(displaySize.width, maxTextWidth ?? displaySize.width)
        let measured = measuredSize(text: trimmed, mark: mark, fontSize: fontSize, maxWidth: measureWidth)
        let size = CGSize(
            width: max(displaySize.width, ceil(measured.width)),
            height: max(displaySize.height, ceil(measured.height))
        )
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            draw(mark, in: CGRect(origin: .zero, size: size), canvasHeight: canvasHeight, context: context.cgContext)
        }
    }

    /// Centers a possibly-expanded text bitmap on the mark's layout rect.
    static func centeredDrawRect(markRect: CGRect, renderedSize: CGSize) -> CGRect {
        CGRect(
            x: markRect.midX - renderedSize.width / 2,
            y: markRect.midY - renderedSize.height / 2,
            width: renderedSize.width,
            height: renderedSize.height
        )
    }

    /// Draw text into a rect that is at least large enough for the current font metrics,
    /// centered on `markRect` so tight stored marks don't clip on screen or export.
    static func drawFitting(
        _ mark: Markup,
        around markRect: CGRect,
        canvasSize: CGSize,
        context: CGContext
    ) {
        let trimmed = mark.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, canvasSize.width > 1, canvasSize.height > 1 else {
            draw(mark, in: markRect, canvasHeight: canvasSize.height, context: context)
            return
        }
        let fontSize = fontSize(canvasHeight: canvasSize.height)
        let measured = measuredSize(
            text: trimmed,
            mark: mark,
            fontSize: fontSize,
            maxWidth: max(markRect.width, canvasSize.width * 0.86)
        )
        let size = CGSize(
            width: max(markRect.width, ceil(measured.width)),
            height: max(markRect.height, ceil(measured.height))
        )
        draw(mark, in: centeredDrawRect(markRect: markRect, renderedSize: size), canvasHeight: canvasSize.height, context: context)
    }

    static func draw(_ mark: Markup, in rect: CGRect, canvasHeight: CGFloat, context: CGContext) {
        let trimmed = mark.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let fontSize = fontSize(canvasHeight: canvasHeight)
        let background = mark.resolvedBackground
        let inset = padding(background: background, fontSize: fontSize)
        let bleed = glyphBleed(fontSize: fontSize, background: background, font: mark.resolvedFont)
        if background == .highlight || background == .solid {
            let alpha: CGFloat = background == .highlight ? 0.78 : 1
            context.saveGState()
            UIColor(hex: mark.color).withAlphaComponent(alpha).setFill()
            let radius = min(rect.height / 2, fontSize * 0.34)
            UIBezierPath(roundedRect: rect, cornerRadius: radius).fill()
            context.restoreGState()
        }

        // Keep bleed outside the layout rect so descenders, side-bearings, and outline
        // shadows aren't clipped by the bitmap or by `draw(with:)`.
        let textRect = rect.insetBy(dx: inset.left + bleed, dy: inset.top + bleed)
        let drawOptions: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        if background == .outline {
            // Stroke first (black or white), then fill with the chosen color.
            let stroked = outlinedAttributedString(trimmed, mark: mark, fontSize: fontSize, strokeOnly: true)
            stroked.draw(with: textRect, options: drawOptions, context: nil)
            let filled = attributedString(trimmed, mark: mark, fontSize: fontSize)
            filled.draw(with: textRect, options: drawOptions, context: nil)
            return
        }

        let attributed = attributedString(trimmed, mark: mark, fontSize: fontSize)
        if background == .none {
            context.saveGState()
            context.setShadow(offset: .zero, blur: outlineBlur(fontSize: fontSize), color: softHaloColor(for: mark.color).cgColor)
            attributed.draw(with: textRect, options: drawOptions, context: nil)
            context.restoreGState()
        }
        attributed.draw(with: textRect, options: drawOptions, context: nil)
    }

    private static func measuredSize(text: String, mark: Markup, fontSize: CGFloat, maxWidth: CGFloat) -> CGSize {
        let inset = padding(background: mark.resolvedBackground, fontSize: fontSize)
        let bleed = glyphBleed(fontSize: fontSize, background: mark.resolvedBackground, font: mark.resolvedFont)
        let textMax = max(24, maxWidth - inset.left - inset.right - bleed * 2)
        // Prefer the outline stroke string when measuring so hard outlines aren't clipped.
        let probe = measuringString(text, mark: mark, fontSize: fontSize)
        let bounds = probe.boundingRect(
            with: CGSize(width: textMax, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        // `boundingRect` under-reports glyph overhang (Impact side-bearings, descenders) and
        // ignores soft halo / hard outline extent, so pad width and height explicitly.
        let width = min(maxWidth, ceil(bounds.width) + inset.left + inset.right + bleed * 2)
        let height = ceil(bounds.height) + inset.top + inset.bottom + bleed * 2
        return CGSize(width: max(width, fontSize), height: max(height, fontSize))
    }

    private static func measuringString(_ text: String, mark: Markup, fontSize: CGFloat) -> NSAttributedString {
        if mark.resolvedBackground == .outline {
            return outlinedAttributedString(text, mark: mark, fontSize: fontSize, strokeOnly: true)
        }
        return attributedString(text, mark: mark, fontSize: fontSize)
    }

    private static func attributedString(_ text: String, mark: Markup, fontSize: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = mark.resolvedAlignment.ns
        paragraph.lineBreakMode = .byWordWrapping
        let color = UIColor(hex: foregroundHex(color: mark.color, background: mark.resolvedBackground))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: mark.resolvedFont.uiFont(size: fontSize),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ]
        return NSAttributedString(string: text, attributes: attributes)
    }

    /// Glyph stroke in contrasting black or white. Positive strokeWidth is stroke-only.
    private static func outlinedAttributedString(
        _ text: String,
        mark: Markup,
        fontSize: CGFloat,
        strokeOnly: Bool
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = mark.resolvedAlignment.ns
        paragraph.lineBreakMode = .byWordWrapping
        let stroke = UIColor(hex: outlineHex(forFill: mark.color))
        // Percentage of point size; ~8% reads as a clear meme-style outline.
        let width = strokeOnly ? 8 : -8
        let attributes: [NSAttributedString.Key: Any] = [
            .font: mark.resolvedFont.uiFont(size: fontSize),
            .foregroundColor: stroke,
            .strokeColor: stroke,
            .strokeWidth: width,
            .paragraphStyle: paragraph,
        ]
        return NSAttributedString(string: text, attributes: attributes)
    }

    private static func padding(background: TextBackgroundStyle, fontSize: CGFloat) -> UIEdgeInsets {
        switch background {
        case .none:
            UIEdgeInsets(top: fontSize * 0.12, left: fontSize * 0.16, bottom: fontSize * 0.12, right: fontSize * 0.16)
        case .outline:
            UIEdgeInsets(top: fontSize * 0.22, left: fontSize * 0.28, bottom: fontSize * 0.22, right: fontSize * 0.28)
        case .highlight, .solid:
            UIEdgeInsets(top: fontSize * 0.2, left: fontSize * 0.42, bottom: fontSize * 0.2, right: fontSize * 0.42)
        }
    }

    /// Extra margin past `boundingRect` for glyph overhang, soft halo, or hard outline stroke.
    private static func glyphBleed(fontSize: CGFloat, background: TextBackgroundStyle, font: TextFontStyle) -> CGFloat {
        // Impact / condensed black and Lora need more side-bearing room than Geist.
        let overhang: CGFloat
        switch font {
        case .strong: overhang = fontSize * 0.38
        case .serif: overhang = fontSize * 0.30
        case .mono: overhang = fontSize * 0.24
        case .sans: overhang = fontSize * 0.26
        }
        switch background {
        case .none:
            return overhang + outlineBlur(fontSize: fontSize)
        case .outline:
            // Stroke is ~8% of point size and centered on the path; keep a full side free.
            return overhang + fontSize * 0.22
        case .highlight, .solid:
            return overhang
        }
    }

    private static func outlineBlur(fontSize: CGFloat) -> CGFloat {
        max(2, fontSize * 0.12)
    }

    private static func softHaloColor(for hex: UInt32) -> UIColor {
        isLight(hex) ? UIColor.black.withAlphaComponent(0.85) : UIColor.white.withAlphaComponent(0.9)
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        let red = CGFloat((hex >> 16) & 0xFF) / 255
        let green = CGFloat((hex >> 8) & 0xFF) / 255
        let blue = CGFloat(hex & 0xFF) / 255
        self.init(red: red, green: green, blue: blue, alpha: 1)
    }
}
