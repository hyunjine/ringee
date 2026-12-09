import Foundation
import Testing
@testable import Ringee

struct CookingTimerDraftTests {
    @Test func newDraftStartsEmpty() {
        let draft = CookingTimerDraft()
        #expect(draft.isNew)
        #expect(draft.title == "새 타이머")
        #expect(draft.timer.durationSeconds == 0)
        #expect(draft.timer.sound == .systemDefault)
        #expect(!draft.canSave)
        #expect(!draft.hasChanges)
    }

    @Test func editDraftOpensWithSavedValues() {
        let saved = CookingTimer(label: "너구리", minutes: 5, sound: .bell)
        let draft = CookingTimerDraft(editing: saved)
        #expect(!draft.isNew)
        #expect(draft.timer == saved)
        #expect(draft.title == "너구리")
        #expect(draft.canSave)
        #expect(!draft.hasChanges)
    }

    @Test func editTitleFollowsLabelLive() {
        var draft = CookingTimerDraft(editing: CookingTimer(label: "너구리", minutes: 5))
        draft.timer.label = "신라면"
        #expect(draft.title == "신라면")
        draft.timer.label = ""
        #expect(draft.title == "5분")
        draft.timer.seconds = 30
        #expect(draft.title == "5분 30초")
    }

    @Test func quickAddAccumulatesAndClamps() {
        var draft = CookingTimerDraft()
        draft.quickAdd(.tenSeconds)
        draft.quickAdd(.thirtySeconds)
        draft.quickAdd(.oneMinute)
        draft.quickAdd(.fiveMinutes)
        #expect(draft.timer.durationSeconds == 400)
        #expect((draft.timer.hours, draft.timer.minutes, draft.timer.seconds) == (0, 6, 40))
        #expect(draft.canSave)
        #expect(draft.hasChanges)

        draft.timer.hours = 23
        draft.timer.minutes = 59
        draft.timer.seconds = 55
        draft.quickAdd(.tenSeconds)
        #expect(draft.timer.durationSeconds == CookingTimer.maxDurationSeconds)
    }

    @Test func wheelsBackToZeroDisablesSave() {
        var draft = CookingTimerDraft()
        draft.timer.minutes = 3
        #expect(draft.canSave)
        draft.timer.minutes = 0
        #expect(!draft.canSave)
    }

    @Test func hasChangesIgnoresSurroundingWhitespace() {
        var draft = CookingTimerDraft(editing: CookingTimer(label: "너구리", minutes: 5))
        draft.timer.label = "  너구리 "
        #expect(!draft.hasChanges)
        #expect(draft.result.label == "너구리")

        draft.timer.sound = .chime
        #expect(draft.hasChanges)
    }

    @Test func resultKeepsIdentity() {
        let saved = CookingTimer(label: "달걀", minutes: 7)
        var draft = CookingTimerDraft(editing: saved)
        draft.timer.minutes = 8
        #expect(draft.result.id == saved.id)
        #expect(draft.result.durationSeconds == 480)
    }

    @Test func chipTitles() {
        #expect(CookingTimerDraft.QuickAdd.allCases.map(\.title) == ["+10초", "+30초", "+1분", "+5분"])
    }
}
