import SwiftUI

/// The DailyCadence logomark: the plant from the app icon on a soft-radius
/// tile in the theme color. It looks the same in light and dark mode.
///
/// Mirrors `design/claude-design-system/preview/logo.html`. The drawing and
/// shading match the app icon. The plant is larger and its lines thicker,
/// because the logo is shown at about 34 points.
struct DailyCadenceLogomark: View {
    enum Variant {
        /// Default: the colors of the theme's app icon.
        case sage
        /// Alt: pale-taupe tile, ink plant — use on sage or ink backgrounds.
        case paleTaupe
    }

    var size: CGFloat = 48
    var variant: Variant = .sage

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.33, style: .continuous)
            .fill(LinearGradient(colors: tileColors, startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay {
                PlantSprout()
                    .stroke(glyphColor, style: StrokeStyle(lineWidth: size * 0.028, lineCap: .round, lineJoin: .round))
                    .frame(width: size * 0.56, height: size * 0.764)
                    // The path starts below its frame's top edge. This centers what's drawn.
                    .offset(y: size * -0.045)
            }
            .accessibilityLabel("DailyCadence")
    }

    private var icon: AppIconChoice {
        .from(themeId: ThemeStore.shared.primary.id) ?? .plantSage
    }

    private var tileColors: [Color] {
        switch variant {
        case .sage:      return [icon.tileTop, icon.tileBottom]
        case .paleTaupe: return [.DS.taupe]
        }
    }

    private var glyphColor: Color {
        switch variant {
        case .sage:      return icon.glyphColor
        case .paleTaupe: return .DS.ink
        }
    }
}

// MARK: - Previews

#Preview("Size ladder") {
    HStack(alignment: .bottom, spacing: 20) {
        VStack(spacing: 6) {
            DailyCadenceLogomark(size: 16)
            Text("16").font(.caption2).foregroundStyle(Color.DS.fg2)
        }
        VStack(spacing: 6) {
            DailyCadenceLogomark(size: 24)
            Text("24").font(.caption2).foregroundStyle(Color.DS.fg2)
        }
        VStack(spacing: 6) {
            DailyCadenceLogomark(size: 32)
            Text("32").font(.caption2).foregroundStyle(Color.DS.fg2)
        }
        VStack(spacing: 6) {
            DailyCadenceLogomark(size: 48)
            Text("48").font(.caption2).foregroundStyle(Color.DS.fg2)
        }
        VStack(spacing: 6) {
            DailyCadenceLogomark(size: 72)
            Text("72").font(.caption2).foregroundStyle(Color.DS.fg2)
        }
    }
    .padding(32)
    .background(Color.DS.bg1)
}

#Preview("Variants, light") {
    HStack(spacing: 20) {
        DailyCadenceLogomark(size: 88, variant: .sage)
        DailyCadenceLogomark(size: 88, variant: .paleTaupe)
    }
    .padding(32)
    .background(Color.DS.bg1)
}

#Preview("Variants, dark") {
    HStack(spacing: 20) {
        DailyCadenceLogomark(size: 88, variant: .sage)
        DailyCadenceLogomark(size: 88, variant: .paleTaupe)
    }
    .padding(32)
    .background(Color.DS.bg1)
    .preferredColorScheme(.dark)
}
