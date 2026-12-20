import Foundation

enum SettingsPage: CaseIterable {
    case home, record, auto, live, speech, notes, skills, system

    private var metadata: (String,String,String,String) {
        switch self {
        case .home: return ("Обзор","Overview","house.fill","главная встреча home meeting")
        case .record: return ("Запись","Recording","mic.fill","папка клавиша значок таймер звук hotkey timer folder icon sound")
        case .auto: return ("Автозапись","Auto-record","clock.fill","микрофон задержка игнорировать исключения delay ignore microphone")
        case .live: return ("Подсказки","Live suggestions","sparkles","live gpt sol terra luna astra codex модель model")
        case .speech: return ("Расшифровка","Transcript","waveform","модель язык handy whisper language model transcription")
        case .notes: return ("Итоги встречи","Meeting notes","doc.text.fill","саммари задачи агент codex claude модель summary provider model")
        case .skills: return ("Навыки агентов","Agent skills","puzzlepiece.extension.fill","скилл установить install skill")
        case .system: return ("Основные","General","gearshape.fill","система запуск вход язык login language system")
        }
    }
    var title: String { tr(metadata.0,metadata.1) }
    var icon: String { metadata.2 }
    func matches(_ text:String) -> Bool {
        let term = text.trimmingCharacters(in:.whitespacesAndNewlines)
        return term.isEmpty || [metadata.0,metadata.1,metadata.3,detail].joined(separator:" ").localizedCaseInsensitiveContains(term)
    }
    var group: String {
        switch self {
        case .record: return tr("Встречи","Meetings")
        case .speech: return tr("Обработка","Processing")
        case .skills: return tr("Приложение","Application")
        default: return ""
        }
    }
    var detail: String {
        switch self {
        case .home: return tr("Начните встречу или откройте сохранённые записи.","Start a meeting or find saved recordings.")
        case .record: return tr("Папка для файлов, сочетание клавиш и вид значка в строке меню.","Choose a folder, a shortcut and the menu bar icon.")
        case .auto: return tr("Когда Murmur начинает и завершает запись звонка.","Choose when Murmur starts and stops recording.")
        case .live: return tr("Короткий ответ во время разговора. Вы сами решаете, что сказать.","One short suggestion during the call. You choose what to say.")
        case .speech: return tr("Для подсказок всегда используется Whisper. Для итогового текста можно выбрать Handy.","Live always uses Whisper. You can use Handy for the final transcript.")
        case .notes: return tr("Отдельный агент готовит решения и задачи после встречи.","A separate agent writes decisions and tasks after the meeting.")
        case .skills: return tr("Установка инструкций по работе с записями для ваших агентов.","Install meeting instructions for your agents.")
        case .system: return tr("Язык интерфейса и запуск Murmur при входе в систему.","Set the language and launch behavior.")
        }
    }
}
