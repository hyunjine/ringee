import Foundation
import Testing
@testable import Ringee

struct CookingTimerTests {
    @Test func timeTextUnderAnHour() {
        #expect(CookingTimer(minutes: 5).timeText == "5:00")
        #expect(CookingTimer(minutes: 3, seconds: 30).timeText == "3:30")
        #expect(CookingTimer(seconds: 9).timeText == "0:09")
        #expect(CookingTimer(durationSeconds: 0).timeText == "0:00")
    }

    @Test func timeTextWithHours() {
        #expect(CookingTimer(hours: 1, minutes: 5).timeText == "1:05:00")
        #expect(CookingTimer(hours: 12, minutes: 30, seconds: 7).timeText == "12:30:07")
    }

    @Test func durationTextOmitsZeroUnits() {
        #expect(CookingTimer(minutes: 4, seconds: 30).durationText == "4분 30초")
        #expect(CookingTimer(minutes: 5).durationText == "5분")
        #expect(CookingTimer(seconds: 30).durationText == "30초")
        #expect(CookingTimer(hours: 1, minutes: 5).durationText == "1시간 5분")
        #expect(CookingTimer(hours: 2).durationText == "2시간")
        #expect(CookingTimer(durationSeconds: 0).durationText == "0초")
    }

    @Test func compactDurationText() {
        #expect(CookingTimer(minutes: 3, seconds: 30).compactDurationText == "3분30초")
        #expect(CookingTimer(hours: 1, seconds: 5).compactDurationText == "1시간5초")
    }

    @Test func displayNameFallsBackToDuration() {
        #expect(CookingTimer(label: "너구리", minutes: 5).displayName == "너구리")
        #expect(CookingTimer(label: "", minutes: 4, seconds: 30).displayName == "4분 30초")
        #expect(CookingTimer(label: "  ", minutes: 4, seconds: 30).displayName == "4분 30초")
    }

    @Test func componentsAndClamping() {
        var timer = CookingTimer(hours: 1, minutes: 2, seconds: 3)
        #expect(timer.durationSeconds == 3723)
        #expect((timer.hours, timer.minutes, timer.seconds) == (1, 2, 3))

        timer.minutes = 30
        #expect(timer.timeText == "1:30:03")

        timer.add(seconds: 100_000)
        #expect(timer.durationSeconds == CookingTimer.maxDurationSeconds)
        #expect(timer.timeText == "23:59:59")

        #expect(CookingTimer(durationSeconds: -5).durationSeconds == 0)
        #expect(!CookingTimer(durationSeconds: 0).isValid)
        #expect(CookingTimer(seconds: 1).isValid)
    }

    @Test func codableRoundTrip() throws {
        let timer = CookingTimer(label: "반숙 달걀", minutes: 7, sound: .chime)
        let decoded = try JSONDecoder().decode(CookingTimer.self, from: JSONEncoder().encode(timer))
        #expect(decoded == timer)
    }
}

@MainActor
struct CookingTimerStoreTests {
    private func makeDefaults() -> UserDefaults {
        let suite = "ringee.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func addKeepsOrderAndPersists() {
        let defaults = makeDefaults()
        let store = CookingTimerStore(defaults: defaults)
        let a = CookingTimer(label: "너구리", minutes: 5)
        let b = CookingTimer(label: "반숙 달걀", minutes: 7)
        store.add(a)
        store.add(b)
        #expect(store.timers.map(\.id) == [a.id, b.id])

        let reloaded = CookingTimerStore(defaults: defaults)
        #expect(reloaded.timers == [a, b])
    }

    @Test func updateKeepsPosition() {
        let store = CookingTimerStore(defaults: makeDefaults())
        let a = CookingTimer(label: "너구리", minutes: 5)
        let b = CookingTimer(label: "반숙 달걀", minutes: 7)
        store.add(a)
        store.add(b)

        var edited = a
        edited.label = "신라면"
        edited.minutes = 4
        store.update(edited)

        #expect(store.timers.map(\.id) == [a.id, b.id])
        #expect(store.timer(id: a.id)?.label == "신라면")
        #expect(store.timer(id: a.id)?.timeText == "4:00")
    }

    @Test func moveReordersAndPersists() {
        let defaults = makeDefaults()
        let store = CookingTimerStore(defaults: defaults)
        let timers = (1...4).map { CookingTimer(label: "\($0)", minutes: $0) }
        timers.forEach(store.add)

        store.move(fromOffsets: IndexSet(integer: 3), toOffset: 0)
        #expect(store.timers.map(\.label) == ["4", "1", "2", "3"])

        #expect(CookingTimerStore(defaults: defaults).timers.map(\.label) == ["4", "1", "2", "3"])
    }

    @Test func deleteRemovesAndPersists() {
        let defaults = makeDefaults()
        let store = CookingTimerStore(defaults: defaults)
        let timers = (1...3).map { CookingTimer(label: "\($0)", minutes: $0) }
        timers.forEach(store.add)

        store.delete(id: timers[1].id)
        #expect(store.timers.map(\.label) == ["1", "3"])

        store.delete(atOffsets: IndexSet(integer: 0))
        #expect(store.timers.map(\.label) == ["3"])
        #expect(CookingTimerStore(defaults: defaults).timers.map(\.label) == ["3"])
    }
}
