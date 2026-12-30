import EventKit
import Observation

// 설정값을 저장할 때 쓰는 이름표
enum SettingsKey {
    static let eventCalendarID = "eventCalendarID"   // 일정을 넣을 캘린더
    static let reminderListID = "reminderListID"     // 미리알림을 넣을 목록
    static let alarmMinutes = "alarmMinutes"         // 몇 분 전에 알릴지
    static let didSetup = "didSetup"                 // 첫 실행 설정을 마쳤는지
    static let didSetupLaunchAtLogin = "didSetupLaunchAtLogin"  // 자동 실행을 처음 한 번 켰는지
}

enum CalendarError: LocalizedError {
    case noEventAccess, noReminderAccess, noCalendar, noReminderList
    case tagNotFound(String)

    var errorDescription: String? {
        switch self {
        case .noEventAccess: return "캘린더 접근 권한이 없어요. 시스템 설정에서 허용해 주세요."
        case .noReminderAccess: return "미리알림 접근 권한이 없어요. 시스템 설정에서 허용해 주세요."
        case .noCalendar: return "일정을 넣을 캘린더가 없어요. 설정에서 골라 주세요."
        case .noReminderList: return "미리알림 목록이 없어요. 설정에서 골라 주세요."
        case .tagNotFound(let tag): return "'#\(tag)' 캘린더나 목록을 찾지 못했어요."
        }
    }
}

// 캘린더와 미리알림에 실제로 읽고 쓰는 부분.
// 애플의 EventKit이 두 가지를 모두 담당한다.
@MainActor
@Observable
final class CalendarService {
    static let shared = CalendarService()

    @ObservationIgnored private let store = EKEventStore()
    private(set) var hasEventAccess = false
    private(set) var hasReminderAccess = false
    // 캘린더 목록이 바뀔 때마다 1씩 올려서, 목록을 보여주는 화면이 새로 그려지게 한다
    private var revision = 0

    init() {
        refreshAccess()
        // 캘린더 목록이 바뀌면 (예: 구글 계정 추가) 설정 창을 새로 고친다
        Task { [weak self] in
            guard let store = self?.store else { return }
            for await _ in NotificationCenter.default.notifications(named: .EKEventStoreChanged, object: store) {
                self?.refreshAccess()
                self?.revision += 1
            }
        }
    }

