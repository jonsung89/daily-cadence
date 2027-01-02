import Foundation

extension NoteDetails {
    func saved(for type: NoteType) -> NoteDetails? {
        var matching = NoteDetails(checklist: checklist, health: health, healthHidden: healthHidden, challenge: challenge)
        switch type {
        case .mood:
            matching.mood = mood
            matching.feelings = feelings
        case .meal:
            matching.meal = meal
        case .sleep:
            matching.sleepMinutes = sleepMinutes
            matching.sleepQuality = sleepQuality
        case .book:
            matching.author = author
            matching.pagesRead = pagesRead
            matching.bookStatus = bookStatus
            matching.cover = cover
            matching.pageCount = pageCount
            matching.cardShows = cover == nil ? nil : cardShows
        default:
            break
        }
        return matching.cleaned
    }

    var resetForRepeat: NoteDetails {
        NoteDetails(meal: meal, author: author, bookStatus: bookStatus, cover: cover, pageCount: pageCount, cardShows: cardShows, checklist: checklist?.map { item in
            var item = item
            item.isDone = false
            return item
        })
    }
}
