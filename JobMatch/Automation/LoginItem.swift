#if os(macOS)
import ServiceManagement

/// Mac 로그인 시 JobMatch 자동 실행 (시스템 설정 > 일반 > 로그인 항목에 등록)
enum LoginItem {
    enum State: Equatable {
        case enabled
        case disabled
        /// 사용자가 시스템 설정에서 허용해야 함
        case requiresApproval
    }

    static var state: State {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        default: .disabled
        }
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
#endif
