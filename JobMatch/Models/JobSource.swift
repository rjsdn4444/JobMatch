import Foundation

/// 채용 공고를 가져온 출처.
/// SwiftData에는 rawValue(String)로 저장해서 나중에 출처가 추가되어도 마이그레이션이 필요 없게 한다.
nonisolated enum JobSource: String, CaseIterable, Identifiable, Codable, Sendable {
    case saramin
    case jobkorea
    case work24
    case wanted
    case manual

    var id: Self { self }

    var displayName: String {
        switch self {
        case .saramin: "사람인"
        case .jobkorea: "잡코리아"
        case .work24: "고용24"
        case .wanted: "원티드"
        case .manual: "직접 추가"
        }
    }
}
