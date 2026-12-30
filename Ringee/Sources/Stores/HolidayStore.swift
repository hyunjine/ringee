import Foundation
import Observation

/// 달마다 받아 온 공휴일을 기기에 저장해 두고 보여 준다 (#82).
/// 달을 열 때 그 달만 조회한다. 저장해 둔 값이 있으면 바로 보여 주고, 실행마다 한 번 새로 받아 갱신한다.
@Observable
final class HolidayStore {
    enum Status: Equatable {
        case loading
        case loaded
        case failed
    }

    typealias Fetch = @Sendable (CalendarMonth) async throws -> [Holiday]

    private var cache: [String: [Holiday]] = [:]
    private var statuses: [String: Status] = [:]
    @ObservationIgnored private var refreshed: Set<String> = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: Fetch
    private let cacheKey = "ringee.holidays"

    init(defaults: UserDefaults = .standard, fetch: @escaping Fetch = { try await HolidayAPI.fetch($0) }) {
        self.defaults = defaults
        self.fetch = fetch
        if let data = defaults.data(forKey: cacheKey), let decoded = try? JSONDecoder().decode([String: [Holiday]].self, from: data) {
            cache = decoded
        }
    }

    /// 저장해 둔 그 달의 공휴일. 받아 온 적이 없으면 nil.
    func holidays(in month: CalendarMonth) -> [Holiday]? { cache[month.key] }

    /// 저장해 둔 값이 없을 때 보여 줄 상태
    func status(for month: CalendarMonth) -> Status {
        statuses[month.key] ?? (cache[month.key] == nil ? .loading : .loaded)
    }

    /// 그날의 공휴일 이름 (여러 개면 " · " 로 잇는다). 받아 온 달에 한해서만 안다.
    func name(for day: CalendarDay) -> String? {
        let names = (cache[CalendarMonth(day).key] ?? []).filter { $0.day == day }.map(\.name)
        return names.isEmpty ? nil : names.joined(separator: " · ")
    }

    /// 그 달의 공휴일을 받아 온다. 이번 실행에서 이미 받았으면 다시 받지 않는다 (`force` 면 다시 받는다).
    /// 실패해도 저장해 둔 값은 그대로 둔다.
    func load(_ month: CalendarMonth, force: Bool = false) async {
        guard force || !refreshed.contains(month.key), statuses[month.key] != .loading || cache[month.key] != nil || force else { return }
        refreshed.insert(month.key)
        statuses[month.key] = .loading
        do {
            let holidays = try await fetch(month)
            cache[month.key] = holidays
            statuses[month.key] = .loaded
            defaults.set(try? JSONEncoder().encode(cache), forKey: cacheKey)
        } catch {
            refreshed.remove(month.key)
            statuses[month.key] = .failed
        }
    }
}
