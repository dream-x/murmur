import SwiftUI
import AppKit

enum LiveReply {
    static func question(_ s: String) -> Bool {
        let words = s.lowercased().split { !$0.isLetter }.prefix(3)
        return s.contains("?") || words.contains { ["когда","где","кто","зачем","почему","сколько","какой","какая","какие","как","ли","when","what","who","why","where","how"].contains(String($0)) }
    }
    static func clean(_ s: String) -> String {
        let line = s.split(separator: "\n").first.map(String.init) ?? ""
        guard line.contains(where: { $0.isLetter || $0.isNumber }), !line.contains("?") else { return "" }
        return line
    }
}

enum LiveTransition: Equatable {
    case idle, detach, pause, resume

    static func next(active: Bool, sameSession: Bool, paused: Bool, nowPaused: Bool) -> Self {
        guard active else { return .idle }
        guard sameSession else { return .detach }
        guard paused != nowPaused else { return .idle }
        return nowPaused ? .pause : .resume
    }

    static func mayStart(confirmed: Bool, sameSession: Bool) -> Bool {
        confirmed && sameSession
    }
}

@MainActor
final class LivePanel: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = LivePanel()
    private let agent = LiveAgent()
    private var panel: NSPanel?
    private weak var recorder: RecorderController?
    private var meeting: RecordingSession?
    private var generation = UUID()
    private var pending = false
    @Published var model = UserDefaults.standard.string(forKey:"liveModel") ?? LiveAgent.models[0]
    @Published private(set) var active = false
    @Published var paused = false
    private let preferences: UserDefaults
    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        automatic = preferences.object(forKey: "liveAutomatic") as? Bool ?? true
        super.init()
    }

    @Published var automatic: Bool {
        didSet {
            preferences.set(automatic, forKey: "liveAutomatic")
            if !automatic && busy { agent.stop(); busy = false; pending = false }
        }
    }
    @Published var status = ""
    @Published var lines = [String]()
    @Published var question = ""
    @Published var answer = ""
    @Published var busy = false
    @Published var elapsed = ""
    static func title(_ id: String) -> String {
        switch id {
        case "gpt-6.2-sol": return "GPT-6.2 Sol"
        case "gpt-6.3-astra": return "GPT-6.3 Astra"
        case "gpt-6-luna": return "GPT-6 Luna"
        case "gpt-6.1-terra": return "GPT-6.1 Terra"
        default: return id
        }
    }

    var missing: [String] {
        let config = AppSettings.shared
        var items: [String] = []
        if !FileManager.default.isExecutableFile(atPath: (config.whisperPath as NSString).expandingTildeInPath) {
            items.append("whisper-cli")
        }
        if !FileManager.default.isReadableFile(atPath: (config.whisperModel as NSString).expandingTildeInPath) {
            items.append(tr("модель Whisper", "Whisper model"))
        }
        if Summarizer.findBinary(.codex) == nil { items.append("Codex CLI") }
        return items
    }

    func actionTitle(recording: Bool) -> String {
        if active { return tr("Показать подсказки", "Show suggestions") }
        return recording ? tr("Включить подсказки…", "Enable suggestions…")
                         : tr("Начать встречу с подсказками…", "Start meeting with suggestions…")
    }

    func show(_ recorder: RecorderController) {
        if active, meeting === recorder.session { panel?.orderFrontRegardless(); return }
        let requested = recorder.session
        let alert = NSAlert()
        if !missing.isEmpty {
            alert.messageText = tr("Проверьте настройки Live", "Check Live settings")
            alert.informativeText = tr("Не найдено", "Missing") + " — " + missing.joined(separator: ", ")
            alert.runModal()
            return
        }
        alert.messageText = requested == nil
            ? tr("Начать запись с подсказками?", "Start recording with suggestions?")
            : tr("Включить подсказки для этой встречи?", "Enable suggestions for this meeting?")
        alert.informativeText = tr(
            "Предупредите участников о записи. Whisper распознаёт речь на Mac. Для ответа вопрос и до 10 последних реплик отправляются в Codex. Панель может быть видна при показе экрана. Закрытие панели отключает подсказки, запись продолжается.",
            "Tell everyone about the recording. Whisper runs on this Mac. The question and up to 10 recent turns go to Codex for each answer. The panel may be visible during screen sharing. Closing it leaves recording on.")
        alert.addButton(withTitle: requested == nil ? tr("Начать запись", "Start recording") : tr("Включить", "Enable"))
        alert.addButton(withTitle: tr("Отмена", "Cancel"))
        let confirmed = alert.runModal() == .alertFirstButtonReturn
        guard LiveTransition.mayStart(confirmed: confirmed, sameSession: recorder.session === requested) else {
            guard confirmed else { return }
            let notice = NSAlert()
            notice.messageText = tr("Состояние записи изменилось. Откройте Live ещё раз.", "Recording changed. Open Live again.")
            notice.runModal()
            return
        }
        if requested == nil { recorder.toggleManual(source: .menu) }
        guard let session = recorder.session else {
            let failure = NSAlert()
            failure.messageText = tr("Не удалось начать запись. Проверьте папку записей.", "Recording failed. Check the recording folder.")
            failure.runModal()
            return
        }
        reset()
        self.recorder = recorder
        meeting = session
        active = true
        paused = recorder.isPaused
        if panel == nil {
            let window = NSPanel(contentRect: NSRect(x:0,y:0,width:420,height:470),
                                 styleMask:[.nonactivatingPanel,.titled,.closable,.fullSizeContentView], backing:.buffered,defer:false)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isFloatingPanel = true
            window.level = .floating
            window.hidesOnDeactivate = false
            window.isMovableByWindowBackground = true
            window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.appearance = NSAppearance(named:.darkAqua)
            window.contentView = NSHostingView(rootView: LiveView(state:self))
            if let frame = NSScreen.main?.visibleFrame {
                window.setFrameTopLeftPoint(NSPoint(x:frame.maxX-448,y:frame.maxY-32))
            }
            panel = window
        }
        panel?.orderFrontRegardless()
        if !paused { listen() }
    }

    func sync(_ recorder: RecorderController) {
        let next = LiveTransition.next(active: active, sameSession: recorder.session === meeting,
                                       paused: paused, nowPaused: recorder.isPaused)
        switch next {
        case .idle: return
        case .detach:
            detach()
            panel?.close()
        case .pause, .resume:
            paused = recorder.isPaused
            reset()
            if next == .resume { listen() }
        }
    }

    private func detach() {
        guard active else { return }
        active = false
        meeting = nil
        paused = false
        reset()
    }

    func windowWillClose(_ notification: Notification) {
        detach()
    }

    func reset(reuseProcess: Bool = false) {
        generation = UUID()
        LiveTranscriber.shared.stop()
        if reuseProcess { agent.newContext() } else { agent.stop() }
        lines = []; question = ""; answer = ""; busy = false; elapsed = ""; status = ""
        pending = false
    }
    func togglePause() {
        recorder?.togglePause(source: .menu)
    }
    func stopMeeting() {
        guard let recorder, let meeting, meeting === recorder.session else { return }
        recorder.toggleManual(source: .menu)
    }
    private func listen() {
        let key = generation
        LiveTranscriber.shared.start(onText:{ [weak self] remote, text in
            guard let self, self.generation == key else { return }
            self.hear(remote,text)
        },onStatus:{ [weak self] s in
            guard self?.generation == key else { return }
            self?.status = s
        })
    }
    func hear(_ remote: Bool,_ text: String) {
        guard !paused, !text.isEmpty else { return }
        let line = (remote ? tr("Они   ","Others   ") : tr("Я   ","Me   ")) + text
        guard lines.last != line else { return }
        lines.append(line)
        if lines.count > 16 { lines.removeFirst() }
        guard remote else {
            // A late completion must not interrupt someone already answering.
            if busy { agent.stop(); busy = false; pending = false }
            return
        }
        question = text
        answer = ""; elapsed = ""
        pending = false
        if automatic && LiveReply.question(text) { ask() }
    }
    func changeModel(_ name: String) {
        guard LiveAgent.models.contains(name), name != model else { return }
        agent.newContext()
        busy = false; pending = false
        model = name
        UserDefaults.standard.set(name,forKey:"liveModel")
        answer = ""; elapsed = ""
        if automatic && LiveReply.question(question) { ask() }
    }
    func ask() {
        guard !paused, !question.isEmpty else { return }
        if busy { pending = true; return }
        busy = true
        answer = ""; elapsed = ""
        let original = question, start = Date(), key = generation
        let prompt = lines.suffix(10).joined(separator:"\n") + "\nПоследняя реплика: " + original
        agent.ask(prompt,model:model) { [weak self] response in
            guard let self, self.generation == key else { return }
            self.busy = false
            if self.pending { self.pending = false; self.ask(); return }
            guard original == self.question else { return }
            guard let response else { self.elapsed = self.agent.diagnostic; return }
            self.answer = LiveReply.clean(response)
            self.elapsed = self.answer.isEmpty ? tr("Без подсказки", "No suggestion") : String(format:"%.2f с",Date().timeIntervalSince(start))
        }
    }
}

