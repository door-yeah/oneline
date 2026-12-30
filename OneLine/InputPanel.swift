import AppKit
import SwiftUI

// 입력창의 상태 (입력한 글자, 해석 결과, 고른 종류)
@MainActor
@Observable
final class InputModel {
    var text = "" {
        didSet {
            // "#공유" 같은 태그는 떼어 두고, 나머지 문장에서 날짜를 읽는다
            let split = CalendarTag.extract(text)
            tag = split.tag
            parsed = KoreanDateParser.parse(split.rest)
            if text != oldValue { message = nil }
        }
    }
    private(set) var parsed = KoreanDateParser.parse("")
    private(set) var tag: String?  // 고른 캘린더 이름 (#뒤 글자)
    var manualKind: EntryKind? {   // Tab으로 직접 고른 종류 (없으면 자동 판단)
        didSet { message = nil }
    }
    var message: String?           // 오류 안내
    var isDone = false             // "추가됨" 표시 중
    var focusTick = 0              // 값이 바뀌면 입력칸에 커서를 둔다
    var isPresented = false        // 물방울처럼 퍼지며 나타나는 애니메이션 상태

    var kind: EntryKind { manualKind ?? parsed.suggestedKind }

    func reset() {
        text = ""
        manualKind = nil
        message = nil
        isDone = false
        focusTick += 1
    }
}

// 테두리 없는 창은 기본적으로 글자를 입력받지 못해서, 입력받을 수 있게 바꾼 패널
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// Spotlight처럼 화면 위에 떠 있는 입력창을 띄우고 닫는다
@MainActor
final class InputPanelController: NSObject, NSWindowDelegate {
    private let model = InputModel()
    private var panel: NSPanel?
    var shortcutLabel = ""

    func toggle() {
        if panel?.isVisible == true { hide() } else { show() }
    }

    func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        model.reset()

        // 마우스가 있는 화면의 위쪽 1/3 지점에 띄운다
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2,
                                         y: frame.minY + frame.height * 0.68 - size.height / 2))
        }

        // 작은 물방울에서 시작해 옆으로 퍼지며 열린다 (모양은 InputView가 그린다)
        model.isPresented = false
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        Task { @MainActor [weak self] in
            // 한 박자 쉬어서 '작은 물방울' 상태를 먼저 그리게 한다
            await Task.yield()
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.68)) {
                self?.model.isPresented = true
            }
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 0
        } completionHandler: {
            Task { @MainActor in
                panel.orderOut(nil)
                panel.alphaValue = 1
            }
        }
    }

    // 다른 곳을 클릭하면 닫는다
    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    private func submit(_ text: String) {
        guard !model.isDone else { return }
        model.text = text
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        do {
            try CalendarService.shared.add(model.parsed, kind: model.kind, tag: model.tag)
            withAnimation(.easeOut(duration: 0.15)) { model.isDone = true }
            // 잠깐 "추가됨"을 보여주고 닫는다
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(700))
                guard self?.model.isDone == true else { return }
                self?.hide()
            }
        } catch {
            model.message = error.localizedDescription
        }
    }

    private func makePanel() -> NSPanel {
        // 물방울이 퍼질 때 살짝 넘쳤다 돌아오는 만큼 창을 여유 있게 잡는다
        let size = NSSize(width: InputView.size.width + 48, height: InputView.size.height + 48)
        let panel = KeyPanel(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // 창 전체가 아니라 입력창 모양에만 그림자를 그린다 (InputView에서)
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.delegate = self

        let view = InputView(
            model: model,
            shortcutLabel: shortcutLabel,
            onSubmit: { [weak self] text in self?.submit(text) },
            onCancel: { [weak self] in self?.hide() }
        )
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        return panel
    }
}
