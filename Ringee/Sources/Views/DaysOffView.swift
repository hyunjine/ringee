import SwiftUI

/// 쉬는 날 시트 (디자인 02, #82). 달력에서 출근 알람이 울리지 않을 날짜를 지정한다.
/// X 는 바꾼 내용을 버리고 ✓ 는 저장한다. 그 달의 공휴일은 빨간 숫자와 목록으로 보여 주기만 하고, 직접 지정해야 쉬는 날이 된다.
struct DaysOffView: View {
    @Environment(AlarmStore.self) private var store
    @Environment(HolidayStore.self) private var holidays
    @Environment(DayOffReminderStore.self) private var reminder
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var selection: Set<CalendarDay>
    @State private var month: CalendarMonth
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var showsNotificationDenied = false
    @State private var hasLoadedFirstMonth = false

    private let today: CalendarDay
    private let firstMonth: CalendarMonth
    /// 이번 달부터 12개월 뒤까지 넘겨 볼 수 있다.
    static let monthsAhead = 12
    private static let calendarID = "calendar"

    /// `daysOff` 는 시트를 여는 시점의 저장된 쉬는 날, `month` 는 처음 보여 줄 달(없으면 이번 달)이다.
    init(daysOff: Set<CalendarDay>, month: CalendarMonth? = nil, now: Date = .now) {
        let today = CalendarDay(now)
        let first = CalendarMonth(today)
        self.today = today
        firstMonth = first
        _selection = State(initialValue: daysOff)
        _month = State(initialValue: min(max(month ?? first, first), first.adding(months: Self.monthsAhead)))
    }

