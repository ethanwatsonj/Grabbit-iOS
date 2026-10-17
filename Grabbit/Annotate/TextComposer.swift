//
//  TextComposer.swift
//  Grabbit
//

import SwiftUI

struct TextStageSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

private struct TextControlsHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct TextFieldSizeKey: PreferenceKey {
    static var defaultValue: CGSize = CGSize(width: 40, height: 44)
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

struct TextComposer<Backdrop: View>: View {
    @Binding var text: String
    @Binding var color: UInt32
    @Binding var fontStyle: TextFontStyle
    @Binding var alignment: TextAlignmentStyle
    @Binding var backgroundStyle: TextBackgroundStyle
    @Binding var anchor: CGPoint
    var imageSize: CGSize?
    var fillsBounds: Bool
    @ViewBuilder var backdrop: () -> Backdrop

    @FocusState private var focused: Bool
    @State private var keyboardOverlap: CGFloat = 0
    @State private var bottomSafeInset: CGFloat = 0
    @State private var controlsHeight: CGFloat = 0
    @State private var fieldSize: CGSize = CGSize(width: 40, height: 44)
    /// While editing, show the text in the visible area without changing where it is placed.
    @State private var previewingPlacement = true

    var body: some View {
        ZStack(alignment: .bottom) {
            stage
            controls
                .padding(.bottom, max(0, keyboardOverlap - bottomSafeInset))
        }
        .background(DesignTokens.Color.background)
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
            let overlap = Self.keyboardOverlap(from: notification)
            let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
            withAnimation(.easeOut(duration: duration)) {
                keyboardOverlap = overlap
            }
        }
        .onAppear {
            bottomSafeInset = Self.windowBottomInset
            focused = true
        }
    }

