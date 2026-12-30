import AlarmKit
import SwiftUI

/// 등록된 알람 목록. 출근(사무실 · 재택) → 일반 그룹 → 빠른 알람 순서로 보여 준다.
/// 오른쪽 위 + 메뉴에서 그룹을 골라 새 알람을 추가하고, 행을 누르면 편집한다.
/// 빠른 알람은 섹션의 버튼을 누르면 바로 등록되고 편집은 없다. (#67) 제목 줄 오른쪽에서 사운드를 고른다. (#73)
/// 왼쪽 위 달력 버튼으로 쉬는 날 시트를 열고, 오늘 · 내일이 쉬는 날이면 맨 위에 안내를 보여 준다. (#82)
struct AlarmListView: View {
    /// 쉬는 날 시트. `month` 가 있으면 그 달부터 보여 준다 (말일 알림을 누른 경우).
    private struct DaysOffRoute: Identifiable {
        let id = UUID()
        var month: CalendarMonth?
    }

    /// + 메뉴에서 고른 그룹으로 여는 추가 시트
    private struct AddRoute: Identifiable {
        let id = UUID()
        let group: AlarmGroup
    }

    @Environment(AlarmStore.self) private var store
    @Environment(CustomSoundStore.self) private var customSounds
    @Environment(HolidayStore.self) private var holidays
    @Environment(DayOffReminderStore.self) private var reminder
    @Environment(\.openURL) private var openURL
    @State private var daysOffRoute: DaysOffRoute?
    @State private var addRoute: AddRoute?
    @State private var editingItem: AlarmItem?
    @State private var isPickingQuickSound = false
    @State private var errorTitle = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if store.authorizationState == .denied {
                    deniedView
                } else {
                    // 날짜가 바뀌면 쉬는 날 안내가 바뀌도록 1분마다 다시 그린다.
                    TimelineView(.everyMinute) { context in
                        list(now: context.date)
                    }
                }
            }
            .glassNavigationTitle("알람")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        daysOffRoute = DaysOffRoute()
                    } label: {
                        Image(systemName: "calendar")
                    }
                    .accessibilityLabel("쉬는 날")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    addMenu
                }
                .sharedBackgroundVisibility(.hidden)
            }
            .sheet(item: $daysOffRoute) { route in
                DaysOffView(daysOff: store.daysOff, month: route.month)
            }
            .onChange(of: reminder.requestedMonth, initial: true) { _, month in
                // 말일 알림을 눌렀다. 다른 시트를 닫고 다음 달 달력을 연다.
                guard let month else { return }
                reminder.requestedMonth = nil
                addRoute = nil
                editingItem = nil
                isPickingQuickSound = false
                daysOffRoute = DaysOffRoute(month: month)
            }
            .sheet(item: $addRoute) { route in
                AlarmEditView(group: route.group, commuteSchedule: store.commuteSchedule)
            }
            .sheet(item: $editingItem) { item in
                AlarmEditView(editing: item, commuteSchedule: store.commuteSchedule)
            }
            .sheet(isPresented: $isPickingQuickSound) {
                QuickAlarmSoundView(sound: store.quickAlarmSound)
            }
            .alert(
                errorTitle,
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("확인", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .onChange(of: store.backgroundCancelFailures) { showError(AlarmStore.StoreError.cancelFailed) }
        }
    }

    private func showError(_ error: any Error) {
        errorTitle = if case AlarmStore.StoreError.cancelFailed = error { "알람을 끄지 못했습니다" } else { "알람을 켜지 못했습니다" }
        errorMessage = error.localizedDescription
    }

    /// 삭제하거나 끈다. AlarmKit 에서 취소하지 못하면 행이 남고 오류를 보여 준다.
    private func cancel(_ action: () throws -> Void) {
        do { try action() } catch { showError(error) }
    }

    /// 사무실 · 재택 · 일반 중 하나를 골라 추가 시트를 연다. 출근 그룹 사용 여부와 상관없이 항상 세 항목을 보여 준다.
    private var addMenu: some View {
        Menu {
            ForEach(AlarmGroup.allCases) { group in
                Button {
                    addRoute = AddRoute(group: group)
                } label: {
                    Label(group.title, systemImage: group.systemImage)
                }
                .accessibilityLabel("\(group.title) 알람 추가")
            }
        } label: {
            // 디자인: 44pt 파란 Prominent 글래스 원 + 19pt Semibold plus.
            // Menu 에 `.buttonStyle(.glassProminent)` 를 주면 툴바가 라벨을 커스텀 뷰로 감싸 탭이 메뉴로 전달되지 않을 수 있어,
            // 버튼 스타일 없이 라벨에 직접 글래스를 그린다.
            Image(systemName: "plus")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.tint(.blue).interactive(), in: .circle)
                .contentShape(.circle)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("알람 추가")
    }

    /// 출근 그룹은 알람이 없어도 하위 그룹(사무실 · 재택)을 항상 보여 주고, 일반 그룹은 알람이 있을 때만 보여 준다.
    /// 빠른 알람은 버튼을 항상 보여 준다.
    /// 간격은 디자인 `01 알람 목록` 기준: 그룹 제목 22pt Bold (높이 33pt), 하위 그룹 캡션 13pt (위아래 8pt),
    /// 하위 그룹 카드 사이 10pt, 출근 ↔ 일반 ↔ 빠른 알람 사이 20pt, 일반 제목 ↔ 카드 12pt.
    /// List 가 섹션 헤더에 더하는 여백을 빼고 시뮬레이터에서 픽셀로 맞춘 값이라 숫자가 디자인 값과 조금 다르다.
    private func list(now: Date) -> some View {
        List {
            dayOffNotice(now: now)

            ForEach(AlarmGroup.commuteGroups) { group in
                Section {
                    groupRows(for: group)
                } header: {
                    VStack(alignment: .leading, spacing: 0) {
                        if group == AlarmGroup.commuteGroups.first {
                            GroupTitle(title: AlarmGroup.commuteTitle)
                        }
                        Text(group.caption(weekdays: store.commuteWeekdays(for: group)))
                            .font(.footnote)
                            // List 헤더에서 `.secondary` 는 더 옅게 그려져 디자인 Labels/Secondary (#3C3C43 60%) 를 직접 쓴다.
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                            .padding(.horizontal, 2)
                            .padding(.top, group == AlarmGroup.commuteGroups.first ? 8 : 5)
                            .padding(.bottom, 8)
                            .accessibilityLabel(group.accessibilityCaption(weekdays: store.commuteWeekdays(for: group)))
                    }
                    .sectionHeaderStyle()
                }
                .listSectionSpacing(group == AlarmGroup.commuteGroups.last ? 21 : 7)
            }

            let generalItems = AlarmGroup.items(in: .general, from: store.items)
            if !generalItems.isEmpty {
                Section {
                    groupRows(for: .general)
                } header: {
                    GroupTitle(title: AlarmGroup.general.title)
                        .padding(.bottom, 12)
                        .sectionHeaderStyle()
                }
                .listSectionSpacing(21)
            }

            quickSection
        }
        .listStyle(.insetGrouped)
        .animation(.default, value: store.quickAlarms)
        // 디자인 `List` 위 여백 0: 내비게이션 바 바로 아래에서 "출근" 제목이 시작한다.
        .contentMargins(.top, 3, for: .scrollContent)
    }

    /// 오늘이나 내일이 쉬는 날이면 맨 위에 보여 주는 안내 (디자인 `Day Off Notice`). 누르면 쉬는 날 시트를 연다.
    @ViewBuilder
    private func dayOffNotice(now: Date) -> some View {
        Group {
            if let notice = DayOffNotice(daysOff: store.daysOff, now: now, holidayName: { holidays.name(for: $0) }) {
                Section {
                    Button {
                        daysOffRoute = DaysOffRoute()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "calendar")
                                .font(.system(size: 22))
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(notice.title)
                                    .font(.headline)
                                    .foregroundStyle(Color(uiColor: .label))
                                Text(notice.subtitle())
                                    .font(.footnote)
                                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                            }
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color(uiColor: .tertiaryLabel))
                        }
                        .padding(.vertical, 12)
                        .padding(.leading, 20)
                        .padding(.trailing, 16)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(notice.accessibilityLabel())
                    .accessibilityAddTraits(.isButton)
                    .task(id: notice.day) { await holidays.load(CalendarMonth(notice.day)) }
                }
                .listSectionSpacing(21)
            }
        }
    }

    /// 버튼은 섹션 헤더에 둔다. 알람이 없으면 카드 없이 제목과 버튼만 남고, 행이 아니라서 버튼마다 따로 눌린다.
    private var quickSection: some View {
        Section {
            ForEach(store.quickAlarms) { alarm in
                AlarmRow(time: alarm.fireDate, isEnabled: quickEnabledBinding(for: alarm), onTap: nil) {
                    TimelineView(.periodic(from: alarm.remainingTextStart, by: 60)) { context in
                        Text(alarm.subtitle(state: store.quickAlarmStates[alarm.id], now: context.date))
                    }
                }
            }
            .onDelete { offsets in
                offsets.map { store.quickAlarms[$0] }.forEach { alarm in cancel { try store.deleteQuickAlarm(alarm) } }
            }
        } header: {
            VStack(alignment: .leading, spacing: 0) {
                QuickAlarmTitleRow(soundName: customSounds.title(for: store.quickAlarmSound)) {
                    isPickingQuickSound = true
                }
                QuickAlarmButtons(onTap: addQuickAlarm)
            }
            .sectionHeaderStyle()
        }
        // 섹션 간격 21pt 는 위아래 섹션이 반씩 나눠 갖는다. 제목 줄 위의 터치 영역만큼 이 섹션 몫을 줄여 보이는 간격은 그대로 둔다.
        .listSectionMargins(.top, 10.5 - QuickAlarmTitleRow.topTouchInset)
    }

    /// 누른 순간을 기준으로 바로 등록하고, 등록되면 VoiceOver 로 울릴 시각을 알린다.
    private func addQuickAlarm(minutes: Int) {
        let tappedAt = Date.now
        Task {
            do {
                guard let alarm = try await store.addQuickAlarm(minutes: minutes, at: tappedAt) else { return }
                var announcement = AttributedString(alarm.registeredAnnouncement())
                announcement.accessibilitySpeechAnnouncementPriority = .high
                AccessibilityNotification.Announcement(announcement).post()
            } catch {
                showError(error)
            }
        }
    }

    /// 빠른 알람은 켜진 동안만 목록에 있다. 토글을 끄면 지운다.
    private func quickEnabledBinding(for alarm: QuickAlarm) -> Binding<Bool> {
        Binding(
            get: { true },
            set: { if !$0 { cancel { try store.deleteQuickAlarm(alarm) } } }
        )
    }

    @ViewBuilder
    private func groupRows(for group: AlarmGroup) -> some View {
        let items = AlarmGroup.items(in: group, from: store.items)
        if items.isEmpty {
            EmptyGroupRow(group: group)
        } else {
            ForEach(items) { item in
                AlarmRow(time: item.timeOfDay, isEnabled: enabledBinding(for: item)) {
                    editingItem = item
                } subtitle: {
                    Text(item.listSubtitle)
                }
            }
            .onDelete { offsets in
                offsets.map { items[$0] }.forEach { item in cancel { try store.delete(item) } }
            }
        }
    }

    /// 토글을 바꾸면 AlarmKit 등록 · 취소를 함께 처리한다.
    private func enabledBinding(for item: AlarmItem) -> Binding<Bool> {
        Binding(
            get: { item.isEnabled },
            set: { enabled in
                Task {
                    do {
                        try await store.setEnabled(item, enabled)
                    } catch {
                        showError(error)
                    }
                }
            }
        )
    }

    private var deniedView: some View {
        RingeeContentUnavailableView(
            "알람 권한 꺼짐",
            systemImage: "alarm.waves.left.and.right",
            description: "설정에서 링링의 알람 권한을 허용해야 알람이 울립니다."
        ) {
            Button("설정 열기") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
            .buttonStyle(.glassProminent)
            .font(.system(size: 17, weight: .medium))
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

/// 알람 한 줄 (디자인 `Ringee/Alarm Row`). 텍스트 영역을 누르면 편집하고, 오른쪽 토글로 켜고 끈다.
/// `onTap` 이 nil 이면 (빠른 알람) 텍스트를 눌러도 아무 일이 없고 VoiceOver 도 버튼으로 읽지 않는다.
/// 시각 48pt Light · 부제 15pt (간격 10pt), 좌우 20pt · 위아래 12pt 여백. 꺼진 알람은 텍스트를 Labels/Secondary (#3C3C43 60%) 로 흐리게 보여 준다.
/// 버튼 안에서 `.secondary` 는 중립 회색(#7F7F7F)으로 그려져 디자인과 달라서 시스템 라벨 색을 직접 쓴다.
private struct AlarmRow<Subtitle: View>: View {
    let time: Date
    @Binding var isEnabled: Bool
    let onTap: (() -> Void)?
    @ViewBuilder let subtitle: Subtitle

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let onTap {
                    Button(action: onTap) { texts }
                        .buttonStyle(.plain)
                } else {
                    texts.accessibilityElement(children: .combine)
                }
            }
            .accessibilityValue(isEnabled ? "켜짐" : "꺼짐")
            // 구분선은 행 텍스트 시작점(20pt)에 맞춘다 (디자인 `Ringee/List Separator`).
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

            Toggle("알람 켜기", isOn: $isEnabled)
                .labelsHidden()
                .padding(.trailing, 2) // 시스템 토글이 디자인보다 2pt 오른쪽에 그려지는 것 보정
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .listRowInsets(EdgeInsets())
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(time, format: .dateTime.hour().minute())
                .font(.system(size: 48, weight: .light))
                .monospacedDigit()
            subtitle
                .font(.subheadline)
                .frame(minHeight: 20) // Subheadline 줄 높이 20pt
        }
        .lineLimit(1)
        .foregroundStyle(Color(uiColor: isEnabled ? .label : .secondaryLabel))
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}

