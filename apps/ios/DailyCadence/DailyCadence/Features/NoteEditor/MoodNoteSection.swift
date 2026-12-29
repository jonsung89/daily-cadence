import SwiftUI

struct MoodNoteSection: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var details: NoteDetails

    @State private var showsFeelingInput = false
    @State private var newFeeling = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How are you feeling?")
                .font(.DS.sans(size: 19, weight: .semibold))
                .accessibilityAddTraits(.isHeader)

            if dynamicTypeSize.isAccessibilitySize {
                FlowLayout(spacing: 8, rowSpacing: 6, alignment: .leading) { faces }
            } else {
                HStack(alignment: .top, spacing: 6) { faces }
            }

            Text("Anything stand out?")
                .font(.DS.sans(size: 15, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 4)

            FlowLayout(spacing: 6, rowSpacing: 0, alignment: .leading) {
                ForEach(feelingOptions, id: \.self) { feeling in
                    EditorChoiceChip(feeling, isSelected: containsFeeling(feeling), tint: NoteType.mood.color) {
                        toggleFeeling(feeling)
                    }
                }
                EditorChoiceChip("Add your own") {
                    newFeeling = ""
                    showsFeelingInput = true
                }
            }
        }
        .foregroundStyle(Color.DS.ink)
        .alert("Add a feeling", isPresented: $showsFeelingInput) {
            TextField("Feeling", text: $newFeeling)
            Button("Cancel", role: .cancel) {}
            Button("Add") {
                let feeling = newFeeling.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !feeling.isEmpty, !containsFeeling(feeling) else { return }
                toggleFeeling(feelingOptions.first { sameFeeling($0, feeling) } ?? feeling)
            }
        }
    }

    private var faces: some View {
        ForEach(NoteDetails.Mood.allCases) { mood in
            let selected = mood == details.mood
            Button {
                withAnimation(reduceMotion ? nil : .bouncy(duration: 0.28)) {
                    details.mood = selected ? nil : mood
                }
            } label: {
                VStack(spacing: 3) {
                    MoodFace(mood: mood, size: 44, isSelected: selected || details.mood == nil)
                        .overlay {
                            if selected { Circle().strokeBorder(NoteType.mood.color, lineWidth: 2) }
                        }
                        .scaleEffect(selected && !reduceMotion ? 1.08 : 1)
                        .accessibilityHidden(true)
                    Text(mood.title)
                        .font(.DS.sans(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(Color.DS.ink.opacity(selected ? 1 : 0.75))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? nil : .infinity)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(mood.title)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    private var feelingOptions: [String] {
        var options = NoteDetails.suggestedFeelings
        for feeling in details.feelings ?? [] where !options.contains(where: { sameFeeling($0, feeling) }) {
            options.append(feeling)
        }
        return options
    }

    private func sameFeeling(_ first: String, _ second: String) -> Bool {
        first.localizedCaseInsensitiveCompare(second) == .orderedSame
    }

    private func containsFeeling(_ feeling: String) -> Bool {
        details.feelings?.contains { sameFeeling($0, feeling) } == true
    }

    private func toggleFeeling(_ feeling: String) {
        var feelings = details.feelings ?? []
        if containsFeeling(feeling) {
            feelings.removeAll { sameFeeling($0, feeling) }
        } else {
            feelings.append(feeling)
        }
        details.feelings = feelings.isEmpty ? nil : feelings
    }
}
