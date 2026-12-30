import Foundation

/// How someone's little person looks. Saved with the island, so every choice
/// has a name that never changes and falls back to the usual one if it's
/// missing or unknown.
nonisolated struct IslandLook: Codable, Hashable {
    enum Shape: String, CaseIterable { case slim, medium, round }
    enum Cheeks: String, CaseIterable { case rosy, freckles, none }
    enum Eyes: String, CaseIterable { case round, sparkle, lashes, happy, sleepy }
    enum Mouth: String, CaseIterable { case smile, grin, cat, tiny }
    enum Glasses: String, CaseIterable { case none, round, square, shades }
    enum Beard: String, CaseIterable { case none, mustache, beard }
    enum Hair: String, CaseIterable { case short, pixie, bob, long, waves, curls, afro, locs, braids, ponytail, pigtails, bun, buns, buzz, scarf, none }
    enum Top: String, CaseIterable { case sweater, hoodie, tee, stripes, cardigan, overalls, dress }
    enum Bottoms: String, CaseIterable { case pants, shorts, skirt }
    enum Hat: String, CaseIterable { case none, straw, bucket, beanie, beret, ears, crown, flower, bow }
    enum Wear: String, CaseIterable { case none, scarf, backpack, satchel }

    var skin = "#f3bd95"
    var shape = Shape.medium
    var cheeks = Cheeks.rosy
    var eyes = Eyes.round
    var mouth = Mouth.smile
    var glasses = Glasses.none
    var beard = Beard.none
    var hairColor = "#4a3024"
    var hair = Hair.short
    var topColor = "#b05b3b"
    var top = Top.sweater
    var bottoms = Bottoms.pants
    var bottomsColor = "#5b6b7c"
    var shoes = "#7a5240"
    var extraColor = "#c9893a"
    var hat = Hat.none
    var wear = Wear.none

    init() {}

    // MARK: Saving

    private enum CodingKeys: String, CodingKey {
        case skin, shape, cheeks, eyes, mouth, glasses, beard, hairColor, hair, topColor, top, bottoms, bottomsColor, shoes, extraColor, hat, wear
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? { try? box.decodeIfPresent(String.self, forKey: key) }
        func choice<T: RawRepresentable>(_ key: CodingKeys, _ usual: T) -> T where T.RawValue == String { text(key).flatMap(T.init) ?? usual }
        self.init()
        skin = text(.skin) ?? skin
        shape = choice(.shape, shape)
        cheeks = choice(.cheeks, cheeks)
        eyes = choice(.eyes, eyes)
        mouth = choice(.mouth, mouth)
        glasses = choice(.glasses, glasses)
        beard = choice(.beard, beard)
        hairColor = text(.hairColor) ?? hairColor
        hair = choice(.hair, hair)
        topColor = text(.topColor) ?? topColor
        top = choice(.top, top)
        bottoms = choice(.bottoms, bottoms)
        bottomsColor = text(.bottomsColor) ?? bottomsColor
        shoes = text(.shoes) ?? shoes
        extraColor = text(.extraColor) ?? extraColor
        hat = choice(.hat, hat)
        wear = choice(.wear, wear)
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        let values: [(CodingKeys, String)] = [
            (.skin, skin), (.shape, shape.rawValue), (.cheeks, cheeks.rawValue), (.eyes, eyes.rawValue), (.mouth, mouth.rawValue), (.glasses, glasses.rawValue),
            (.beard, beard.rawValue), (.hairColor, hairColor), (.hair, hair.rawValue), (.topColor, topColor), (.top, top.rawValue), (.bottoms, bottoms.rawValue),
            (.bottomsColor, bottomsColor), (.shoes, shoes), (.extraColor, extraColor), (.hat, hat.rawValue), (.wear, wear.rawValue),
        ]
        for (key, value) in values { try box.encode(value, forKey: key) }
    }

    // MARK: Colors to pick from

    static let skins = ["#fad3b8", "#f3bd95", "#e6a877", "#d3925f", "#bd7b4b", "#a3653b", "#8a522f", "#734226", "#5f3620"]
    static let hairColors = ["#2a211f", "#4a3024", "#6e4529", "#8a5a35", "#b98a4e", "#e0bd7e", "#b4552d", "#a9a29c", "#f0ebe2", "#8b6b85", "#e39aa6", "#6f97b8", "#5a7b6d"]
    static let clothes = ["#c9893a", "#b05b3b", "#5a7b6d", "#3e4a64", "#8b6b85", "#d98c86", "#8a9a5b", "#6f97b8", "#f0e2c6", "#4c4744"]
    static let bottomsColors = ["#5b6b7c", "#3e4a64", "#b79b74", "#6e7f5a", "#8b6b85", "#4c4744", "#f0e2c6", "#b05b3b"]
    static let shoeColors = ["#7a5240", "#4c4744", "#d9553f", "#f0e2c6", "#6f97b8", "#c9893a"]

    static func colorName(_ hex: String) -> String {
        if let tone = skins.firstIndex(of: hex) { return "Skin tone \(tone + 1) of \(skins.count)" }
        return [
            "#2a211f": "Black", "#4a3024": "Dark brown", "#6e4529": "Brown", "#8a5a35": "Light brown", "#b98a4e": "Dark blond", "#e0bd7e": "Blond",
            "#b4552d": "Red", "#a9a29c": "Gray", "#f0ebe2": "White", "#8b6b85": "Plum", "#e39aa6": "Pink", "#6f97b8": "Blue", "#5a7b6d": "Sage",
            "#c9893a": "Ochre", "#b05b3b": "Clay", "#3e4a64": "Dusk blue", "#d98c86": "Rose", "#8a9a5b": "Moss", "#f0e2c6": "Cream",
            "#4c4744": "Charcoal", "#5b6b7c": "Slate", "#b79b74": "Khaki", "#6e7f5a": "Olive", "#7a5240": "Leather", "#d9553f": "Red",
        ][hex] ?? "Color"
    }

    /// Someone new. Hats, glasses and beards come up about half the time.
    static func surprise() -> IslandLook {
        func maybe<T: CaseIterable & Equatable>(_ none: T) -> T { Bool.random() ? none : T.allCases.randomElement() ?? none }
        var look = IslandLook()
        look.skin = skins.randomElement() ?? look.skin
        look.shape = Shape.allCases.randomElement() ?? .medium
        look.cheeks = Cheeks.allCases.randomElement() ?? .rosy
        look.eyes = Eyes.allCases.randomElement() ?? .round
        look.mouth = Mouth.allCases.randomElement() ?? .smile
        look.glasses = maybe(.none)
        look.beard = Int.random(in: 0..<4) == 0 ? Beard.allCases.randomElement() ?? .none : .none
        look.hairColor = hairColors.randomElement() ?? look.hairColor
        look.hair = Hair.allCases.randomElement() ?? .short
        look.topColor = clothes.randomElement() ?? look.topColor
        look.top = Top.allCases.randomElement() ?? .sweater
        look.bottoms = Bottoms.allCases.randomElement() ?? .pants
        look.bottomsColor = bottomsColors.randomElement() ?? look.bottomsColor
        look.shoes = shoeColors.randomElement() ?? look.shoes
        look.extraColor = clothes.randomElement() ?? look.extraColor
        look.hat = maybe(.none)
        look.wear = maybe(.none)
        return look
    }
}
