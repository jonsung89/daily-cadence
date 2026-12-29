import SwiftUI

enum TodayEditorSource: Hashable {
    case write, mood, add, camera
    case timeline(UUID)
    case pinned(UUID)
    case board(UUID)
}

extension EnvironmentValues {
    @Entry var todayEditorNamespace: Namespace.ID? = nil
}

extension View {
    @ViewBuilder
    func todayEditorSource(_ source: TodayEditorSource, in namespace: Namespace.ID?) -> some View {
        if let namespace {
            matchedTransitionSource(id: source, in: namespace)
        } else {
            self
        }
    }

    @ViewBuilder
    func todayEditorDestination(_ source: TodayEditorSource?, in namespace: Namespace.ID?) -> some View {
        if let source, let namespace {
            navigationTransition(.zoom(sourceID: source, in: namespace))
        } else {
            self
        }
    }
}
