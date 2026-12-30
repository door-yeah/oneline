import SwiftUI

// 입력창 화면: 입력칸 + 미리보기 + 단축키 안내
struct InputView: View {
    static let size = CGSize(width: 640, height: 132)

    @Bindable var model: InputModel
    let shortcutLabel: String
    let onSubmit: (String) -> Void
    let onCancel: () -> Void

    @Namespace private var chipNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // '동작 줄이기'를 켠 사용자에게는 움직이는 애니메이션을 끈다
    private var chipAnimation: Animation? { reduceMotion ? nil : .snappy(duration: 0.18) }

    var body: some View {
        // 처음엔 작은 물방울(동그라미)이었다가 옆으로 퍼지며 입력창이 된다
        let shape = RoundedRectangle(cornerRadius: model.isPresented ? 22 : Self.size.height / 2, style: .continuous)
        content
            .opacity(model.isPresented ? 1 : 0)
            .blur(radius: model.isPresented || reduceMotion ? 0 : 8)
            .frame(width: model.isPresented || reduceMotion ? Self.size.width : Self.size.height, height: Self.size.height)
            .clipShape(shape)
            .modifier(GlassBackground(shape: shape))
            .shadow(color: .black.opacity(model.isPresented ? 0.22 : 0), radius: 16, y: 6)
            .scaleEffect(model.isPresented || reduceMotion ? 1 : 0.55)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var content: some View {
        VStack(spacing: 0) {
            // 1) 입력칸
            HStack(spacing: 12) {
                Image(systemName: model.isDone ? "checkmark.circle.fill" : icon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(model.isDone ? Color.green : Color.accentColor)
                    .frame(width: 26)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)

                CommandTextField(
                    text: $model.text,
                    placeholder: "내일 3시 치과",
                    focusTick: model.focusTick,
                    onSubmit: onSubmit,
                    onTab: {
                        withAnimation(chipAnimation) { model.manualKind = model.kind.next }
                    },
                    onCancel: onCancel
                )
            }
            .padding(.horizontal, 20)
            .frame(height: 60)

            Divider().opacity(0.6)

            // 2) 미리보기: 어떻게 해석했는지 + 무엇을 만들지
            HStack(spacing: 10) {
                Text(previewText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(previewIsError ? Color.red : (model.text.isEmpty ? .secondary : .primary))
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.12), value: previewText)

                Spacer(minLength: 8)

                destinationLabel

                HStack(spacing: 2) {
                    ForEach(EntryKind.allCases, id: \.self) { kind in
                        chip(kind)
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .padding(.horizontal, 20)
            .frame(height: 44)

            // 3) 단축키 안내
            HStack(spacing: 14) {
                hint("⏎", "추가")
                hint("⇥", "종류 바꾸기")
                hint("esc", "닫기")
                Spacer()
                if !shortcutLabel.isEmpty {
                    hint(shortcutLabel, "열기")
                }
            }
            .padding(.horizontal, 20)
            .frame(height: 28)
            .background(Color.primary.opacity(0.03))
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    // MARK: - 작은 조각들

    private func chip(_ kind: EntryKind) -> some View {
        let selected = model.kind == kind
        return Button {
            withAnimation(chipAnimation) { model.manualKind = kind }
        } label: {
            Text(kind.label)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .padding(.horizontal, 10)
                .frame(height: 22)
                .background {
                    if selected {
                        Capsule().fill(Color.accentColor).matchedGeometryEffect(id: "chip", in: chipNamespace)
                    }
                }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // #태그로 고른 캘린더: 색 점 + 이름. 못 찾으면 주황색으로 알려준다
    @ViewBuilder private var destinationLabel: some View {
        if let tag = model.tag {
            let destination = CalendarService.shared.destination(for: model.kind, tag: tag)
            if let calendar = destination.tagged {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color(cgColor: calendar.cgColor))
                        .frame(width: 7, height: 7)
                    Text(calendar.title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Color.primary.opacity(0.06), in: Capsule())
                .accessibilityLabel("\(calendar.title)에 추가")
            } else {
                Text("#\(tag) 없음")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
        }
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .padding(.horizontal, 5)
                .frame(minWidth: 18, minHeight: 16)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(label).font(.system(size: 11))
        }
        .foregroundStyle(.secondary)
    }

    private var icon: String {
        switch model.kind {
        case .both: "calendar.badge.plus"
        case .eventOnly: "calendar"
        case .reminderOnly: "checklist"
        }
    }

    private var previewIsError: Bool { model.message != nil }

    private var previewText: String {
        if let message = model.message { return message }
        if model.isDone { return "추가됨" }
        if model.text.trimmingCharacters(in: .whitespaces).isEmpty { return "날짜·시간, 반복(매주 월), 기간(20일~22일), #캘린더 이름을 함께 쓸 수 있어요" }

        let parsed = model.parsed
        if let recurrence = parsed.recurrence {
            return recurrenceText(parsed, recurrence)
        }
        if let first = parsed.day, let last = parsed.endDay {
            // 여러 날 일정: "11월 20일 (금) – 11월 22일 (일)"
            let range = Self.dateFormatter.string(from: first) + " – " + Self.dateFormatter.string(from: last)
            if let start = parsed.start {
                return range + " · " + Self.timeFormatter.string(from: start)
            }
            return range + (model.kind == .reminderOnly ? " · 첫날 마감" : " 하루 종일")
        }
        if let start = parsed.start {
            return Self.dateTimeFormatter.string(from: start) + endTimeText(parsed, start)
        }
        if let day = parsed.day {
            return Self.dateFormatter.string(from: day) + (model.kind == .reminderOnly ? " 마감" : " 하루 종일")
        }
        return model.kind == .reminderOnly ? "날짜 없음" : "오늘 하루 종일"
    }

    // 반복 일정: "매주 월·수·금 오후 7:00 – 8:00 · 11월 18일 (수)부터 · 12월 31일까지"
    private func recurrenceText(_ parsed: ParsedInput, _ recurrence: Recurrence) -> String {
        var parts = [recurrence.summary(firstDay: parsed.day)]
        if let start = parsed.start {
            parts[0] += " " + Self.timeFormatter.string(from: start) + endTimeText(parsed, start)
        } else if model.kind != .reminderOnly {
            parts[0] += " 하루 종일"
        }
        if let first = parsed.day {
            parts.append(Self.dateFormatter.string(from: first) + "부터")
        }
        if let until = recurrence.until {
            parts.append(Self.shortDateFormatter.string(from: until) + "까지")
        } else if let count = recurrence.count {
            parts.append("\(count)번")
        }
        return parts.joined(separator: " · ")
    }

    private func endTimeText(_ parsed: ParsedInput, _ start: Date) -> String {
        guard model.kind != .reminderOnly else { return "" }
        let end = parsed.end ?? start.addingTimeInterval(3600)
        return " – " + Self.timeFormatter.string(from: end)
    }

    // 날짜 표시 형식. 순서와 글자는 한국어 규칙(locale)이 정한다
    private static func formatter(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }

    private static let dateTimeFormatter = formatter("MMMdEEEhmm")
    private static let dateFormatter = formatter("MMMdEEE")
    private static let timeFormatter = formatter("hmm")
    private static let shortDateFormatter = formatter("MMMd")
}

// 엔터 / Tab / esc 키를 직접 받아야 해서, SwiftUI 기본 입력칸 대신 AppKit 입력칸을 감싸서 쓴다.
// (한글은 글자를 조합하는 중에 키가 눌리기 때문에, 조합 중인 글자까지 포함해서 읽는다)
struct CommandTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let focusTick: Int
    let onSubmit: (String) -> Void
    let onTab: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 22, weight: .regular)
        field.placeholderString = placeholder
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        // 한글 조합 중에는 글자를 건드리지 않는다 (조합이 깨진다)
        let composing = (field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        if !composing, field.stringValue != text {
            field.stringValue = text
        }
        if context.coordinator.lastFocusTick != focusTick {
            context.coordinator.lastFocusTick = focusTick
            Task { @MainActor in field.window?.makeFirstResponder(field) }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CommandTextField
        var lastFocusTick = -1

        init(_ parent: CommandTextField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit(textView.string)
                return true
            case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
                parent.onTab()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                return true
            default:
                return false
            }
        }
    }
}

// 입력창 배경: macOS 26부터는 리퀴드 글라스, 그 전에는 반투명 유리 효과
private struct GlassBackground<S: Shape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(VisualEffectBackground().clipShape(shape))
        }
    }
}

private struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.state = .active
        view.blendingMode = .behindWindow
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
