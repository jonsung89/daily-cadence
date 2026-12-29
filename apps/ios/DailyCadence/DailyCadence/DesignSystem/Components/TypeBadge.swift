import SwiftUI

/// Type and optional time, with the note pigment carried by the dot.
struct TypeBadge: View {
    let type: NoteType
    var time: String? = nil
    var foreground: CardForeground = .standard

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(type.color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(type.title)
                .font(.DS.sans(size: 11, weight: .bold))
                .tracking(0.88)  // 0.08em at 11pt
                .textCase(.uppercase)
                .foregroundStyle(foreground.primary)
            Spacer(minLength: 8)
            if let time {
                Text(time)
                    .font(.DS.sans(size: 12, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(foreground.secondary)
            }
        }
    }
}

#Preview("With times") {
    VStack(alignment: .leading, spacing: 10) {
        TypeBadge(type: .workout, time: "7:30 AM")
        TypeBadge(type: .meal, time: "12:15 PM")
        TypeBadge(type: .sleep, time: "11:02 PM")
        TypeBadge(type: .mood, time: "9:45 AM")
        TypeBadge(type: .activity, time: "6:20 PM")
    }
    .padding(20)
    .frame(width: 320, alignment: .leading)
    .background(Color.DS.bg2)
    .padding(20)
    .background(Color.DS.bg1)
}

#Preview("No times") {
    VStack(alignment: .leading, spacing: 10) {
        TypeBadge(type: .workout)
        TypeBadge(type: .meal)
    }
    .padding(20)
    .frame(width: 320, alignment: .leading)
    .background(Color.DS.bg2)
    .padding(20)
    .background(Color.DS.bg1)
}

#Preview("Dark") {
    VStack(alignment: .leading, spacing: 10) {
        TypeBadge(type: .workout, time: "7:30 AM")
        TypeBadge(type: .sleep, time: "11:02 PM")
        TypeBadge(type: .activity, time: "6:20 PM")
    }
    .padding(20)
    .frame(width: 320, alignment: .leading)
    .background(Color.DS.bg2)
    .padding(20)
    .background(Color.DS.bg1)
    .preferredColorScheme(.dark)
}