    private var monthHolidays: [Holiday]? { holidays.holidays(in: month) }
    /// 지정한 날이 있는데 공휴일을 받아 온 적이 없는 달. 「지정한 날」 에 공휴일 이름을 보여 주려면 필요하다.
    private var monthsMissingHolidays: [CalendarMonth] {
        Set(selection.map { CalendarMonth($0) }).filter { holidays.holidays(in: $0) == nil }.sorted()
    }
    private var holidayDays: Set<CalendarDay> { Set((monthHolidays ?? []).map(\.day)) }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        DaysOffCalendar(
                            month: $month,
                            selection: $selection,
                            today: today,
                            range: firstMonth...firstMonth.adding(months: Self.monthsAhead),
                            holidayName: { holidays.name(for: $0) }
                        )
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                        .id(Self.calendarID)
                    } footer: {
                        Text("쉬는 날에는 출근 알람이 울리지 않아요. 일반 알람과 빠른 알람은 그대로 울려요.")
                    }

                    holidaySection

                    selectedSection { day in
                        month = CalendarMonth(day)
                        withAnimation { proxy.scrollTo(Self.calendarID, anchor: .top) }
                    }

                    Section {
                        Toggle("매월 말일에 알림", isOn: reminderBinding)
                    } footer: {
                        Text("매월 마지막 날 저녁 8시에 알려 드려요. 누르면 다음 달 쉬는 날을 지정할 수 있어요.")
                    }
                }
            }
            .navigationTitle("쉬는 날")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() }
                        .accessibilityLabel("닫기")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm, action: save)
                        .disabled(isSaving)
                        .accessibilityLabel("저장")
                }
            }
            .task(id: month) {
                // 빠르게 넘기는 동안 지나간 달은 조회하지 않는다. 시작한 조회는 달을 넘겨도 끝까지 받아 저장한다.
                if hasLoadedFirstMonth {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled else { return }
                }
                hasLoadedFirstMonth = true
                Task { [month] in await holidays.load(month) }
            }
            .task {
                for month in monthsMissingHolidays where month != self.month { await holidays.load(month) }
            }
            .alert("쉬는 날을 알람에 반영하지 못했습니다", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil; dismiss() } })) {
                Button("확인", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .alert("알림이 꺼져 있습니다", isPresented: $showsNotificationDenied) {
                Button("설정 열기") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button("확인", role: .cancel) {}
            } message: {
                Text("설정에서 알림을 허용해 주세요.")
            }
        }
        .presentationDragIndicator(.visible)
    }

    /// 그 달의 공휴일. 행을 누르면 달력에서 그 날짜를 누른 것과 같다. 공휴일이 없는 달에는 섹션을 숨긴다.
    @ViewBuilder
    private var holidaySection: some View {
        if let monthHolidays {
            if !monthHolidays.isEmpty {
                Section("\(month.month)월 공휴일") {
                    ForEach(monthHolidays) { holiday in
                        holidayRow(holiday)
                    }
                    Button("공휴일 모두 선택") {
                        selection.formUnion(holidayDays.filter { $0 >= today })
                    }
                    .foregroundStyle(.tint)
                    .disabled(holidayDays.filter { $0 >= today }.isSubset(of: selection))
                }
            }
        } else {
            Section("\(month.month)월 공휴일") {
                if holidays.status(for: month) == .failed {
                    HStack {
                        Text("공휴일을 불러오지 못했어요")
                            .foregroundStyle(Color(.secondaryLabel))
                        Spacer()
                        Button("다시 시도") {
                            Task { await holidays.load(month, force: true) }
                        }
                        .buttonStyle(.borderless)
                    }
                } else {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("공휴일 불러오는 중…")
                            .foregroundStyle(Color(.secondaryLabel))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// 모든 달의 지정한 날 (저장하기 전의 선택). 누르면 달력이 그 달로 넘어가고, 왼쪽으로 밀면 지정을 푼다.
    @ViewBuilder
    private func selectedSection(onTap: @escaping (CalendarDay) -> Void) -> some View {
        if !selection.isEmpty {
            Section("지정한 날 \(selection.count)일") {
                ForEach(selection.sorted(), id: \.self) { day in
                    let holiday = holidays.name(for: day)
                    Button {
                        onTap(day)
                    } label: {
                        // 글자를 아주 크게 쓰면 한 줄에 안 들어가므로 이름을 날짜 아래에 둔다.
                        let layout = dynamicTypeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                            : AnyLayout(HStackLayout(spacing: 12))
                        layout {
                            Text(day.text(currentYear: today.year))
                                .foregroundStyle(Color(.label))
                                .monospacedDigit()
                                .layoutPriority(1)
                            if let holiday {
                                Text(holiday)
                                    .foregroundStyle(Color(.secondaryLabel))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .frame(maxWidth: .infinity, alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .accessibilityLabel(([day.spokenText(currentYear: today.year)] + [holiday].compactMap { $0 }).joined(separator: ", "))
                    .accessibilityHint("누르면 달력에서 보기")
                    .swipeActions(edge: .trailing) {
                        Button("해제", role: .destructive) { selection.remove(day) }
                    }
                }
            }
        }
    }

    private func holidayRow(_ holiday: Holiday) -> some View {
        let isSelected = selection.contains(holiday.day)
        let isPast = holiday.day < today
        return Button {
            toggle(holiday.day)
        } label: {
            HStack {
                Text(holiday.name)
                    .foregroundStyle(Color(isPast ? .tertiaryLabel : .label))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 12)
                Text("\(holiday.day.day)일 (\(holiday.day.weekday().shortName))")
                    .foregroundStyle(Color(isPast ? .tertiaryLabel : .secondaryLabel))
                    .monospacedDigit()
                    .fixedSize()
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .fontWeight(.semibold)
                }
            }
            .contentShape(.rect)
        }
        .disabled(isPast)
        .accessibilityLabel("\(holiday.name), \(holiday.day.spokenText())")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func toggle(_ day: CalendarDay) {
        guard day >= today else { return }
        if selection.contains(day) { selection.remove(day) } else { selection.insert(day) }
    }

    private var reminderBinding: Binding<Bool> {
        Binding(
            get: { reminder.isEnabled },
            set: { enabled in
                Task {
                    if await !reminder.setEnabled(enabled) { showsNotificationDenied = true }
                }
            }
        )
    }

    private func save() {
        isSaving = true
        Task {
            do {
                try await store.setDaysOff(selection)
                dismiss()
            } catch AlarmStore.StoreError.alarmActive {
                errorMessage = "지금 울리거나 다시 알림을 기다리는 출근 알람이 있어요. 그 알람을 끈 뒤 링링을 다시 열면 쉬는 날이 반영돼요."
            } catch {
                // 저장은 됐지만 일부 알람에 반영하지 못했다. 알린 뒤 닫는다.
                errorMessage = "일부 출근 알람은 쉬는 날에도 울릴 수 있습니다. 앱을 다시 열면 다시 시도합니다."
            }
            isSaving = false
        }
    }
}

/// 한 달 달력. 날짜를 누르면 지정 · 해제하고, 날짜 칸을 좌우로 밀거나 화살표를 눌러 달을 넘긴다.
/// 달마다 주 수가 달라도 아래 내용이 움직이지 않도록 날짜 칸은 항상 6주 높이다.
/// 지난 날짜는 흐리게 보이고 누를 수 없다. 오늘은 파란 숫자, 일요일과 공휴일은 빨간 숫자, 지정한 날은 검은 원이다.
private struct DaysOffCalendar: View {
    @Binding var month: CalendarMonth
    @Binding var selection: Set<CalendarDay>
    let today: CalendarDay
    let range: ClosedRange<CalendarMonth>
    let holidayName: (CalendarDay) -> String?
    /// 화면에 보이는 쪽. `month` 와 서로 맞춘다.
    @State private var page: CalendarMonth?

    private static let cellHeight: CGFloat = 38
    private static let weekSpacing: CGFloat = 7
    private static let gridHeight = CGFloat(CalendarMonth.maxWeeks) * (cellHeight + weekSpacing) - weekSpacing

    init(
        month: Binding<CalendarMonth>,
        selection: Binding<Set<CalendarDay>>,
        today: CalendarDay,
        range: ClosedRange<CalendarMonth>,
        holidayName: @escaping (CalendarDay) -> String?
    ) {
        _month = month
        _selection = selection
        self.today = today
        self.range = range
        self.holidayName = holidayName
        _page = State(initialValue: month.wrappedValue)
    }

    private var months: [CalendarMonth] {
        Array(sequence(first: range.lowerBound) { $0 < range.upperBound ? $0.adding(months: 1) : nil })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(month.title)
                    .font(.body.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                HStack(spacing: 28) {
                    stepButton("chevron.left", label: "이전 달", months: -1)
                    stepButton("chevron.right", label: "다음 달", months: 1)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 6)
            .frame(height: 40)

            HStack(spacing: 0) {
                ForEach(AlarmWeekday.allCases) { weekday in
                    Text(weekday.shortName)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color(.tertiaryLabel))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 20)
            .padding(.top, 8)
            .accessibilityHidden(true)

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(months, id: \.self) { month in
                        grid(month)
                            .containerRelativeFrame(.horizontal)
                            .accessibilityHidden(month != self.month)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $page)
            .scrollIndicators(.hidden)
            .frame(height: Self.gridHeight)
            .padding(.top, 7)
            .padding(.bottom, 8)
            .onChange(of: page) { _, page in
                if let page, page != month { month = page }
            }
            .onChange(of: month) { old, month in
                guard page != month else { return }
                // 옆 달은 넘기는 모습을 보여 주고, 먼 달은 바로 보여 준다.
                if month == old.adding(months: 1) || month == old.adding(months: -1) {
                    withAnimation { page = month }
                } else {
                    page = month
                }
            }
        }
    }

    private func grid(_ month: CalendarMonth) -> some View {
        VStack(spacing: Self.weekSpacing) {
            ForEach(Array(month.weeks().enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                        Group {
                            if let day { dayCell(day) } else { Color.clear.frame(height: Self.cellHeight) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .frame(height: Self.gridHeight, alignment: .top)
    }

    private func stepButton(_ systemImage: String, label: String, months: Int) -> some View {
        let target = month.adding(months: months)
        let isEnabled = range.contains(target)
        return Button {
            month = target
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color(isEnabled ? .label : .tertiaryLabel))
                .frame(width: 24, height: 38)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }

    private func dayCell(_ day: CalendarDay) -> some View {
        let isSelected = selection.contains(day)
        let isPast = day < today
        let isToday = day == today
        let holiday = holidayName(day)
        let isRed = holiday != nil || day.weekday() == .sunday
        let color: Color = if isSelected { Color(.systemBackground) }
            else if isPast { Color(.tertiaryLabel) }
            else if isToday { .blue }
            else if isRed { .red }
            else { Color(.label) }
        return Button {
            if isSelected { selection.remove(day) } else { selection.insert(day) }
        } label: {
            Text("\(day.day)")
                .font(.system(size: 20, weight: isSelected ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(color)
                .frame(width: Self.cellHeight, height: Self.cellHeight)
                .background {
                    if isSelected {
                        Circle().fill(Color(.label))
                    } else if isToday {
                        Circle().fill(Color.blue.opacity(0.12))
                    }
                }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(isPast)
        .accessibilityLabel(([day.spokenText()] + [holiday].compactMap { $0 }).joined(separator: ", "))
        .accessibilityValue(isSelected ? "쉬는 날로 지정됨" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#if DEBUG
#Preview {
    DaysOffView(daysOff: [CalendarDay(.now).adding(days: 1)])
        .environment(AlarmStore())
        .environment(HolidayStore())
        .environment(DayOffReminderStore())
}
#endif
