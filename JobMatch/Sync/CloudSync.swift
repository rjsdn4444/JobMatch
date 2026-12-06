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
        true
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

    /// 설정 화면에 보여줄 상태 설명
    static var statusDescription: String {
        guard isEnabled else {
            return "꺼짐 · Apple Developer 계정으로 서명해야 켤 수 있어요."
        }
        guard FileManager.default.ubiquityIdentityToken != nil else {
            return "iCloud에 로그인되어 있지 않아 이 기기에만 저장돼요."
        }
        return "켜짐 · 같은 Apple 계정의 iPhone·Mac과 동기화돼요."
    }
}
