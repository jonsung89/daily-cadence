import SwiftUI

struct ChallengeListScreen: View {
    @Environment(\.challengeNavigator) private var navigator
    @Environment(\.dynamicTypeSize) private var type
    @State private var search = ""
    @State private var category: ChallengePreset.Category?
    private let color = ChallengeColor.pink

    private var results: [ChallengePreset] {
        ChallengePreset.all.filter { preset in
            preset.matches(search) && (category.map { preset.categories.contains($0) } ?? true)
        }
    }

    var body: some View {
        ChallengeJoinPage(color: color) {
            ChallengeJoinHeading(title: "Challenges")
            searchField
            FlowLayout(spacing: 7, rowSpacing: 4, alignment: .leading) {
                chip("All", category: nil)
                ForEach(ChallengePreset.Category.allCases) { item in
                    chip(item.title, category: item)
                }
            }
            ForEach(results) { preset in
                if preset.id == "75" { featured(preset) } else { row(preset) }
            }
            if results.isEmpty {
                Text("No challenges match. Try a different search or category.")
                    .foregroundStyle(color.secondary)
                    .padding(.vertical, 8)
            }
            Button {
                navigator.open(.setup(ChallengeJoinDraft.custom(now: .now), isNew: true))
            } label: {
                ChallengeJoinCard(color: color) {
                    ChallengeJoinRow(title: "Make your own", symbol: "plus", chevron: true, color: color)
                }
            }
            .buttonStyle(.plain)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink("Yours", value: ChallengeRoute.past)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .accessibilityHidden(true)
            TextField("Search", text: $search)
                .submitLabel(.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(color.ink)
                .frame(minHeight: 44)
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .foregroundStyle(color.secondary)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minHeight: 44)
        .background(color.card, in: .rect(cornerRadius: 22))
    }

    private func chip(_ title: String, category item: ChallengePreset.Category?) -> some View {
        let selected = category == item
        return Button { category = item } label: {
            Text(title)
                .font(.DS.sans(size: 13, weight: .medium))
                .foregroundStyle(selected ? color.onAccent : color.ink)
                .padding(.horizontal, 11)
                .padding(.vertical, 4)
                .frame(minHeight: 34)
                .background(selected ? color.accent : color.card, in: .capsule)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func featured(_ preset: ChallengePreset) -> some View {
        NavigationLink(value: ChallengeRoute.join(preset.id)) {
            VStack(alignment: .leading, spacing: 0) {
                ChallengeArtStrip(art: ChallengeArt.cover, color: preset.color, columns: 4, height: 104)
                VStack(alignment: .leading, spacing: 6) {
                    Text(preset.name).font(.DS.serif(size: 21, weight: .bold)).foregroundStyle(preset.color.ink)
                    Text(preset.about).foregroundStyle(preset.color.secondary)
                    let badgeLayout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                        : AnyLayout(FlowLayout(spacing: 7, rowSpacing: 6, alignment: .leading))
                    badgeLayout {
                        badge(preset.joinDaysText, color: preset.color)
                        if let level = preset.levels.first {
                            badge("\(level.tasks.count) tasks a day", color: preset.color)
                        }
                        badge("Hard, Soft or your own", color: preset.color)
                    }
                    .padding(.top, 6)
                }
                .padding(16)
            }
            .background(preset.color.card, in: .rect(cornerRadius: 24))
            .clipShape(.rect(cornerRadius: 24))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }

    private func badge(_ title: String, color: ChallengeColor) -> some View {
        Text(title)
            .font(.DS.sans(size: 12, weight: .medium))
            .foregroundStyle(color.ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(color.tint, in: .capsule)
    }

    private func row(_ preset: ChallengePreset) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        return NavigationLink(value: ChallengeRoute.join(preset.id)) {
            HStack(spacing: 10) {
                layout {
                    ChallengeArtView(art: ChallengeArt.header(for: preset.id).first ?? .mat, color: preset.color)
                        .frame(width: 66, height: 66)
                        .clipShape(.rect(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(preset.name).font(.DS.sans(size: 16, weight: .semibold)).foregroundStyle(preset.color.ink)
                        Text(preset.about).font(.DS.sans(size: 13)).foregroundStyle(preset.color.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                ChallengeJoinChevron(color: preset.color)
            }
            .padding(10)
            .background(preset.color.card, in: .rect(cornerRadius: 20))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }
}
