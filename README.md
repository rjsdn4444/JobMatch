# JobMatch

개인 구직 활동을 위한 iOS / macOS 앱입니다. 채용공고를 매일 수집하고, 등록한 이력서와 비교해 지원할 만한 공고를 추천합니다.

> 현재는 개인용으로 개발 중입니다 (비상업적 용도).

## 기능

- **이력서 등록**: PDF·텍스트 파일 가져오기 (스캔본 PDF는 OCR로 인식)
- **공고 수집**: [사람인 오픈 API](https://oapi.saramin.co.kr/)로 관심 키워드·지역의 최신 공고 조회
- **추천** *(개발 중)*: 이력서와 공고를 비교해 적합도 점수와 이유 제시
- **자동화** *(예정)*: Mac에서 매일 아침 자동 수집, iCloud로 iPhone과 동기화

## 데이터 이용 원칙

- 공고 조회는 하루 1회 수준으로, 검색 조건에 맞는 공고만 요청합니다.
- 수집한 공고는 기기 안에만 저장하며 외부에 재배포하지 않습니다.
- 공고 상세 내용은 사람인 원문 링크로 연결합니다.
- API 키는 소스 코드에 포함하지 않고 기기의 키체인에만 저장합니다.

## 개발 환경

- Xcode 27 / Swift, SwiftUI, SwiftData
- iOS 26, macOS 26 이상

```bash
open JobMatch.xcodeproj
```

⌘R로 실행, ⌘U로 테스트합니다.

## iCloud 동기화 켜기

Mac이 매일 수집·분석한 결과를 iPhone에서 보려면 iCloud(CloudKit) 동기화가 필요합니다.
CloudKit은 유료 Apple Developer Program 계정으로 서명해야 쓸 수 있어서 기본값은 꺼져 있습니다.

1. Apple Developer Program에 가입하고 Xcode → Settings → Accounts에 Apple 계정을 추가합니다.
2. JobMatch 타깃 → Signing & Capabilities에서 Team을 고릅니다. 번들 ID가 이미 쓰이고 있다면 바꾸고, 바꾼 경우 `CloudSync.containerIdentifier`도 같이 바꿉니다.
3. `+ Capability`로 다음을 추가합니다.
   - **iCloud**: CloudKit을 켜고 컨테이너 `iCloud.com.gonwoo.JobMatch`를 추가합니다.
   - **Background Modes** (iOS): Remote notifications를 켭니다.
   - **Push Notifications**
4. Build Settings → Active Compilation Conditions(Debug와 Release 모두)에 `ICLOUD_SYNC`를 추가합니다.
5. Mac과 iPhone을 같은 Apple 계정으로 iCloud에 로그인하고 앱을 실행합니다. 설정 → iCloud 동기화가 "켜짐"이면 됩니다.

동기화를 켜면 기존 로컬 데이터가 iCloud로 올라갑니다. CloudKit은 unique 제약을 지원하지 않으므로, 두 기기에서 같은 공고가 생기면 `SyncDeduplicator`가 자동 수집 전과 앱이 앞으로 올 때 하나로 합칩니다.