    /// Distance from the bottom of the screen to the top of the keyboard. Zero when the keyboard is offscreen.
    private static func keyboardOverlap(from notification: Notification) -> CGFloat {
        guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return 0 }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let screenHeight = scenes.first?.screen.bounds.height ?? 0
        guard screenHeight > 0 else { return 0 }
        return max(0, screenHeight - frame.minY)
    }

    /// Home-indicator inset. The window inset stays stable while the keyboard is visible.
    private static var windowBottomInset: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        return window?.safeAreaInsets.bottom ?? 0
    }

    private var stage: some View {
        GeometryReader { geo in
            let frame = contentFrame(in: geo.size)
            ZStack {
                Color.black
                backdrop()
                    .frame(width: geo.size.width, height: geo.size.height)
                Color.black.opacity(0.28)
                // Clip to the image so text can't sit in the letterbox.
                Color.clear
                    .frame(width: frame.width, height: frame.height)
                    .overlay {
                        textField(in: frame.size, stageSize: geo.size)
                    }
                    .clipped()
                    .position(x: frame.midX, y: frame.midY)
                    .coordinateSpace(name: "textStage")
            }
            .preference(key: TextStageSizeKey.self, value: frame.size)
        }
    }

    private var controls: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                cycleButton(symbol: alignment.symbol) {
                    alignment = alignment.next
                }
                cycleButton(symbol: backgroundStyle.symbol) {
                    backgroundStyle = backgroundStyle.next
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(TextFontStyle.allCases) { style in
                            Button {
                                fontStyle = style
                            } label: {
                                Text(style.title)
                                    .font(style.swiftUIFont(size: style == .strong ? 16 : 15))
                                    .foregroundStyle(fontStyle == style ? DesignTokens.Color.surface : DesignTokens.Color.textPrimary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(fontStyle == style ? DesignTokens.Color.textPrimary : DesignTokens.Color.separator, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(TextMarkupDrawing.textColors, id: \.self) { hex in
                        Button {
                            color = hex
                        } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 26, height: 26)
                                .overlay {
                                    Circle().stroke(DesignTokens.Color.separator, lineWidth: 1)
                                }
                                .overlay {
                                    Circle()
                                        .stroke(DesignTokens.Color.textPrimary, lineWidth: color == hex ? 2.5 : 0)
                                        .padding(-3)
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: TextControlsHeightKey.self, value: proxy.size.height)
            }
        }
        .onPreferenceChange(TextControlsHeightKey.self) { controlsHeight = $0 }
    }

    private func textField(in size: CGSize, stageSize: CGSize) -> some View {
        let ink = Color(hex: TextMarkupDrawing.foregroundHex(color: color, background: backgroundStyle))
        // Match bake-time size + insets so editing isn't clipped relative to the placed mark.
        let fontSize = TextMarkupDrawing.fontSize(canvasHeight: max(size.height, 1))
        let inset = TextMarkupDrawing.composerContentInset(
            fontSize: fontSize,
            background: backgroundStyle,
            font: fontStyle
        )
        let fieldWidth = max(size.width * 0.86, 40)
        let lineHeight = fontStyle.uiFont(size: fontSize).lineHeight
        let field = TextField(
            "Add text",
            text: $text,
            prompt: Text("Add text").foregroundStyle(.white.opacity(0.55)),
            axis: .vertical
        )
        .focused($focused)
        .font(fontStyle.swiftUIFont(size: fontSize))
        .foregroundStyle(ink)
        .multilineTextAlignment(alignment.swiftUI)
        .tint(ink)
        // Give the field its own vertical room so custom-font descenders aren't clipped
        // inside UITextField before SwiftUI padding is applied.
        .frame(minHeight: lineHeight * 1.15, alignment: .top)
        .padding(.top, inset.top)
        .padding(.bottom, inset.bottom)
        .padding(.leading, inset.leading)
        .padding(.trailing, inset.trailing)
        .fixedSize(horizontal: false, vertical: true)

        let shown = displayAnchor(in: size, stageSize: stageSize, fieldWidth: fieldWidth)
        return field
            .background { textBackdrop }
            .shadow(color: backgroundStyle == .none ? softHalo : .clear, radius: 1.5, y: 0)
            // TextField can't stroke glyphs; approximate outline while editing.
            .shadow(color: backgroundStyle == .outline ? hardOutline : .clear, radius: 0, x: 1.2, y: 0)
            .shadow(color: backgroundStyle == .outline ? hardOutline : .clear, radius: 0, x: -1.2, y: 0)
            .shadow(color: backgroundStyle == .outline ? hardOutline : .clear, radius: 0, x: 0, y: 1.2)
            .shadow(color: backgroundStyle == .outline ? hardOutline : .clear, radius: 0, x: 0, y: -1.2)
            .shadow(color: backgroundStyle == .outline ? hardOutline : .clear, radius: 0, x: 0.9, y: 0.9)
            .shadow(color: backgroundStyle == .outline ? hardOutline : .clear, radius: 0, x: -0.9, y: 0.9)
            .shadow(color: backgroundStyle == .outline ? hardOutline : .clear, radius: 0, x: 0.9, y: -0.9)
            .shadow(color: backgroundStyle == .outline ? hardOutline : .clear, radius: 0, x: -0.9, y: -0.9)
            .frame(width: fieldWidth, alignment: .topLeading)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: TextFieldSizeKey.self, value: proxy.size)
                }
            }
            .onPreferenceChange(TextFieldSizeKey.self) { fieldSize = $0 }
            .position(x: shown.x * size.width, y: shown.y * size.height)
            .animation(previewingPlacement ? .easeOut(duration: 0.25) : nil, value: keyboardOverlap)
            .animation(previewingPlacement ? .easeOut(duration: 0.25) : nil, value: controlsHeight)
            .highPriorityGesture(drag(in: size, fieldWidth: fieldWidth))
    }

    /// Vertical center of the area above the keyboard and settings, in normalized content coordinates.
    private func displayAnchor(in size: CGSize, stageSize: CGSize, fieldWidth: CGFloat) -> CGPoint {
        guard previewingPlacement, size.height > 1 else {
            return clampedAnchor(anchor, in: size, fieldWidth: fieldWidth, fieldHeight: fieldSize.height)
        }
        let bottomInset = controlsHeight + max(0, keyboardOverlap - bottomSafeInset)
        // Stage is only the image frame now; map visible center from the full screen into image space.
        let imageTop = (stageSize.height - size.height) / 2
        let visibleCenterY = max(1, stageSize.height - bottomInset) / 2
        let normalizedY = (visibleCenterY - imageTop) / size.height
        return clampedAnchor(
            CGPoint(x: anchor.x, y: normalizedY),
            in: size,
            fieldWidth: fieldWidth,
            fieldHeight: fieldSize.height
        )
    }

    /// Keeps the text field fully inside the image bounds.
    private func clampedAnchor(_ point: CGPoint, in size: CGSize, fieldWidth: CGFloat, fieldHeight: CGFloat) -> CGPoint {
        let halfW = min(0.49, (fieldWidth / 2) / max(size.width, 1))
        let halfH = min(0.49, max(fieldHeight, 44) / 2 / max(size.height, 1))
        return CGPoint(
            x: min(max(point.x, halfW), 1 - halfW),
            y: min(max(point.y, halfH), 1 - halfH)
        )
    }

    @ViewBuilder
    private var textBackdrop: some View {
        if backgroundStyle == .highlight || backgroundStyle == .solid {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(hex: color).opacity(backgroundStyle == .highlight ? 0.78 : 1))
        }
    }

    private var softHalo: Color {
        TextMarkupDrawing.isLight(color) ? Color.black.opacity(0.85) : Color.white.opacity(0.9)
    }

    private var hardOutline: Color {
        Color(hex: TextMarkupDrawing.outlineHex(forFill: color))
    }

    private func drag(in size: CGSize, fieldWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named("textStage"))
            .onChanged { value in
                guard size.width > 1, size.height > 1 else { return }
                previewingPlacement = false
                let proposed = CGPoint(
                    x: value.location.x / size.width,
                    y: value.location.y / size.height
                )
                anchor = clampedAnchor(proposed, in: size, fieldWidth: fieldWidth, fieldHeight: fieldSize.height)
            }
    }

    private func cycleButton(symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DesignTokens.Color.textPrimary)
                .frame(width: 36, height: 36)
                .background(DesignTokens.Color.separator, in: Circle())
        }
        .buttonStyle(.plain)
    }

    private func contentFrame(in size: CGSize) -> CGRect {
        guard !fillsBounds, let imageSize, imageSize.width > 0, imageSize.height > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        let scale = min(size.width / imageSize.width, size.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }
}
