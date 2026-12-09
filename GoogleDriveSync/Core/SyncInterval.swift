import Foundation

enum SyncInterval: Codable, Equatable, Hashable, CaseIterable {
    case manual
    case seconds30
    case minutes1
    case minutes5
    case minutes15
    case minutes30
    case hourly
    case daily
    case custom(minutes: Int)

    static var allCases: [SyncInterval] {
        [
            .manual, .seconds30, .minutes1, .minutes5,
            .minutes15, .minutes30, .hourly, .daily,
        ]
    }

    var displayName: String {
        switch self {
        case .manual: return "Manual Only"
        case .seconds30: return "Every 30 seconds"
        case .minutes1: return "Every minute"
        case .minutes5: return "Every 5 minutes"
        case .minutes15: return "Every 15 minutes"
        case .minutes30: return "Every 30 minutes"
        case .hourly: return "Every Hour"
        case .daily: return "Once a Day"
        case .custom(let minutes): return "Every \(minutes) minutes"
        }
    }

    var intervalSeconds: TimeInterval? {
        switch self {
        case .manual: return nil
        case .seconds30: return 30
        case .minutes1: return 60
        case .minutes5: return 300
        case .minutes15: return 15 * 60
        case .minutes30: return 30 * 60
        case .hourly: return 60 * 60
        case .daily: return 24 * 60 * 60
        case .custom(let minutes): return TimeInterval(minutes * 60)
        }
    }
}
