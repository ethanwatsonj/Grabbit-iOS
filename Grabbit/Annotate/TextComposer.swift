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
                textField(in: frame)
            }
            .coordinateSpace(name: "textStage")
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
                                    .font(style.swiftUIFont(size: style == .script ? 16 : 15))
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
        .background(DesignTokens.Color.surface)
    }

    private func textField(in frame: CGRect) -> some View {
        let ink = Color(hex: TextMarkupDrawing.foregroundHex(color: color, background: backgroundStyle))
        let horizontalPad: CGFloat = backgroundStyle == .none ? 8 : 16
        let verticalPad: CGFloat = backgroundStyle == .none ? 4 : 8
        let field = TextField(
            "Add text",
            text: $text,
            prompt: Text("Add text").foregroundStyle(.white.opacity(0.55)),
            axis: .vertical
        )
        .focused($focused)
        .font(fontStyle.swiftUIFont(size: 32))
        .foregroundStyle(ink)
        .multilineTextAlignment(alignment.swiftUI)
        .tint(ink)
        .padding(.horizontal, horizontalPad)
        .padding(.vertical, verticalPad)

        return field
            .background { textBackdrop }
            .shadow(color: backgroundStyle == .none ? outline : .clear, radius: 1.5, y: 0)
            .frame(width: max(frame.width * 0.86, 40))
            .position(x: frame.minX + anchor.x * frame.width, y: frame.minY + anchor.y * frame.height)
            .highPriorityGesture(drag(in: frame))
    }

    @ViewBuilder
    private var textBackdrop: some View {
        if backgroundStyle != .none {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(hex: color).opacity(backgroundStyle == .highlight ? 0.78 : 1))
        }
    }

    private var outline: Color {
        TextMarkupDrawing.isLight(color) ? Color.black.opacity(0.85) : Color.white.opacity(0.9)
    }

    private func drag(in frame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named("textStage"))
            .onChanged { value in
                guard frame.width > 1, frame.height > 1 else { return }
                let x = (value.location.x - frame.minX) / frame.width
                let y = (value.location.y - frame.minY) / frame.height
                anchor = CGPoint(x: min(max(x, 0.08), 0.92), y: min(max(y, 0.08), 0.92))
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
