import Foundation

/// 경력 연차 비교. 작은 온디바이스 모델은 숫자 비교를 자주 틀려서 코드로 판정한 뒤 결과를 알려준다.
nonisolated enum ExperienceCheck {
    enum Verdict: Equatable, Sendable {
        case met
        case short(years: Double)
        case unknown

        /// AI 프롬프트에 넣을 문장
        var promptText: String {
            switch self {
            case .met: "충족"
            case .short(let years): "부족 (약 \(Self.format(years))년 모자람)"
            case .unknown: "판단 불가"
            }
        }

        private static func format(_ years: Double) -> String {
            years == years.rounded() ? String(Int(years)) : String(format: "%.1f", years)
        }
    }

    /// "경력 3년 2개월" → 3.17, "신입" → 0. 연도(2022년)를 경력으로 착각하지 않도록 40년 이하만 인정.
    static func candidateYears(in text: String) -> Double? {
        var lowered = text.replacingOccurrences(of: " ", with: "")
        // 프로필 줄의 "경력:" 라벨은 내용이 아니므로 떼고 본다
        if lowered.hasPrefix("경력:") { lowered.removeFirst(3) }
        if lowered.contains("신입"), !lowered.contains("경력") { return 0 }

        // 앞에 숫자가 붙은 경우(2022년의 "22년")는 연차가 아니다
        let pattern = #"(?<!\d)(\d{1,2})년(?:(\d{1,2})개월)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(lowered.startIndex..., in: lowered)
        for match in regex.matches(in: lowered, range: range) {
            guard let yearRange = Range(match.range(at: 1), in: lowered),
                  let years = Double(lowered[yearRange]), years <= 40
            else { continue }
            var months = 0.0
            if let monthRange = Range(match.range(at: 2), in: lowered) {
                months = Double(lowered[monthRange]) ?? 0
            }
            return years + months / 12
        }
        // "N개월"만 있는 경우
        if let monthMatch = lowered.range(of: #"(?<!\d)(\d{1,2})개월"#, options: .regularExpression),
           let months = Double(lowered[monthMatch].dropLast(2)) {
            return months / 12
        }
        return nil
    }

    /// 사람인 경력 조건 → 최소 연차. "경력 3~7년" → 3, "경력 7년 이상" → 7, "신입" → 0, "경력무관" → nil
    static func requiredMinimumYears(_ level: String) -> Double? {
        let compact = level.replacingOccurrences(of: " ", with: "")
        if compact.isEmpty || compact.contains("무관") { return nil }
        if let match = compact.range(of: #"\d{1,2}"#, options: .regularExpression),
           let years = Double(compact[match]) {
            // "신입~경력3년", "신입·경력" 처럼 신입도 받으면 최소 0년
            return compact.contains("신입") ? 0 : years
        }
        return compact.contains("신입") ? 0 : nil
    }

    static func verdict(candidateYears: Double?, requiredYears: Double?) -> Verdict {
        guard let candidateYears, let requiredYears else { return .unknown }
        // 반올림 오차(2년 11개월 ≈ 3년)는 충족으로 본다
        let shortfall = requiredYears - candidateYears
        return shortfall <= 0.1 ? .met : .short(years: shortfall)
    }

    /// 판정 결과로 AI 점수와 문장을 바로잡는다.
    static func adjust(_ result: MatchAssessmentResult, verdict: Verdict) -> MatchAssessmentResult {
        var adjusted = result
        switch verdict {
        case .met:
            // 경력이 충족되는데 "경력 미달"이라고 쓴 문장 제거
            adjusted.gaps.removeAll(where: mentionsExperienceShortfall)
            adjusted.reasons.removeAll(where: mentionsExperienceShortfall)
        case .short(let years) where years >= 2:
            adjusted.score = min(adjusted.score, 50)
            adjusted.reasons.removeAll(where: mentionsExperienceShortfall)
        case .short, .unknown:
            break
        }
        return adjusted
    }

    private static func mentionsExperienceShortfall(_ sentence: String) -> Bool {
        let s = sentence.replacingOccurrences(of: " ", with: "")
        let mentionsExperience = s.contains("경력") || s.contains("연차")
        let negative = ["미달", "충족하지", "충족못", "부족", "모자"].contains { s.contains($0) }
        return mentionsExperience && negative
    }
}
