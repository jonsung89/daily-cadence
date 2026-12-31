import SwiftUI
import Testing
import UIKit
@testable import DailyCadence

struct NoteDesignTests {
    private let library = NoteDesignLibrary.shared
    private let modes: [UIUserInterfaceStyle] = [.light, .dark]

    @Test func everyDesignHasItsImagesAndReadableColors() throws {
        #expect(library.designs.count == 15)
        for design in library.designs {
            #expect(HexParser.parse(design.light) != nil && HexParser.parse(design.dark) != nil)
            let image = try #require(UIImage(named: design.imageName), "\(design.id) has no image")
            #expect(image.imageAsset?.image(with: .init(userInterfaceStyle: .light)).pngData()
                    != image.imageAsset?.image(with: .init(userInterfaceStyle: .dark)).pngData(),
                    "\(design.id) has no dark image")
        }
    }

    @Test func inkReadsOnEveryDesignAndSoftColor() {
        #expect(library.colors.count == 18)
        for mode in modes {
            let trait = UITraitCollection(userInterfaceStyle: mode)
            let ink = UIColor(Color.DS.ink).resolvedColor(with: trait)
            for swatch in library.designs.map(\.base) + library.colors {
                let paper = UIColor(swatch.color()).resolvedColor(with: trait)
                #expect(paper.contrastRatio(against: ink) >= 7, "\(swatch.id)")
            }
        }
    }

    @Test func idsAreUnique() {
        let ids = library.designs.map(\.id) + library.colors.map(\.id) + PaletteRepository.shared.allSwatches().map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test func savedIdsResolve() throws {
        let kittens = try #require(library.design(id: "design.kittens"))
        #expect(NoteBackgroundStyle(.color(swatchId: "design.kittens")) == .design(kittens))
        let mint = try #require(library.color(id: "soft.mint"))
        #expect(NoteBackgroundStyle(.color(swatchId: "soft.mint")) == .color(mint))
        #expect(NoteBackgroundStyle(nil) == .none)
    }

    @Test func aDesignFromANewerVersionShowsTheTypeTintAndIsKept() {
        let background = MockNote.Background.color(swatchId: "design.from-the-future")
        let note = MockNote(occurredAt: .now, type: .mood, content: .text(title: "Later"), background: background)
        #expect(note.resolvedBackgroundStyle == .none)
        let draft = NoteDraftStore()
        draft.populate(from: note)
        #expect(draft.background == background)
    }
}