/// 빠른 알람 제목 줄 (디자인 `Group Title 빠른 알람`). 왼쪽 제목, 오른쪽 끝에 지금 고른 사운드 버튼 (15pt, 요소 간격 4pt).
/// 이름이 길면 이름만 뒤를 줄이고 제목은 줄이지 않는다.
/// 바로 아래가 시간 버튼의 터치 영역이라, 사운드 버튼의 터치 영역은 위로만 `topTouchInset` 을 넓혀 44pt 를 채운다.
private struct QuickAlarmTitleRow: View {
    /// 제목 줄 높이 33pt + 11pt = 44pt. 섹션 헤더 밖은 눌리지 않아 헤더 안에 두고, 위 섹션 간격에서 그만큼 뺀다.
    static let topTouchInset: CGFloat = 11

    let soundName: String
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            GroupTitle(title: QuickAlarm.title)
                .fixedSize()
                .padding(.top, Self.topTouchInset)
            Spacer(minLength: 12)
            Button(action: onTap) {
                HStack(spacing: 4) {
                    Image(systemName: "music.note")
                    Text(soundName)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.right")
                        .font(.footnote)
                }
                .font(.subheadline)
                .foregroundStyle(.tint)
                .frame(maxHeight: .infinity)
                .padding(.top, Self.topTouchInset)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("빠른 알람 사운드, \(soundName)")
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// 빠른 알람 버튼 줄 (5분 · 10분 · 20분 · 30분 · 1시간). 시스템 Medium 버튼(높이 34pt)을 8pt 간격으로 왼쪽부터 둔다.
/// 위 8pt (제목과의 간격) · 아래 8pt 까지 터치 영역으로 써서 44pt 를 넘기고, 2pt 를 더해 카드와 10pt 를 띄운다.
/// 글자를 크게 써서 한 줄에 안 들어가면 가로로 스크롤한다.
private struct QuickAlarmButtons: View {
    let onTap: (Int) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal) { row }
                .scrollIndicators(.hidden)
                .scrollClipDisabled() // 버튼 그림자가 잘리지 않게
        }
        .padding(.bottom, 2)
    }

    private var row: some View {
        HStack(spacing: 8) {
            ForEach(QuickAlarm.minuteOptions, id: \.self) { minutes in
                let duration = QuickAlarm.durationText(minutes: minutes)
                Button(duration) { onTap(minutes) }
                    .buttonStyle(.glassProminent)
                    .controlSize(.regular)
                    .fixedSize()
                    .accessibilityLabel("\(duration) 뒤 알람 추가")
                    .padding(.vertical, 8)
                    .contentShape(.rect)
            }
        }
    }
}

/// 그룹 제목 ("출근" · "일반" · "빠른 알람"). Title2 Bold, primary.
private struct GroupTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title2.bold())
            .foregroundStyle(Color(uiColor: .label))
            .frame(minHeight: 33, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

private extension View {
    /// List 섹션 헤더의 기본 들여쓰기 · 대문자 변환 · 색을 없애고, 카드 왼쪽 끝(16pt)에 맞춘다.
    func sectionHeaderStyle() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .textCase(nil)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }
}

/// 알람이 없는 하위 그룹에 보여 주는 안내 (디자인 `Ringee/Content Unavailable`, 카드 없이 배경 위에 둔다).
private struct EmptyGroupRow: View {
    let group: AlarmGroup

    var body: some View {
        RingeeContentUnavailableView(
            "알람 없음",
            systemImage: group.systemImage,
            description: "오른쪽 위 + 버튼으로 \(group.title) 알람을 추가해 보세요."
        )
        .padding(.vertical, 8)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }
}

#Preview {
    AlarmListView()
        .environment(AlarmStore())
        .environment(CustomSoundStore())
        .environment(CookingTimerStore())
}