private struct LiveView: View {
    @ObservedObject var state: LivePanel
    @State private var expanded = false
    let mint = Color(red:0.51,green:0.92,blue:0.78)
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Image(systemName:"waveform").foregroundStyle(mint)
                Text("Murmur").font(.headline)
                Text("LIVE").font(.caption.bold()).foregroundStyle(mint)
                Spacer()
                Button(state.paused ? tr("Продолжить","Resume") : tr("Пауза","Pause")) { state.togglePause() }
                Button { state.stopMeeting() } label: {
                    Image(systemName: "stop.fill").foregroundStyle(.red)
                }.help(tr("Остановить запись", "Stop recording"))
                  .accessibilityLabel(tr("Остановить запись", "Stop recording"))
            }.padding(.top,18)
            HStack {
                Menu {
                    ForEach(LiveAgent.models,id:\.self) { m in Button(LivePanel.title(m)) { state.changeModel(m) } }
                } label: { Text(LivePanel.title(state.model)) }.frame(width:165)
                Spacer()
                Toggle(tr("Автоподсказки", "Auto suggestions"),isOn:$state.automatic).toggleStyle(.switch).controlSize(.small).tint(mint)
            }.disabled(state.paused)
            if state.paused {
                Spacer()
                Label(tr("Пауза · подсказки отключены", "Paused · suggestions off"),systemImage:"pause.circle").foregroundStyle(mint)
                Spacer()
            } else {
                Text(state.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Text(state.question.isEmpty ? tr("Жду вопрос собеседника…", "Waiting for a question…") : state.question)
                    .font(.system(size:18,weight:.medium)).lineLimit(3)
                VStack(alignment:.leading,spacing:7) {
                    HStack {
                        Text(state.busy ? tr("Формирую ответ…", "Preparing a reply…") : tr("Подсказка", "Suggestion")).foregroundStyle(mint)
                        Spacer()
                        Text(state.elapsed).foregroundStyle(.secondary)
                    }.font(.caption)
                    Text(state.answer.isEmpty ? "—" : state.answer).font(.system(size:20,weight:.semibold)).lineLimit(3).minimumScaleFactor(0.75)
                }.padding(14).background(mint.opacity(0.11),in:RoundedRectangle(cornerRadius:13))
                DisclosureGroup(tr("Ход разговора", "Conversation"),isExpanded:$expanded) {
                    ScrollView {
                        Text(state.lines.reversed().joined(separator:"\n\n")).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                    }.frame(height:130).padding(.top,8)
                }.tint(mint)
                if !expanded {
                    Text(state.lines.last ?? "").lineLimit(2).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                HStack {
                    Button(tr("Подсказать", "Suggest")) { state.ask() }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black).disabled(state.busy || state.question.isEmpty)
                    Spacer()
                    Button(tr("Скрыть ответ", "Hide suggestion")) { state.answer = ""; state.elapsed = "" }.disabled(state.answer.isEmpty)
                }.controlSize(.large)
            }
        }.padding(20).frame(width:420,height:expanded ? 536:404,alignment:.topLeading)
         .background(Color(red:0.075,green:0.115,blue:0.12)).preferredColorScheme(.dark)
    }
}
