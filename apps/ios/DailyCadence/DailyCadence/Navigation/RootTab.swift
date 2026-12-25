import SwiftUI

/// The five top-level tabs of DailyCadence.
///
enum RootTab: Hashable, CaseIterable, Identifiable {
    /// The daily timeline — primary surface.
    case today
    /// Monthly calendar overview of logged activity.
    case calendar
    /// Progress dashboard — widgets + links to exercise charts.
    case progress
    /// Every note, with search and filters. Has the tab bar's search button.
    case library
    /// App settings, profile, preferences.
    case settings

    var id: Self { self }

    var title: String {
        switch self {
        case .today:    return "Today"
        case .calendar: return "Calendar"
        case .progress: return "Progress"
        case .library:  return "Library"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .today:    return "list.bullet"
        case .calendar: return "calendar"
        case .progress: return "chart.line.uptrend.xyaxis"
        case .library:  return "magnifyingglass"
        case .settings: return "gearshape"
        }
    }
}
