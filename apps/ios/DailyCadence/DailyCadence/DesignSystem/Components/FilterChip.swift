import SwiftUI

/// A small on/off choice in a row of filters. Looks 32pt tall, takes taps
/// over 44.
struct FilterChip: View {
    let title: String
    var dot: Color? = nil
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dot {
                    Circle().fill(dot).frame(width: 8, height: 8)
                }
                Text(title)
                    .font(.DS.sans(size: 13, weight: isOn ? .semibold : .regular))
            }
            .foregroundStyle(isOn ? Color.DS.bg1 : Color.DS.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(isOn ? Color.DS.sageDeep : Color.DS.bg2, in: .capsule)
            .overlay {
                Capsule().strokeBorder(isOn ? .clear : Color.DS.border1, lineWidth: 0.5)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
