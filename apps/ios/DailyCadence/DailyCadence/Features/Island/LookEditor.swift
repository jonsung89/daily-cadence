import SwiftUI

/// Makes the little person who lives on the island. They change above as
/// things are picked.
struct LookEditor: View {
    static let height: Float = 0.54
    let isNew: Bool
    let onDone: (IslandLook) -> Void
    let onClose: () -> Void

    @State private var look: IslandLook
    @State private var tab = Tab.body

    enum Tab: String, CaseIterable, Identifiable {
        case body, face, hair, clothes, extras
        var id: Self { self }
        var title: String { rawValue.capitalized }
    }

    init(island: Island, onDone: @escaping (IslandLook) -> Void, onClose: @escaping () -> Void) {
        isNew = !island.hasLook
        self.onDone = onDone
        self.onClose = onClose
        // Opening or closing an iPhone Duo keeps what was being tried on.
        _look = State(initialValue: IslandStage.shared.trying ?? island.look)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Part", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) { options }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(tab)
            }
            .background(Color.DS.bg1)
            .navigationTitle(isNew ? "Who lives here?" : "Your look")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { onClose() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Surprise me", systemImage: "shuffle") { look = .surprise() }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .confirmationAction) { Button("Done") { onDone(look) } }
            }
        }
        .presentationDetents([.fraction(CGFloat(Self.height))])
        .presentationBackgroundInteraction(.enabled)
        .interactiveDismissDisabled(isNew)
        .onChange(of: look) { IslandStage.shared.trying = look }
        .sensoryFeedback(.selection, trigger: look)
    }

    @ViewBuilder
    private var options: some View {
        switch tab {
        case .body:
            colors("Skin", IslandLook.skins, $look.skin)
            choices("Shape", $look.shape) { ["slim": "Slim", "medium": "Medium", "round": "Round"][$0] }
            choices("Cheeks", $look.cheeks) { ["rosy": "Rosy", "freckles": "Freckles", "none": "Plain"][$0] }
        case .face:
            choices("Eyes", $look.eyes) { ["round": "Round", "sparkle": "Big", "lashes": "Lashes", "happy": "Happy", "sleepy": "Sleepy"][$0] }
            choices("Mouth", $look.mouth) { ["smile": "Smile", "grin": "Grin", "cat": "Cat", "tiny": "Tiny"][$0] }
            choices("Glasses", $look.glasses) { ["none": "None", "round": "Round", "square": "Square", "shades": "Sunglasses"][$0] }
            choices("Facial hair", $look.beard) { ["none": "None", "mustache": "Mustache", "beard": "Beard"][$0] }
        case .hair:
            colors(look.hair == .scarf ? "Scarf color" : "Color", IslandLook.hairColors, $look.hairColor)
            choices("Style", $look.hair) {
                ["short": "Short", "pixie": "Pixie", "bob": "Bob", "long": "Long", "waves": "Waves", "curls": "Curls", "afro": "Afro", "locs": "Locs", "braids": "Braids",
                 "ponytail": "Ponytail", "pigtails": "Pigtails", "bun": "Bun", "buns": "Two buns", "buzz": "Buzz cut", "scarf": "Headscarf", "none": "Bald"][$0]
            }
        case .clothes:
            choices("Top", $look.top) { ["sweater": "Sweater", "hoodie": "Hoodie", "tee": "T-shirt", "stripes": "Stripes", "cardigan": "Cardigan", "overalls": "Overalls", "dress": "Dress"][$0] }
            colors(look.top == .dress ? "Dress color" : look.top == .overalls ? "Overalls color" : "Top color", IslandLook.clothes, $look.topColor)
            if look.top != .dress, look.top != .overalls {
                choices("Bottoms", $look.bottoms) { ["pants": "Pants", "shorts": "Shorts", "skirt": "Skirt"][$0] }
                colors("Bottoms color", IslandLook.bottomsColors, $look.bottomsColor)
            }
            colors("Shoes", IslandLook.shoeColors, $look.shoes)
        case .extras:
            choices("On their head", $look.hat) {
                ["none": "Nothing", "straw": "Straw hat", "bucket": "Bucket hat", "beanie": "Beanie", "beret": "Beret", "ears": "Cat ears", "crown": "Flower crown", "flower": "Flower", "bow": "Bow"][$0]
            }
            choices("With them", $look.wear) { ["none": "Nothing", "scarf": "Scarf", "backpack": "Backpack", "satchel": "Satchel"][$0] }
            colors("Color", IslandLook.clothes, $look.extraColor)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.DS.sans(size: 15, weight: .semibold))
            .foregroundStyle(Color.DS.ink)
            .accessibilityAddTraits(.isHeader)
    }

    private func colors(_ name: String, _ all: [String], _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            title(name)
            FlowLayout(spacing: 0, rowSpacing: 0, alignment: .leading) {
                ForEach(all, id: \.self) { hex in
                    Button { value.wrappedValue = hex } label: { ColorDot(color: Color(uiColor: IslandColor(hex).ui), isSelected: value.wrappedValue == hex) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(IslandLook.colorName(hex))
                        .accessibilityAddTraits(value.wrappedValue == hex ? .isSelected : [])
                }
            }
            .padding(.leading, -7)
        }
    }

    private func choices<T: RawRepresentable & CaseIterable & Equatable>(_ name: String, _ value: Binding<T>, _ label: @escaping (String) -> String?) -> some View where T.RawValue == String {
        VStack(alignment: .leading, spacing: 8) {
            title(name)
            FlowLayout(spacing: 8, rowSpacing: 8, alignment: .leading) {
                ForEach(Array(T.allCases), id: \.rawValue) { option in
                    let isPicked = value.wrappedValue == option
                    Button { value.wrappedValue = option } label: {
                        Text(label(option.rawValue) ?? option.rawValue.capitalized)
                            .font(.DS.sans(size: 14, weight: .medium))
                            .foregroundStyle(isPicked ? Color.DS.fgOnAccent : Color.DS.ink)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .background(isPicked ? Color.DS.sage : Color.DS.bg2, in: .capsule)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isPicked ? .isSelected : [])
                }
            }
        }
    }
}
