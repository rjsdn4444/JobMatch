# JobMatch

개인 구직 활동을 위한 iOS / macOS 앱입니다. 채용공고를 매일 수집하고, 등록한 이력서와 비교해 지원할 만한 공고를 추천합니다.

> 현재는 개인용으로 개발 중입니다 (비상업적 용도).

## 기능

- **이력서 등록**: PDF·텍스트 파일 가져오기 (스캔본 PDF는 OCR로 인식)
- **공고 수집**: [사람인 오픈 API](https://oapi.saramin.co.kr/)로 관심 키워드·지역의 최신 공고 조회
- **공개 페이지 수집** *(개인용, 기본 꺼짐)*: API 키가 없을 때 사람인·잡코리아의 공개 검색 결과 페이지를 키워드당 1페이지만 읽기. `PERSONAL_SOURCES` 빌드 조건이 있는 Debug 빌드에만 포함되고, 다른 사람에게 주는 Release 빌드에는 들어가지 않습니다.
- **링크로 추가**: 사람인·잡코리아·원티드 등 공고 링크를 붙여넣으면 내용을 읽어 북마크하고 바로 분석
- **추천**: 이력서와 공고를 비교해 적합도 점수와 이유 제시. AI는 직무·업무 역량·조건을 따로 매겨 합치고, 공개 페이지 수집을 켜 두면 상위 공고의 상세 본문까지 읽어 분석
- **지원 준비**: 이력서에 드러낼 키워드, 강조할 경험, 예상 면접 질문, 지원 전 확인할 점을 정리. 점수 상위 공고와 북마크한 공고는 분석할 때 미리 만들고, 공고 화면에서 직접 만들 수도 있음. 모두 Apple 온디바이스 모델로 처리해 외부로 보내지 않음
- **자동화**: Mac에서 매일 아침 자동 수집과 새 추천 알림, iCloud로 iPhone과 동기화

## 데이터 이용 원칙

- 공고 조회는 하루 1회 수준으로, 검색 조건에 맞는 공고만 요청합니다.
- 수집한 공고는 기기 안에만 저장하며 외부에 재배포하지 않습니다.
- 공고 상세 내용은 사람인 원문 링크로 연결합니다.
- API 키는 소스 코드에 포함하지 않고 기기의 키체인에만 저장합니다.
- 공개 페이지를 읽을 때는 앱 이름을 밝히는 User-Agent를 쓰고, 요청 사이에 1.5초 간격을 둡니다. robots.txt가 허용하는 검색·상세 페이지만 읽고, 로그인이 필요한 화면은 읽지 않습니다.

## 개발 환경

- Xcode 27 / Swift, SwiftUI, SwiftData
- iOS 26, macOS 26 이상

```bash
open JobMatch.xcodeproj
```

⌘R로 실행, ⌘U로 테스트합니다.

## iCloud 동기화

Mac이 매일 수집·분석한 결과는 iCloud(CloudKit) 개인 데이터베이스로 같은 Apple 계정의 iPhone에 동기화됩니다.

- 컨테이너: `iCloud.com.gonwoo.JobMatch` (`CloudSync.containerIdentifier`)
- 권한 파일: `JobMatch-iOS.entitlements`, `JobMatch-macOS.entitlements`
- iOS는 `JobMatch-iOS-Info.plist`의 Remote notifications로 백그라운드에서 변경을 받습니다.
- `ICLOUD_SYNC` 컴파일 조건을 빼면 동기화 없이 로컬에만 저장합니다. 테스트 실행 중에는 항상 꺼집니다.
- 테스트·프리뷰의 메모리 저장소는 `cloudKitDatabase: .none`을 명시해야 합니다. 기본값 `.automatic`은 권한 파일의 컨테이너를 쓰려고 합니다.

빌드하려면 유료 Apple Developer Program 계정이 Xcode에 추가되어 있어야 합니다. 처음 빌드할 때 기기 등록이 필요하면 다음 명령을 씁니다.

```bash
xcodebuild build -scheme JobMatch -destination 'platform=macOS' -allowProvisioningUpdates -allowProvisioningDeviceRegistration
```

CloudKit은 unique 제약을 지원하지 않으므로, 두 기기에서 같은 공고가 생기면 `SyncDeduplicator`가 자동 수집 전과 앱이 앞으로 올 때 하나로 합칩니다.
