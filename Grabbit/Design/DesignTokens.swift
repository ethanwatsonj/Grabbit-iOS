//
//  DesignTokens.swift
//  Grabbit
//
//  SwiftUI colors copied from the Mac palette. Neutral surfaces, primary sky #8ECCFA ramped as Palette.blue.
//  Surfaces and text follow the system light or dark appearance.
//

import CoreText
import SwiftUI
import UIKit

enum DesignTokens {
    enum Radius {
        static let sm: CGFloat = 4
        static let md: CGFloat = 8
        static let lg: CGFloat = 12
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    enum Palette {
        static let neutral: [UInt32] = [
            0xFAFAFA, 0xF5F5F5, 0xEBEBEB, 0xE0E0E0, 0xA1A1A1,
            0x737373, 0x525252, 0x424242, 0x2A2A2A, 0x171717,
        ]
        /// Tints and shades of the brand sky. Step 2 is the primary swatch, #8ECCFA.
        static let blue: [UInt32] = [
            0xE9F5FE, 0xD4ECFF, 0x8ECCFA, 0x6AAEE0, 0x589AC9,
            0x4D88B3, 0x3D6F93, 0x305671, 0x213B4E, 0x12212C,
        ]
        static let clay: [UInt32] = [
            0xFFF5F2, 0xFFE7E0, 0xFFCFC2, 0xFFAA90, 0xFF7D57,
            0xF5532E, 0xE23C1C, 0xB72E14, 0x8A220F, 0x4C1309,
        ]
        static let tomato: UInt32 = 0xFF4A45
        static let tangerine: UInt32 = 0xFF8A38
        static let gold: UInt32 = 0xF0A800
        static let sage: UInt32 = 0x2EC87A
        static let peacock: UInt32 = 0x00B4D4
        static let grape: UInt32 = 0x9D66F0
        static let flamingo: UInt32 = 0xF04E88

        static let annotation: [UInt32] = [
            0xFF4A45, 0xFF8A38, 0xF0A800, 0x2EC87A, 0x00B4D4, 0x5080FF, 0x9D66F0, 0xF04E88,
        ]
    }

    enum Color {
        static let background = adaptive(light: Palette.neutral[1], dark: Palette.neutral[9])
        static let surface = adaptive(light: Palette.neutral[0], dark: Palette.neutral[8])
        /// Reading text. Light hsl(0 0% 13%), dark is the inverse hsl(0 0% 87%).
        static let textPrimary = adaptive(light: 0x212121, dark: 0xDEDEDE)
        /// Metadata. Light hsl(0 0% 30%), dark is the inverse hsl(0 0% 70%).
        static let textSecondary = adaptive(light: 0x4D4D4D, dark: 0xB3B3B3)
        /// Brand sky, Palette.blue step 2.
        static let primary = SwiftUI.Color(hex: Palette.blue[2])
        static let primaryBright = SwiftUI.Color(hex: Palette.blue[2])
        /// Dark label: the sky fill is too light for white text.
        static let textOnPrimary = adaptive(light: Palette.neutral[9], dark: Palette.neutral[9])
        static let separator = adaptive(light: Palette.neutral[3], dark: Palette.neutral[7])
        static let danger = SwiftUI.Color(hex: Palette.tomato)
        /// Field fill sitting on a surface drawer.
        static let field = adaptive(light: Palette.neutral[1], dark: Palette.neutral[9])

        /// Locked to a known scheme. Use when chrome sits over materials or scroll content;
        /// dynamic UIColors can flip if the host samples what is behind the bar.
        static func background(_ scheme: ColorScheme) -> SwiftUI.Color {
            fixed(light: Palette.neutral[1], dark: Palette.neutral[9], scheme)
        }
        static func surface(_ scheme: ColorScheme) -> SwiftUI.Color {
            fixed(light: Palette.neutral[0], dark: Palette.neutral[8], scheme)
        }
        static func textPrimary(_ scheme: ColorScheme) -> SwiftUI.Color {
            fixed(light: 0x212121, dark: 0xDEDEDE, scheme)
        }
        static func textSecondary(_ scheme: ColorScheme) -> SwiftUI.Color {
            fixed(light: 0x4D4D4D, dark: 0xB3B3B3, scheme)
        }
        static func separator(_ scheme: ColorScheme) -> SwiftUI.Color {
            fixed(light: Palette.neutral[3], dark: Palette.neutral[7], scheme)
        }

        private static func adaptive(light: UInt32, dark: UInt32) -> SwiftUI.Color {
            SwiftUI.Color(uiColor: UIColor { traits in
                UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
            })
        }

        private static func fixed(light: UInt32, dark: UInt32, _ scheme: ColorScheme) -> SwiftUI.Color {
            SwiftUI.Color(hex: scheme == .dark ? dark : light)
        }
    }

    enum Typography {
        enum Weight {
            case regular, medium, semibold, bold
        }

        static func registerBundledFonts() {
            let names = [
                "Geist-Regular", "Geist-Medium", "Geist-SemiBold", "Geist-Bold",
                "GeistMono-Regular", "GeistMono-SemiBold", "GeistMono-Bold",
                "Lora-SemiBold", "Lora-Bold",
            ]
            for name in names {
                if UIFont(name: name, size: 12) != nil { continue }
                let url = Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
                    ?? Bundle.main.url(forResource: name, withExtension: "ttf")
                guard let url else { continue }
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }

        static let caption = font(size: 11, weight: .medium)
        static let label = font(size: 13, weight: .medium)
        static let body = font(size: 16, weight: .medium)
        static let title = font(size: 18, weight: .semibold)
        static let button = font(size: 15, weight: .semibold)

        static func font(size: CGFloat, weight: Weight = .regular) -> Font {
            Font.custom(postScriptName(for: weight), size: size)
        }

        private static func postScriptName(for weight: Weight) -> String {
            switch weight {
            case .regular: "Geist-Regular"
            case .medium: "Geist-Medium"
            case .semibold: "Geist-SemiBold"
            case .bold: "Geist-Bold"
            }
        }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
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

struct GrabbitButtonStyle: ButtonStyle {
    var prominent = false
    var fillsWidth = false

    func makeBody(configuration: Configuration) -> some View {
        GrabbitButtonFace(prominent: prominent, pressed: configuration.isPressed, fillsWidth: fillsWidth) {
            configuration.label
        }
    }
}

struct GrabbitButtonFace<Label: View>: View {
    var prominent = false
    var pressed = false
    var fillsWidth = false
    @ViewBuilder var label: () -> Label
    @Environment(\.isEnabled) private var isEnabled

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
    }

    var body: some View {
        label()
            .font(DesignTokens.Typography.button)
            .multilineTextAlignment(.center)
            .padding(.horizontal, DesignTokens.Spacing.lg)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .frame(minHeight: 44)
            .foregroundStyle(prominent ? DesignTokens.Color.textOnPrimary : DesignTokens.Color.textPrimary)
            .background(prominent ? DesignTokens.Color.primary : DesignTokens.Color.surface, in: shape)
            .overlay {
                shape.stroke(DesignTokens.Color.separator, lineWidth: prominent ? 0 : 1)
            }
            .overlay {
                if pressed, isEnabled {
                    shape.fill(Color.black.opacity(0.12))
                }
            }
            .scaleEffect(pressed && isEnabled ? 0.98 : 1)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.12), value: pressed)
    }
}
