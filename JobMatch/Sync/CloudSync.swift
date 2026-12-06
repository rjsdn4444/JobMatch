import CloudKit
import Foundation
import SwiftData

/// iCloud(CloudKit) 동기화 설정.
///
/// CloudKit은 유료 Apple Developer Program 계정으로 서명해야 쓸 수 있다.
/// 계정 설정 전에도 앱이 그대로 돌아가도록, 빌드 설정의 `ICLOUD_SYNC` 컴파일 조건이 있을 때만 켠다.
/// 켜는 방법은 README의 "iCloud 동기화 켜기"를 참고.
///
/// 로컬 저장소와 같은 파일(default.store)을 쓰므로, 켜는 순간 기존 데이터가 iCloud로 올라간다.
enum CloudSync {
    static let containerIdentifier = "iCloud.com.gonwoo.JobMatch"

    static var isEnabled: Bool {
        #if ICLOUD_SYNC
        // 테스트 실행 중에는 실제 iCloud 데이터를 건드리지 않는다
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        #else
        false
        #endif
    }

    static func configuration(schema: Schema) -> ModelConfiguration {
        ModelConfiguration(
            schema: schema,
            cloudKitDatabase: isEnabled ? .private(containerIdentifier) : .none
        )
    }

    /// 설정 화면에 보여줄 상태 설명. iCloud 계정 상태를 실제로 물어본다.
    ///
    /// 주의: macOS 27에서 앱이 CloudKit을 직접 링크하지 않고 SwiftData로만 쓰면
    /// 실행 직후 `deny mach-lookup com.apple.cloudd`로 동기화 설정이 실패하는 경우가 있었다
    /// (2026-12-06, 링크 없이 4회 모두 실패, 링크 후 3회 모두 성공).
    /// 이 함수가 CloudKit을 직접 쓰므로 지우거나 옮길 때 동기화가 다시 되는지 확인할 것.
    static func statusDescription() async -> String {
        guard isEnabled else {
            return "꺼짐 · Apple Developer 계정으로 서명해야 켤 수 있어요."
        }
        do {
            switch try await CKContainer(identifier: containerIdentifier).accountStatus() {
            case .available:
                return "켜짐 · 같은 Apple 계정의 iPhone·Mac과 동기화돼요."
            case .noAccount:
                return "iCloud에 로그인되어 있지 않아 이 기기에만 저장돼요."
            case .restricted:
                return "iCloud 사용이 제한되어 있어 이 기기에만 저장돼요."
            case .temporarilyUnavailable:
                return "iCloud에 잠시 연결할 수 없어요. 잠시 후 다시 시도해요."
            default:
                return "iCloud 상태를 확인할 수 없어요."
            }
        } catch {
            return "iCloud에 연결하지 못했어요: \(error.localizedDescription)"
        }
    }
}
