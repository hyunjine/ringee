import Foundation

/// 공휴일 하나 (공공데이터포털 한국천문연구원 특일 정보)
nonisolated struct Holiday: Codable, Hashable, Identifiable, Sendable {
    let day: CalendarDay
    /// "어린이날", "대체공휴일(노동절)" 등
    let name: String

    var id: String { "\(day.key) \(name)" }
}

/// 특일 정보 API `getRestDeInfo` (#82). 달 단위로 공휴일을 받아 온다.
///
/// 인증키는 레포에 넣지 않는다. `Ringee/Resources/Secrets.plist` (gitignore) 의 `HOLIDAY_API_KEY` 에서 읽고,
/// 없으면 `HolidayError.missingKey` 를 던져 화면이 실패 상태를 보여 준다.
nonisolated enum HolidayAPI {
    enum HolidayError: Error, Equatable {
        case missingKey
        /// HTTP 오류나 해석할 수 없는 응답 (오류는 HTTP 200 에 XML 로 오기도 한다)
        case badResponse
        /// API 가 돌려준 오류 코드 ("30" 등록되지 않은 키 등)
        case api(code: String)
    }

    static let endpoint = "https://apis.data.go.kr/B090041/openapi/service/SpcdeInfoService/getRestDeInfo"

    /// 앱 번들의 `Secrets.plist` 에 있는 인증키. 없거나 비어 있으면 nil.
    static var bundledServiceKey: String? {
        guard let url = Bundle.main.url(forResource: "Secrets", withExtension: "plist"),
              let values = NSDictionary(contentsOf: url),
              let key = values["HOLIDAY_API_KEY"] as? String
        else { return nil }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 쿼리에 그대로 붙일 수 있는 키. 포털이 주는 인코딩 키(`%2B` 등)는 그대로 두고, 디코딩 키는 `+ / =` 까지 인코딩한다.
    static func encodedKey(_ key: String) -> String {
        if key.contains("%") { return key }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
    }

    static func url(for month: CalendarMonth, serviceKey: String) -> URL? {
        var components = URLComponents(string: endpoint)
        components?.percentEncodedQuery = [
            "serviceKey=\(encodedKey(serviceKey))",
            "solYear=\(month.year)",
            "solMonth=\(String(format: "%02d", month.month))",
            "numOfRows=50",
            "pageNo=1",
            "_type=json",
        ].joined(separator: "&")
        return components?.url
    }

    static func fetch(_ month: CalendarMonth, serviceKey: String? = bundledServiceKey, session: URLSession = .shared) async throws -> [Holiday] {
        guard let serviceKey, let url = url(for: month, serviceKey: serviceKey) else { throw HolidayError.missingKey }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw HolidayError.badResponse }
        return try parse(data).filter { CalendarMonth($0.day) == month }
    }

    /// 응답 본문 → 공휴일 (`isHoliday == "Y"` 만, 날짜순).
    /// `items.item` 은 하나면 객체, 여러 개면 배열이고, 없으면 `items` 가 빈 문자열이다.
    static func parse(_ data: Data) throws -> [Holiday] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let response = root["response"] as? [String: Any]
        else { throw HolidayError.badResponse }
        if let header = response["header"] as? [String: Any] {
            let code = (header["resultCode"] as? String) ?? header["resultCode"].map { "\($0)" } ?? ""
            guard code == "00" else { throw HolidayError.api(code: code) }
        }
        guard let body = response["body"] as? [String: Any] else { throw HolidayError.badResponse }
        guard let items = body["items"] as? [String: Any], let item = items["item"] else { return [] }
        let objects = (item as? [[String: Any]]) ?? (item as? [String: Any]).map { [$0] } ?? []
        return objects.compactMap { object -> Holiday? in
            guard (object["isHoliday"] as? String) == "Y",
                  let locdate = (object["locdate"] as? Int) ?? Int("\(object["locdate"] ?? "")"),
                  let day = CalendarDay(locdate: locdate)
            else { return nil }
            return Holiday(day: day, name: (object["dateName"] as? String) ?? "공휴일")
        }
        .sorted { ($0.day, $0.name) < ($1.day, $1.name) }
    }
}
