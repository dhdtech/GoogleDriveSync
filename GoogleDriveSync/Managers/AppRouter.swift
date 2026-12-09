import Combine
import Foundation

@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()

    @Published var pendingTab: Int?

    private init() {}

    func openSettingsTab(_ tab: Int) {
        pendingTab = tab
    }

    func takePendingTab() -> Int? {
        defer { pendingTab = nil }
        return pendingTab
    }
}