    private func refreshAccess() {
        hasEventAccess = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        hasReminderAccess = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    // 처음 실행할 때 권한 요청 창을 띄운다
    func requestAccess() async {
        _ = try? await store.requestFullAccessToEvents()
        _ = try? await store.requestFullAccessToReminders()
        refreshAccess()
    }

    // 쓸 수 있는 캘린더 / 미리알림 목록 (읽기 전용은 제외)
    var eventCalendars: [EKCalendar] {
        _ = revision
        guard hasEventAccess else { return [] }
        return store.calendars(for: .event).filter(\.allowsContentModifications).sorted(by: Self.order)
    }

    var reminderLists: [EKCalendar] {
        _ = revision
        guard hasReminderAccess else { return [] }
        return store.calendars(for: .reminder).filter(\.allowsContentModifications).sorted(by: Self.order)
    }

    private static func order(_ a: EKCalendar, _ b: EKCalendar) -> Bool {
        (a.source.title, a.title) < (b.source.title, b.title)
    }

    // 설정에서 고른 캘린더. 고르지 않았으면 시스템 기본 캘린더
    var selectedEventCalendar: EKCalendar? {
        let id = UserDefaults.standard.string(forKey: SettingsKey.eventCalendarID) ?? ""
        return eventCalendars.first { $0.calendarIdentifier == id } ?? store.defaultCalendarForNewEvents
    }

    var selectedReminderList: EKCalendar? {
        let id = UserDefaults.standard.string(forKey: SettingsKey.reminderListID) ?? ""
        return reminderLists.first { $0.calendarIdentifier == id } ?? store.defaultCalendarForNewReminders()
    }

    var alarmMinutes: Int {
        UserDefaults.standard.object(forKey: SettingsKey.alarmMinutes) as? Int ?? 10
    }

    // 어디에 넣을지. #태그가 있으면 이름이 맞는 캘린더·목록, 없으면 설정에서 고른 곳
    struct Destination {
        var eventCalendar: EKCalendar?
        var reminderList: EKCalendar?
        var tagged: EKCalendar?  // 태그로 고른 캘린더·목록 (미리보기에 보여준다)
        var tagMatched: Bool { tagged != nil }
    }

    // #태그로 고른 곳. 태그에 맞는 쪽만 바꾸고, 안 맞는 쪽은 기본 캘린더·목록을 쓴다
    func destination(for kind: EntryKind, tag: String?) -> Destination {
        var d = Destination()
        if kind != .reminderOnly {
            let tagged = tag.flatMap { CalendarTag.bestMatch($0, in: eventCalendars, name: \.title) }
            d.eventCalendar = tagged ?? selectedEventCalendar
            d.tagged = tagged
        }
        if kind != .eventOnly {
            let tagged = tag.flatMap { CalendarTag.bestMatch($0, in: reminderLists, name: \.title) }
            d.reminderList = tagged ?? selectedReminderList
            d.tagged = d.tagged ?? tagged
        }
        return d
    }

    // 해석된 입력을 캘린더 / 미리알림에 저장한다
    func add(_ input: ParsedInput, kind: EntryKind, tag: String? = nil) throws {
        let title = input.title.isEmpty ? "제목 없음" : input.title

        // 저장하기 전에 필요한 것을 모두 확인한다 (한쪽만 만들어지는 일을 줄이기 위해)
        if kind != .reminderOnly, !hasEventAccess { throw CalendarError.noEventAccess }
        if kind != .eventOnly, !hasReminderAccess { throw CalendarError.noReminderAccess }
        let destination = destination(for: kind, tag: tag)
        // 태그를 썼는데 아무 데도 안 맞으면, 엉뚱한 곳에 넣지 않고 멈춘다
        if let tag, !destination.tagMatched { throw CalendarError.tagNotFound(tag) }
        if kind != .reminderOnly, destination.eventCalendar == nil { throw CalendarError.noCalendar }
        if kind != .eventOnly, destination.reminderList == nil { throw CalendarError.noReminderList }
        let eventCalendar = destination.eventCalendar
        let reminderList = destination.reminderList

        do {
            try saveItems(input, title: title, eventCalendar: eventCalendar, reminderList: reminderList)
        } catch {
            store.reset()
            throw error
        }
    }

    private func saveItems(_ input: ParsedInput, title: String, eventCalendar: EKCalendar?, reminderList: EKCalendar?) throws {
        let calendar = Calendar.current

        if let eventCalendar {
            let event = EKEvent(eventStore: store)
            event.title = title
            event.calendar = eventCalendar
            if let start = input.start {
                event.startDate = start
                var end = input.end ?? start.addingTimeInterval(3600)   // 끝 시간이 없으면 1시간
                if let lastDay = input.endDay, let day = input.day {
                    // 여러 날 일정이면 마지막 날의 같은 시각에 끝난다
                    end = lastDay.addingTimeInterval(end.timeIntervalSince(day))
                }
                event.endDate = end
            } else {
                // 시간이 없으면 하루 종일 일정 (날짜도 없으면 오늘). 기간이면 마지막 날까지
                let day = input.day ?? calendar.startOfDay(for: .now)
                event.isAllDay = true
                event.startDate = day
                event.endDate = input.endDay ?? day
            }
            if let recurrence = input.recurrence {
                event.addRecurrenceRule(rule(for: recurrence))
            }
            try store.save(event, span: .thisEvent, commit: false)
        }

        if let reminderList {
            let reminder = EKReminder(eventStore: store)
            reminder.title = title
            reminder.calendar = reminderList
            if let start = input.start {
                reminder.dueDateComponents = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: start)
                // 일정 시각의 N분 전에 알림.
                // 반복할 때는 매번 울려야 해서 "마감 N분 전"이라는 상대 시각으로 넣는다
                let offset = TimeInterval(-alarmMinutes * 60)
                reminder.addAlarm(input.recurrence == nil
                    ? EKAlarm(absoluteDate: start.addingTimeInterval(offset))
                    : EKAlarm(relativeOffset: offset))
            } else if let day = input.day {
                reminder.dueDateComponents = calendar.dateComponents([.year, .month, .day], from: day)
            }
            if let recurrence = input.recurrence {
                reminder.addRecurrenceRule(rule(for: recurrence))
            }
            try store.save(reminder, commit: false)
        }

        // 일정과 미리알림을 한꺼번에 확정한다 (실패하면 add()에서 둘 다 취소한다)
        try store.commit()
    }

    // 앱의 반복 규칙을 EventKit 형식으로 바꾼다
    private func rule(for recurrence: Recurrence) -> EKRecurrenceRule {
        let frequency: EKRecurrenceFrequency = switch recurrence.frequency {
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        }
        let days = recurrence.weekdays.isEmpty ? nil : recurrence.weekdays
            .compactMap { EKWeekday(rawValue: $0) }
            .map { EKRecurrenceDayOfWeek($0) }
        let end: EKRecurrenceEnd? = if let until = recurrence.until {
            EKRecurrenceEnd(end: until)
        } else if let count = recurrence.count {
            EKRecurrenceEnd(occurrenceCount: count)
        } else {
            nil
        }
        return EKRecurrenceRule(
            recurrenceWith: frequency, interval: recurrence.interval,
            daysOfTheWeek: days, daysOfTheMonth: nil, monthsOfTheYear: nil,
            weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: end
        )
    }
}
