import SwiftUI

@MainActor
@Observable
final class NavigationRouter {
    var path = NavigationPath()
    var hideTabBar = false

    enum Route: Hashable {
        case capture
        case library
        case swingDetail(UUID) // Using UUID instead of RecordedSwing for Hashable
        case comparison([UUID])
        case indoorPractice // Indoor Practice Mode for instant replay
    }

    func navigateTo(_ route: Route) {
        path.append(route)
    }

    func popToRoot() {
        path.removeLast(path.count)
    }

    func pop() {
        if !path.isEmpty {
            path.removeLast()
        }
    }
}
