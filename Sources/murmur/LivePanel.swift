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
    @Published var demo = true
    @Published var paused = false
    @Published var automatic = true
    @Published var status = ""
    @Published var lines = [String]()
    @Published var question = ""
    @Published var answer = ""
    @Published var busy = false
    @Published var elapsed = ""
    @Published var scenario = 0

    func show(_ recorder: RecorderController) {
        if meeting != nil || panel?.isVisible == true, recorder.session === meeting { panel?.orderFrontRegardless(); return }
        if let requested = recorder.session {
            let alert = NSAlert()
            alert.messageText = "Включить Murmur Live на этой встрече?"
            alert.informativeText = "Звук обрабатывает локальный Whisper. Вопрос и недавние реплики передаются в Codex. Панель может быть видна при показе экрана. Закрой её, чтобы отключить подсказки."
            alert.addButton(withTitle:"Включить"); alert.addButton(withTitle:"Отмена")
            guard alert.runModal() == .alertFirstButtonReturn, recorder.session === requested else { return }
        }
        reset()
        self.recorder = recorder
        meeting = recorder.session
        demo = meeting == nil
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
        if demo { example(0) } else if !paused { listen() }
    }

    func sync(_ recorder: RecorderController) {
        guard meeting != nil || panel?.isVisible == true else { return }
        if recorder.session !== meeting { panel?.close(); return }
        guard !demo, paused != recorder.isPaused else { return }
        paused = recorder.isPaused
        reset()
        if !paused { listen() }
    }

    func windowWillClose(_ notification: Notification) {
        reset()
        meeting = nil
    }
    func reset(reuseProcess: Bool = false) {
        generation = UUID()
        LiveTranscriber.shared.stop()
        if reuseProcess { agent.newContext() } else { agent.stop() }
        lines = []; question = ""; answer = ""; busy = false; elapsed = ""; status = ""
        pending = false
    }
    func togglePause() {
        if demo {
            paused.toggle()
            reset()
            if !paused { example(scenario) }
        } else { recorder?.togglePause(source:.menu) }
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
    func example(_ index: Int) {
        guard demo, !paused else { return }
        reset(reuseProcess: true)
        scenario = index
        status = "Тестовые реплики · микрофон выключен"
        hear(false,"Демо в четверг в три часа дня. Ссылку отправим после проверки звука.")
        if index == 1 { hear(false,"Перенесли на пятницу, время то же.") }
        hear(true,["Когда покажем демо?","Когда в итоге будет демо?","Какой бюджет утвердили?","Спасибо, с этим понятно."][index])
    }
    func hear(_ remote: Bool,_ text: String) {
        guard !paused, !text.isEmpty else { return }
        let line = (remote ? "Они   " : "Я   ") + text
        guard lines.last != line else { return }
        lines.append(line)
        if lines.count > 16 { lines.removeFirst() }
        guard remote else {
            // A late completion must not interrupt someone already answering.
            if busy && !demo { agent.stop(); busy = false; pending = false }
            return
        }
        question = text
        answer = ""; elapsed = ""
        pending = false
        if automatic && LiveReply.question(text) { ask() }
    }
    func changeModel(_ name: String) {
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
            self.elapsed = self.answer.isEmpty ? "Без подсказки" : String(format:"%.2f с",Date().timeIntervalSince(start))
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
                Text("Murmur Live").font(.headline)
                Text(state.demo ? "ДЕМО" : "LIVE").font(.caption.bold()).foregroundStyle(mint)
                Spacer()
                Button(state.paused ? "Продолжить" : "Пауза") { state.togglePause() }
            }.padding(.top,18)
            HStack {
                Menu {
                    ForEach(LiveAgent.models,id:\.self) { m in Button(m) { state.changeModel(m) } }
                } label: { Text(state.model) }.frame(width:165)
                Spacer()
                Toggle("Автоподсказки",isOn:$state.automatic).toggleStyle(.switch).controlSize(.small).tint(mint)
            }.disabled(state.paused)
            if state.paused {
                Spacer()
                Label("Пауза · подсказки отключены",systemImage:"pause.circle").foregroundStyle(mint)
                Spacer()
            } else {
                if state.demo {
                    Picker("Сценарий",selection:Binding(get:{state.scenario},set:{state.example($0)})) {
                        Text("Демо").tag(0); Text("Перенос").tag(1); Text("Бюджет").tag(2); Text("Спасибо").tag(3)
                    }.labelsHidden().pickerStyle(.segmented)
                }
                Text(state.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Text(state.question.isEmpty ? "Жду вопрос собеседника…" : state.question)
                    .font(.system(size:18,weight:.medium)).lineLimit(3)
                VStack(alignment:.leading,spacing:7) {
                    HStack {
                        Text(state.busy ? "Формирую ответ…" : "Подсказка").foregroundStyle(mint)
                        Spacer()
                        Text(state.elapsed).foregroundStyle(.secondary)
                    }.font(.caption)
                    Text(state.answer.isEmpty ? "—" : state.answer).font(.system(size:20,weight:.semibold)).lineLimit(3).minimumScaleFactor(0.75)
                }.padding(14).background(mint.opacity(0.11),in:RoundedRectangle(cornerRadius:13))
                DisclosureGroup("Ход разговора",isExpanded:$expanded) {
                    ScrollView {
                        Text(state.lines.reversed().joined(separator:"\n\n")).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                    }.frame(height:130).padding(.top,8)
                }.tint(mint)
                if !expanded {
                    Text(state.lines.last ?? "").lineLimit(2).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                HStack {
                    Button("Подсказать") { state.ask() }.buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black).disabled(state.busy || state.question.isEmpty)
                    Spacer()
                    Button("Скрыть ответ") { state.answer = ""; state.elapsed = "" }.disabled(state.answer.isEmpty)
                }.controlSize(.large)
            }
        }.padding(20).frame(width:420,height:expanded ? 610:470,alignment:.topLeading)
         .background(Color(red:0.075,green:0.115,blue:0.12)).preferredColorScheme(.dark)
    }
}
