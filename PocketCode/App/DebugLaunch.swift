import SwiftUI

/// Debug builds only: seeds demo projects and chats and opens a screen, driven by environment
/// variables. CI uses it to take simulator screenshots of every main screen.
///
///     PC_DEMO=1          create demo projects and chats (idempotent)
///     PC_SCREEN=<name>   chat | empty | sidebar | projects | project | settings | interface | servers,
///                        or a settings screen: providers | agent | prompts | connections | background |
///                        about | interface-text | interface-chat | interface-sidebar
///     PC_COLOR_DEMO=1    on the interface screen, play the colour changes for a screen recording
///     PC_REDUCE_MOTION=1 colour changes behave as with iOS Reduce Motion on
@MainActor
enum DebugLaunch {
    static func run(shell: Shell, router: Router, projects: ProjectStore, settings: SettingsStore) {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["PC_DEMO"] == "1" { seed(projects: projects, settings: settings) }
        guard let screen = env["PC_SCREEN"] else { return }
        let demo = projects.project(named: "Weather App")
        switch screen {
        case "chat":
            if let demo { shell.open(.local(demo, "demo-chat-1")) }
        case "sidebar":
            if let demo { shell.open(.local(demo, "demo-chat-1")) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { shell.setSidebar(true) }
        case "search":
            if let demo { shell.open(.local(demo, "demo-chat-1")) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { shell.setSidebar(true) }
        case "editor", "editor-find":
            if let demo {
                let file = demo.url.appendingPathComponent("index.html")
                let source = "<header class=\"top\">\n  <h1>Погода</h1>\n  <p id=\"city\">Москва</p>\n</header>\n\n<main>Прогноз на неделю</main>\n"
                try? Data(source.utf8).write(to: file, options: .atomic)
                router.push(.fileEditor(demo, file))
            }
        case "github-diff":
            if let demo { router.push(.github(demo)) }
        case "projects":
            router.push(.projects)
        case "project":
            if let demo {
                router.push(.projects)
                router.push(.project(demo))
            }
        case "settings":
            router.push(.settings)
        case "interface":
            router.push(.settings)
            router.push(.interface)
        case "providers": openSettings(.providers)
        case "agent": openSettings(.agent)
        case "prompts": openSettings(.agent, .prompts)
        case "connections": openSettings(.connections)
        case "background": openSettings(.background)
        case "about": openSettings(.about)
        case "interface-text": openSettings(interface: .interfaceText)
        case "interface-chat": openSettings(interface: .interfaceChat)
        case "interface-sidebar": openSettings(interface: .interfaceSidebar)
        case "servers":
            router.push(.servers)
        default:
            break
        }

        /// Opens settings and then the given inner screens, the way a person taps through them.
        func openSettings(_ pages: SettingsPage...) {
            router.push(.settings)
            pages.forEach { router.push(.settingsPage($0)) }
        }
        func openSettings(interface page: SettingsPage) {
            router.push(.settings)
            router.push(.interface)
            router.push(.settingsPage(page))
        }
        #endif
    }

    #if DEBUG
    private static func seed(projects: ProjectStore, settings: SettingsStore) {
        if settings.providers.isEmpty {
            settings.addProvider(ProviderConfig(
                id: "demo", name: "Anthropic", kind: .anthropic, baseURL: "https://api.anthropic.com",
                models: ["claude-sonnet-4-5", "claude-opus-4-1"], icon: "sparkle", presetID: nil
            ))
        }
        let specs: [(String, ProjectTemplate, String, Int?)] = [
            ("Weather App", .web, "Погода на неделю, PWA", 4),
            ("Telegram Bot", .python, "Бот для заметок", 1),
            ("api-server", .node, "", nil),
        ]
        for (name, template, summary, color) in specs where projects.project(named: name) == nil {
            guard let made = try? projects.create(name: name, template: template) else { continue }
            projects.updateMeta(made) {
                $0.summary = summary
                $0.colorIndex = color
                if name == "Weather App" { $0.pinned = true }
            }
        }
        projects.reload()
        guard let weather = projects.project(named: "Weather App"),
              let bot = projects.project(named: "Telegram Bot") else { return }
        let model = settings.defaultModel
        let now = Date()

        func save(_ id: String, _ title: String, _ project: Project, minutesAgo: Double, _ messages: [ChatMessage]) {
            guard SessionStore.load(project.url, id: id) == nil else { return }
            var s = ChatSession.new(id: id, model: model)
            s.title = title
            s.messages = messages
            s.updatedAt = now.addingTimeInterval(-minutesAgo * 60)
            s.inputTokens = 18_400
            s.outputTokens = 2_150
            SessionStore.save(s, project: project.url)
        }

        let before = "<h1>Weather App</h1>\n"
        let after = "<header class=\"top\">\n  <h1>Погода</h1>\n  <p id=\"city\">Москва</p>\n</header>\n"
        let edit = ToolCallInfo(
            callID: "c2", name: "edit",
            input: "{\"filePath\":\"index.html\"}",
            output: "Файл обновлён", status: .completed,
            changes: [FileChange.make(path: "index.html", before: before, after: after, existedBefore: true, existsAfter: true)],
            startedAt: now.addingTimeInterval(-50), endedAt: now.addingTimeInterval(-49)
        )
        let read = ToolCallInfo(
            callID: "c1", name: "read", input: "{\"filePath\":\"index.html\"}",
            output: before, status: .completed,
            startedAt: now.addingTimeInterval(-55), endedAt: now.addingTimeInterval(-54)
        )
        var reply = ChatMessage(role: .assistant, parts: [
            ChatPart(kind: .reasoning("Нужно посмотреть разметку и добавить шапку с городом.")),
            ChatPart(kind: .tool(read)),
            ChatPart(kind: .tool(edit)),
            ChatPart(kind: .text("""
            Добавил шапку с названием и текущим городом. Дальше можно подключить API погоды:

            ```js
            const res = await fetch(`https://api.open-meteo.com/v1/forecast?latitude=55.75&longitude=37.62&daily=temperature_2m_max`)
            const data = await res.json()
            ```

            - **index.html** — новая шапка
            - Стили остались прежними
            """)),
        ], model: "claude-sonnet-4-5")
        reply.thinkingSeconds = 4
        save("demo-chat-1", "Шапка с городом", weather, minutesAgo: 3, [
            ChatMessage(role: .user, parts: [ChatPart(kind: .text("Добавь шапку с названием и городом"))]),
            reply,
        ])
        for i in 2...8 {
            save("demo-chat-\(i)", ["Прогноз на 7 дней", "Тёмная тема", "Иконки погоды", "PWA манифест", "Геолокация", "Кэш запросов", "Тесты"][i - 2], weather,
                 minutesAgo: Double(i * 90), [
                    ChatMessage(role: .user, parts: [ChatPart(kind: .text("Задача номер \(i)"))]),
                    ChatMessage(role: .assistant, parts: [ChatPart(kind: .text("Готово."))]),
                 ])
        }
        save("demo-bot-1", "Команда /remind", bot, minutesAgo: 600, [
            ChatMessage(role: .user, parts: [ChatPart(kind: .text("Сделай команду /remind"))]),
            ChatMessage(role: .assistant, parts: [ChatPart(kind: .text("Добавил обработчик в main.py."))]),
        ])
        save("demo-general-1", "Что такое замыкание?", Workspace.general, minutesAgo: 1500, [
            ChatMessage(role: .user, parts: [ChatPart(kind: .text("Что такое замыкание в JS?"))]),
            ChatMessage(role: .assistant, parts: [ChatPart(kind: .text("Функция вместе с окружением, в котором она создана."))]),
        ])
        projects.reload()
    }
    #endif
}
