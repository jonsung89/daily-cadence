import SwiftUI

/// The five top-level tabs of DailyCadence.
///
enum RootTab: Hashable, CaseIterable, Identifiable {
    /// The daily timeline — primary surface.
    case today
    /// Monthly calendar overview of logged activity.
    case calendar
    /// What the user wants to do regularly, and how the week is going.
    case goals
    /// Progress dashboard — widgets + links to exercise charts.
    case progress
    /// Every note, with search and filters. Has the tab bar's search button.
    case library

    var id: Self { self }

    var title: String {
        switch self {
        case .today:    return "Today"
        case .calendar: return "Calendar"
        case .goals:    return "Goals"
        case .progress: return "Progress"
        case .library:  return "Library"
        }
    }

    var systemImage: String {
        switch self {
        case .today:    return "list.bullet"
        case .calendar: return "calendar"
        case .goals:    return "target"
        case .progress: return "chart.line.uptrend.xyaxis"
        case .library:  return "magnifyingglass"
        }
    }
}
