#if os(macOS)
import SwiftUI

/// 설정 화면의 "자동 수집" 섹션 (Mac 전용)
struct AutoRefreshSection: View {
    @Environment(DailyRefresh.self) private var refresh

    @State private var isEnabled = false
    @State private var time = Date.now
    @State private var loginItemState = LoginItem.state
    @State private var loginItemError: String?

    var body: some View {
        Section {
            Toggle("매일 자동 수집", isOn: Binding(
                get: { isEnabled },
                set: { newValue in
                    isEnabled = newValue
                    Task { await refresh.setEnabled(newValue) }
                }
            ))

            DatePicker("수집 시각", selection: Binding(
                get: { time },
                set: { newValue in
                    time = newValue
                    let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                    refresh.setTime(hour: parts.hour ?? DailyRefresh.defaultHour, minute: parts.minute ?? 0)
                }
            ), displayedComponents: .hourAndMinute)
            .disabled(!isEnabled)

            Toggle("로그인 시 JobMatch 자동 실행", isOn: Binding(
                get: { loginItemState != .disabled },
                set: { setLoginItem($0) }
            ))

            if loginItemState == .requiresApproval {
                HStack {
                    Text("시스템 설정에서 허용이 필요해요.")
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("로그인 항목 열기") { LoginItem.openSystemSettings() }
                }
            }
            if let loginItemError {
                Text(loginItemError).foregroundStyle(.red)
            }

            LabeledContent("다음 실행") {
                Text(refresh.nextRun?.formatted(date: .abbreviated, time: .shortened) ?? "꺼짐")
            }
            LabeledContent("마지막 성공") {
                Text(refresh.lastSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "없음")
            }

            Button("테스트 알림 보내기") {
                Task {
                    _ = await refresh.notifier.requestAuthorization()
                    await refresh.notifier.post(
                        title: "JobMatch 알림 테스트",
                        body: "새 추천 공고가 생기면 이렇게 알려드려요."
                    )
                }
            }
        } header: {
            Text("자동 수집")
        } footer: {
            Text("JobMatch가 메뉴 막대에 떠 있는 동안 매일 정해진 시각에 수집·분석하고, 새 추천 공고를 알림으로 보내요. Mac이 꺼져 있거나 잠자기 중이었다면 다음에 깨어날 때 실행돼요. 실패하면 1시간마다 다시 시도해요.")
        }
        .onAppear {
            isEnabled = refresh.isEnabled
            time = Schedule.scheduledTime(on: .now, hour: refresh.hour, minute: refresh.minute)
            loginItemState = LoginItem.state
        }
    }

    private func setLoginItem(_ enabled: Bool) {
        do {
            try LoginItem.setEnabled(enabled)
            loginItemError = nil
        } catch {
            loginItemError = "로그인 항목을 바꾸지 못했어요: \(error.localizedDescription)"
        }
        loginItemState = LoginItem.state
    }
}
#endif
