import Foundation

public enum DurationFilter: Int, CaseIterable, Identifiable, Codable, Sendable {
    case all = 0
    case under5 = 1
    case fiveTo20 = 2
    case twentyTo60 = 3
    case hourOrMore = 4

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .all:
            return "不限"
        case .under5:
            return "5分钟内"
        case .fiveTo20:
            return "5-20分钟"
        case .twentyTo60:
            return "20-60分钟"
        case .hourOrMore:
            return "1小时以上"
        }
    }

    public func includes(durationSeconds: Int) -> Bool {
        switch self {
        case .all:
            return true
        case .under5:
            return durationSeconds > 0 && durationSeconds < 5 * 60
        case .fiveTo20:
            return durationSeconds >= 5 * 60 && durationSeconds < 20 * 60
        case .twentyTo60:
            return durationSeconds >= 20 * 60 && durationSeconds < 60 * 60
        case .hourOrMore:
            return durationSeconds >= 60 * 60
        }
    }
}
