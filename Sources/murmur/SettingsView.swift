import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var skillError: String?
    @State private var skillRefresh = 0
    @ObservedObject var recorder: RecorderController
    @ObservedObject private var live = LivePanel.shared
    @State private var page: SettingsPage = .home
    @State private var query = ""
    @Environment(\.colorScheme) private var scheme
    private var filtered: [SettingsPage] {
        SettingsPage.allCases.filter { $0.matches(query) }
    }
    private var selected: SettingsPage? { filtered.contains(page) ? page : filtered.first }
    private var recordingState: String {
        if live.paused && live.active || recorder.isPaused { return tr("На паузе","Paused") }
        if live.active { return tr("Запись с подсказками","Recording with Live") }
        return recorder.isRecording ? tr("Идёт запись","Recording") : tr("Нет записи","Idle")
    }
    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            if let selected {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 11) {
                        symbol(selected, size: 32)
                        Text(selected.title).font(.system(size: 23, weight: .bold))
                    }.padding(.bottom, 6)
                    Text(selected.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Form {
                        switch selected {
                        case .home: overview
                        case .record: recording
                        case .auto: automation
                        case .live: suggestions
                        case .speech: transcription
                        case .notes: notes
                        case .skills: skills
                        case .system: system
                        }
                    }
                    .formStyle(.grouped).scrollContentBackground(.hidden)
                    .toggleStyle(.switch).controlSize(.regular)
                    .id(selected).padding(.horizontal, -19)
                }.padding(.horizontal, 26).padding(.top, 32)
                .frame(maxWidth:.infinity, maxHeight:.infinity, alignment:.topLeading)
                .background(scheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor))
            } else {
                ContentUnavailableView.search(text: query).frame(maxWidth:.infinity, maxHeight:.infinity)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 840, idealWidth: 930, minHeight: 560, idealHeight: 640)
        .onChange(of: settings.appLanguage) { _, _ in
            NSApp.windows.first { $0.title.hasPrefix("Murmur") }?.title = tr("Murmur — Настройки", "Murmur — Settings")
        }
    }

    private func symbol(_ item: SettingsPage, size: CGFloat) -> some View {
        Image(systemName: item.icon).font(.system(size: size * 0.55, weight: .medium))
            .frame(width:size,height:size)
            .background(.primary.opacity(0.09), in:RoundedRectangle(cornerRadius:size/4))
    }

    private var sidebar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField(tr("Поиск","Search"), text:$query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain)
                }
            }.padding(8).background(.primary.opacity(0.06), in:RoundedRectangle(cornerRadius:9))
            ScrollView {
                VStack(alignment:.leading,spacing:3) {
                    ForEach(filtered, id: \.self) { item in
                        if !item.group.isEmpty && query.isEmpty {
                            Text(item.group).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                .padding(.leading,10).padding(.top,14).padding(.bottom,4)
                        }
                        Button {
                            page = item
                            query = ""
                        } label: {
                            HStack(spacing:9) {
                                symbol(item, size:23)
                                Text(item.title).font(.system(size:14,weight:item == selected ? .semibold:.regular))
                                Spacer()
                            }.padding(.horizontal,9).frame(height:37)
                            .background(item == selected ? Color.primary.opacity(0.13) : Color.clear,
                                        in:RoundedRectangle(cornerRadius:9))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing: 9) {
                Circle().fill(recorder.isRecording ? Color.red : Color.secondary).frame(width:8,height:8)
                VStack(alignment:.leading,spacing:3) {
                    Text(recordingState).font(.system(size:13,weight:.semibold))
                    Text("Murmur  " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(12).background(.primary.opacity(0.05), in:RoundedRectangle(cornerRadius:12))
        }.padding(.horizontal,12).padding(.top,40).padding(.bottom,14)
            .frame(width:220).background(.background.secondary)
    }

    private var liveButton: some View {
        Button(live.actionTitle(recording: recorder.isRecording)) { live.show(recorder) }
            .buttonStyle(.borderedProminent).controlSize(.large)
    }

    @ViewBuilder private var overview: some View {
        Section(tr("Встреча","Meeting")) {
            HStack {
                Label("Murmur Live", systemImage: "waveform")
                Spacer()
                liveButton
            }
            HStack {
                Text(recorder.isRecording ? recordingState : tr("Обычная запись","Standard recording"))
                Spacer()
                Button(recorder.isRecording ? tr("Остановить запись","Stop recording") : tr("Начать запись","Start recording")) {
                    recorder.toggleManual(source: .menu)
                }
            }
            if recorder.isRecording {
                Button(recorder.isPaused ? tr("Продолжить запись","Resume recording") : tr("Приостановить запись","Pause recording")) {
                    recorder.togglePause(source:.menu)
                }
            }
        }
        Section(tr("Как это работает","How it works")) {
            info("mic",tr("Запись","Recording"),tr("Микрофон и звук собеседников сохраняются на Mac раздельно.","Microphone and system audio are saved separately on this Mac."))
            info("sparkles",tr("Подсказки во время встречи","Live suggestions"),
                 tr("Whisper распознаёт речь. На вопрос собеседника Codex предлагает одну фразу. Её видите только вы, если не показываете экран.","Whisper transcribes speech. Codex suggests one sentence for a question. Screen sharing may expose the panel."))
            info("doc.text",tr("После встречи","After the call"),
                 tr("Полная расшифровка и итоги настраиваются отдельно. Закрытие панели Live не останавливает запись.","Transcript and notes have separate settings. Closing Live does not stop recording."))
        }
        Section {
            HStack {
                Label(tr("Записи","Recordings"), systemImage:"folder")
                Text(settings.outputPath).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(tr("Открыть","Open")) { NSWorkspace.shared.open(settings.outputDir) }
                    .disabled(!FileManager.default.fileExists(atPath:settings.outputDir.path))
            }
        }
    }

    private func info(_ icon: String,_ title: String,_ detail: String) -> some View {
        HStack(alignment:.top,spacing:12) {
            Image(systemName:icon).frame(width:26,height:26)
                .background(.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:7))
            VStack(alignment:.leading,spacing:4) {
                Text(title).fontWeight(.medium)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal:false, vertical:true)
            }
        }.padding(.vertical,3)
    }

    @ViewBuilder private var suggestions: some View {
        Section(tr("Ответы","Answers")) {
            Picker(tr("Модель Codex","Codex model"),selection:Binding(get:{live.model},set:live.changeModel)) {
                ForEach(LiveAgent.models,id:\.self) { Text(LivePanel.title($0)).tag($0) }
            }
            Toggle(tr("Подсказывать автоматически","Suggest automatically"),isOn:$live.automatic)
            Text(live.automatic
                 ? tr("Murmur реагирует на вопросы собеседников. Если он пропустил вопрос, нажмите «Подсказать».","Questions are detected in system audio. Click Suggest for a missed question.")
                 : tr("Текст уходит в Codex только при нажатии «Подсказать».","Live sends text to Codex only when you click Suggest."))
                .foregroundStyle(.secondary)
        }
        Section(tr("На этом Mac","On this Mac")) {
            LabeledContent("Whisper") {
                let found = isExecutable((settings.whisperPath as NSString).expandingTildeInPath) &&
                    FileManager.default.isReadableFile(atPath:(settings.whisperModel as NSString).expandingTildeInPath)
                status(found)
                Text(found ? tr("Модель найдена","Model found") : tr("Нужна настройка","Setup required"))
                Button(tr("Настроить","Configure")) { page = .speech; query = "" }
            }
            LabeledContent("Codex CLI") {
                let found = Summarizer.findBinary(.codex) != nil
                status(found)
                Text(found ? tr("Установлен","Installed") : tr("Не найден","Not found"))
            }
        }
        Section {
            info("lock",tr("Что передаётся","What is shared"),
                 tr("Для каждой подсказки Codex получает вопрос и до 10 последних реплик. Звук остаётся на Mac. Для работы нужен вход в Codex.","For each suggestion Codex receives the question and up to 10 recent turns. Audio stays on this Mac. Sign in to Codex first."))
            liveButton
        }
    }

    @ViewBuilder private var recording: some View {
            Section(tr("Запись", "Recording")) {
                LabeledContent(tr("Папка", "Folder")) {
                    HStack {
                        Text(settings.outputPath).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Button(tr("Выбрать…", "Choose…"), action: chooseFolder)
                    }
                }
                LabeledContent(tr("Горячая клавиша", "Hotkey")) {
                    HotKeyRecorder(settings: settings)
                }
                LabeledContent(tr("Значок при записи", "Recording icon")) {
                    HStack(spacing: 8) {
                        Image(systemName: StatusBarController.icon(for: settings.recordingIcon).symbol)
                            .foregroundStyle(StatusBarController.color(for: settings.recordingColor).color
                                .map(Color.init(nsColor:)) ?? Color.primary)
                            .accessibilityHidden(true)
                        Picker("", selection: $settings.recordingIcon) {
                            ForEach(StatusBarController.icons, id: \.id) { icon in
                                Label(tr(icon.ru, icon.en), systemImage: icon.symbol).tag(icon.id)
                            }
                        }
                        .labelsHidden().fixedSize()
                        ForEach(StatusBarController.colors, id: \.id) { c in
                            let selected = StatusBarController.color(for: settings.recordingColor).id == c.id
                            Button {
                                settings.recordingColor = c.id
                            } label: {
                                Circle()
                                    .fill(c.color.map(Color.init(nsColor:)) ?? Color.primary)
                                    .frame(width: 14, height: 14)
                                    .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0.9 : 0), lineWidth: 2).padding(-3))
                                    .padding(3)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help(tr(c.ru, c.en))
                            .accessibilityLabel(tr(c.ru, c.en))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                Toggle(tr("Показывать таймер рядом со значком", "Show the timer next to the icon"), isOn: $settings.showTimer)
                if StatusBarController.color(for: settings.recordingColor).color == nil {
                    Text(tr("Без цвета значок записи похож на обычный, поэтому таймер показывается всегда.",
                            "Without a color the recording icon looks like the idle one, so the timer is always shown."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle(tr("Звук при начале и конце записи", "Sound when recording starts and stops"), isOn: $settings.playSounds)
            }
    }

    @ViewBuilder private var automation: some View {
            Section(tr("Автозапись встреч", "Auto-record meetings")) {
                Toggle(tr("Записывать, когда приложение использует микрофон", "Record when an app uses the microphone"), isOn: $settings.autoRecord)
                Toggle(tr("После ручной остановки записывать звонки в других приложениях", "After a manual stop, record calls in other apps"), isOn: $settings.independentAutoStart)
                    .disabled(!settings.autoRecord)
                Text(tr("Если первое приложение продолжает держать микрофон, запись начнётся и закончится вместе с новым звонком. В запись попадает весь системный звук.", "Even if the first app keeps the mic open, recording follows the new call. All system audio is captured."))
                    .font(.caption).foregroundStyle(.secondary)
                Stepper(value: $settings.startDelay, in: 0...60, step: 1) {
                    LabeledContent(tr("Начинать через", "Start after"), value: tr("\(Int(settings.startDelay)) с", "\(Int(settings.startDelay)) s"))
                }
                Stepper(value: $settings.stopDelay, in: 1...300, step: 5) {
                    LabeledContent(tr("Останавливать через", "Stop after"), value: tr("\(Int(settings.stopDelay)) с тишины микрофона", "\(Int(settings.stopDelay)) s of mic silence"))
                }
                Stepper(value: $settings.minDuration, in: 0...600, step: 10) {
                    LabeledContent(tr("Удалять записи короче", "Discard recordings shorter than"), value: tr("\(Int(settings.minDuration)) с", "\(Int(settings.minDuration)) s"))
                }
                Toggle(tr("Останавливать ручную запись вместе со звонком", "Stop manual recording when the call ends"), isOn: $settings.manualEndsWithCall)
                Text(tr("Предупреждайте участников вслух, что встреча записывается. Ответственность за запись и хранение лежит на вас, Murmur её не несёт.", "Tell participants out loud that the meeting is recorded. You are responsible for the recording and its storage; Murmur accepts no liability."))
                    .font(.caption).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    TextField(tr("Игнорировать приложения", "Ignored apps"), text: $settings.ignoreList, axis: .vertical)
                        .lineLimit(1...4)
                    Text(tr("Bundle ID через запятую или с новой строки — их использование микрофона не запускает запись.", "Separate bundle IDs with commas or line breaks. These apps using the microphone will not start a recording."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
    }

    @ViewBuilder private var transcription: some View {
            Section(tr("Расшифровка", "Transcription")) {
                Toggle(tr("Автоматически расшифровывать после записи", "Transcribe automatically after recording"), isOn: $settings.autoTranscribe)
                Picker(tr("Движок", "Engine"), selection: $settings.engine) {
                    Text("whisper.cpp").tag("whisper")
                    Text("Handy").tag("handy")
                }
                if settings.engine == "handy" {
                    LabeledContent("Handy") {
                        HStack {
                            status(isExecutable(settings.handyPath))
                            Text(settings.handyPath).lineLimit(1).truncationMode(.head).foregroundStyle(.secondary)
                            Button(tr("Выбрать…", "Choose…"), action: chooseHandy)
                        }
                    }
                    Text(tr("Используется модель, выбранная в Handy. Handy запускается на каждую фразу и мелькает в Dock.", "Uses the model selected in Handy. Handy is launched for every phrase and flickers in the Dock."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Whisper · Live") {
                    LabeledContent("whisper-cli") {
                        HStack {
                            status(isExecutable(settings.whisperPath))
                            Text(settings.whisperPath).lineLimit(1).truncationMode(.head).foregroundStyle(.secondary)
                            Button(tr("Выбрать…", "Choose…")) { choose(\.whisperPath, directory: "/opt/homebrew/bin", types: []) }
                        }
                    }
                    LabeledContent(tr("Модель", "Model")) {
                        HStack {
                            status(FileManager.default.fileExists(atPath: NSString(string: settings.whisperModel).expandingTildeInPath))
                            Text((settings.whisperModel as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(.secondary)
                            Button(tr("Выбрать…", "Choose…")) {
                                let dir = (NSString(string: settings.whisperModel).expandingTildeInPath as NSString).deletingLastPathComponent
                                choose(\.whisperModel, directory: dir, types: [])
                            }
                        }
                    }
                    Picker(tr("Язык", "Language"), selection: $settings.language) {
                        Text(tr("Автоопределение", "Auto-detect")).tag("auto")
                        Text(tr("Русский", "Russian")).tag("ru")
                        Text("English").tag("en")
                    }
                    Text(tr("Установка: brew install whisper-cpp. Если модели нет, она скачается при первой расшифровке (~550 МБ).", "Install: brew install whisper-cpp. If the model is missing, it is downloaded on the first transcription (~550 MB)."))
                        .font(.caption).foregroundStyle(.secondary)
            }
    }

    @ViewBuilder private var notes: some View {
            Section(tr("Все встречи", "All meetings")) {
                HStack {
                    Text(settings.outputPath)
                        .foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                        .help(settings.outputDir.path)
                    Spacer()
                    Button {
                        do {
                            let folder = settings.outputDir
                            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                            if !NSWorkspace.shared.open(folder) {
                                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path)
                            }
                        } catch {
                            NSAlert(error: error).runModal()
                        }
                    } label: {
                        Label(tr("Открыть папку встреч", "Open meetings folder"), systemImage: "folder")
                    }.fixedSize()
                }
            }
            Section(tr("Итоги встречи (LLM)", "Meeting notes (LLM)")) {
                Toggle(tr("Делать саммари и список задач после расшифровки", "Write a summary and task list after transcription"), isOn: $settings.autoSummarize)
                Picker(tr("Агент", "Agent"), selection: $settings.summaryProvider) {
                    ForEach(SummaryProvider.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .onChange(of: settings.summaryProvider) { _, new in
                    if let p = SummaryProvider(rawValue: new), !p.models.contains(settings.summaryModel) {
                        settings.summaryModel = p.defaultModel
                    }
                }
                LabeledContent(tr("Модель", "Model")) {
                    HStack {
                        TextField(tr("по умолчанию", "default"), text: $settings.summaryModel).frame(maxWidth: 170)
                        if !currentProvider.models.isEmpty {
                            Menu("") {
                                ForEach(currentProvider.models, id: \.self) { m in Button(m) { settings.summaryModel = m } }
                            }
                            .menuStyle(.borderlessButton).fixedSize()
                        }
                    }
                }
                LabeledContent("CLI") {
                    HStack {
                        let path = Summarizer.findBinary(currentProvider)
                        status(path != nil)
                        Text(path ?? tr("не найден — установите \(currentProvider.binaryName) и войдите в аккаунт", "not found — install \(currentProvider.binaryName) and sign in"))
                            .lineLimit(1).truncationMode(.head).foregroundStyle(.secondary)
                    }
                }
                Text(tr("Работает по вашей подписке. Результат — summary.md: кратко, решения, кто кому что должен, ваши задачи.", "Uses your subscription. Output is summary.md: summary, decisions, who owes what to whom, your tasks."))
                    .font(.caption).foregroundStyle(.secondary)
            }
    }

    @ViewBuilder private var skills: some View {
        Section("murmur-meeting-notes") {
            skillRows
            Text(tr("Агент сможет подготовить итоги по папке встречи.", "The agent can write notes from a meeting folder."))
                .foregroundStyle(.secondary)
            if let skillError { Text(skillError).foregroundStyle(.red) }
        }
    }

    @ViewBuilder private var system: some View {
            Section(tr("Система", "System")) {
                Picker(tr("Язык приложения", "App language"), selection: $settings.appLanguage) {
                    Text(tr("Как в системе", "Same as system")).tag("system")
                    Text("Русский").tag("ru")
                    Text("English").tag("en")
                }
                Toggle(tr("Запускать при входе в систему", "Launch at login"), isOn: Binding(
                    get: { launchAtLogin },
                    set: { setLaunchAtLogin($0) }
                ))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }
    }

    @ViewBuilder private var skillRows: some View {
        let installer = SkillInstaller()
        let _ = skillRefresh
        ForEach(installer.availableTargets) { target in
            let state = installer.state(target)
            LabeledContent(target.name) {
                HStack {
                    Text(state == .upToDate ? tr("установлен", "installed") : state == .outdated ? tr("устарел", "outdated") : tr("не установлен", "not installed"))
                        .foregroundStyle(.secondary)
                    Button(state == .notInstalled ? tr("Установить", "Install") : tr("Обновить", "Update")) { runSkill { try installer.install(target) } }
                        .disabled(state == .upToDate || installer.source == nil)
                    if state != .notInstalled {
                        Button(tr("Удалить", "Remove")) { runSkill { try installer.uninstall(target) } }
                    }
                }
            }
        }
    }

    private func runSkill(_ action: () throws -> Void) {
        do { try action(); skillError = nil } catch { skillError = "\(error)" }
        skillRefresh += 1
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.outputDir
        panel.prompt = tr("Выбрать", "Choose")
        if panel.runModal() == .OK, let url = panel.url {
            settings.outputPath = (url.path as NSString).abbreviatingWithTildeInPath
        }
    }

    private var currentProvider: SummaryProvider { SummaryProvider(rawValue: settings.summaryProvider) ?? .copilot }

    private func isExecutable(_ path: String) -> Bool { FileManager.default.isExecutableFile(atPath: path) }

    private func status(_ ok: Bool) -> some View {
        Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .foregroundStyle(ok ? .green : .orange)
    }

    private func choose(_ keyPath: ReferenceWritableKeyPath<AppSettings, String>, directory: String, types: [UTType]) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        if !types.isEmpty { panel.allowedContentTypes = types }
        panel.directoryURL = URL(fileURLWithPath: directory)
        panel.prompt = tr("Выбрать", "Choose")
        if panel.runModal() == .OK, let url = panel.url {
            settings[keyPath: keyPath] = (url.path as NSString).abbreviatingWithTildeInPath
        }
    }

    private func chooseHandy() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = tr("Выбрать", "Choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if url.pathExtension == "app", let exe = Bundle(url: url)?.executableURL {
            settings.handyPath = exe.path
        } else {
            settings.handyPath = url.path
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

struct HotKeyRecorder: View {
    @ObservedObject var settings: AppSettings
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button(action: { settings.capturingHotKey ? stopCapture() : startCapture() }) {
                Text(settings.capturingHotKey ? tr("Нажмите сочетание…", "Press a shortcut…") : (settings.hotKey?.display ?? tr("Не задана", "Not set")))
                    .frame(minWidth: 130)
            }
            if settings.hotKey != nil && !settings.capturingHotKey {
                Button { settings.hotKey = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .help(tr("Убрать горячую клавишу", "Clear hotkey"))
            }
        }
        .onDisappear(perform: stopCapture)
    }

    private func startCapture() {
        settings.capturingHotKey = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Esc cancels
                stopCapture()
            } else if let combo = HotKeyCombo(event: event) {
                settings.hotKey = combo
                stopCapture()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stopCapture() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        settings.capturingHotKey = false
    }
}

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let settings: AppSettings

    private let recorder: RecorderController
    init(settings: AppSettings, recorder: RecorderController) {
        self.settings = settings
        self.recorder = recorder
    }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(settings: settings, recorder: recorder))
            let w = NSWindow(contentViewController: hosting)
            w.title = tr("Murmur — Настройки", "Murmur — Settings")
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.setContentSize(NSSize(width:930,height:640))
            w.contentMinSize = NSSize(width:840,height:560)
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
