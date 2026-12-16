# Agent Island — архитектура

_Обновлено: 2026-12-15. Код ещё не написан; здесь — как он будет устроен. Что и зачем — в `design.md`._

## Схема

```text
Claude Code ─┐                                         ┌─ NotchPanel (плашка в вырезе)
Codex CLI   ─┼─ хук → island-hook ──Unix-сокет──► AgentIsland.app ─┼─ MenuBarItem + Overview
Antigravity ─┘   (мост, stdin/stdout)   (JSON-строки)   │            └─ уведомления macOS
                                                        └─ SessionStore / RequestQueue
```

Агенты не знают о приложении. Они вызывают свой обычный хук — маленькую консольную программу `island-hook`. Мост передаёт событие в приложение через локальный сокет и, если это запрос разрешения, ждёт ответа и печатает его агенту в нужном формате.

## Части

### 1. `island-hook` — мост (консольная программа, Swift)

- Лежит внутри приложения: `AgentIsland.app/Contents/Helpers/island-hook`. В конфиги агентов прописывается абсолютный путь к нему.
- Вызов: `island-hook --agent claude|codex|antigravity`. Событие читает из stdin (JSON агента), название события берёт из самого JSON.
- Не-блокирующие события (старт сессии, промпт, инструменты, остановка) отправляет в приложение и сразу выходит с кодом 0, ничего не печатая.
- Запрос разрешения отправляет и ждёт ответа. Ответ переводит в формат агента:
  - Claude Code и Codex: `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}`, для отказа — `"deny"` и `message`.
  - Antigravity (`PreToolUse`): `{"decision":"allow"|"deny"|"ask","reason":"…"}`.
- Также передаёт приложению, откуда его вызвали: `cwd`, цепочку родительских процессов, `TERM_PROGRAM`/`__CFBundleIdentifier`. По ним «Ответить в окне агента» и клик в обзоре находят нужное окно.

**Главный инвариант — безопасный отказ.** Если приложение не запущено, сокет недоступен, ответ не пришёл вовремя, пришёл мусор или пользователь нажал «Ответить в окне агента», мост **не разрешает ничего**:
- Claude Code и Codex: выходит с кодом 0 без вывода. Агент продолжает свой обычный путь и спрашивает в своём окне.
- Antigravity: печатает `{"decision":"ask"}`. Пустой вывод или падение там означают **разрешение** (по документации хук «fails open», а `decision` по умолчанию `allow`), поэтому молчать нельзя.

Этот путь закрывается тестами в первую очередь.

**Время ожидания.** Мост ждёт меньше, чем таймаут хука у агента: Claude Code и Codex по умолчанию дают 600 с, Antigravity — 30 с. В конфиге Antigravity ставим `timeout` побольше, а мост сам отдаёт `ask` за несколько секунд до истечения.

### 2. Протокол мост ↔ приложение

- Unix-сокет: `~/Library/Application Support/AgentIsland/island.sock`, права `0600`, папка `0700`. Сокет доступен только твоему пользователю, сетевого порта нет.
- Сообщения — JSON-строки (одна строка = одно сообщение), с полем `v` (версия протокола).
- Мост → приложение: `{"v":1,"id":"<uuid>","agent":"claude","event":"PermissionRequest","needsReply":true,"payload":{…исходный JSON агента…},"origin":{…}}`.
- Приложение → мост: `{"v":1,"id":"<uuid>","decision":"allow"|"deny"|"defer","message":"…","remember":false}`. `defer` — «ответить в окне агента», мост превращает его в безопасный отказ (см. выше).
- Исходный JSON агента разбирается в приложении (адаптеры ниже), мост остаётся тупым и маленьким.

### 3. AgentIsland.app (SwiftUI + AppKit)

- **Значок в Dock только при открытом окне.** Запуск — без значка в Dock (`LSUIElement`). Открылось окно настроек — `NSApp.setActivationPolicy(.regular)` и `activate`; закрылось последнее окно — `.accessory`, значок уходит из Dock. `applicationShouldTerminateAfterLastWindowClosed` → `false`. ⌘Q, пока открыто окно, только закрывает окно: `applicationShouldTerminate` отвечает `.terminateCancel`, если выход не пришёл из пункта «Выйти» в меню значка. Выход системы (логаут, перезагрузка) не блокируем. Запуск при входе в систему — `SMAppService`.
- **MenuBarItem** — `NSStatusItem` с однотонным шаблонным значком (`isTemplate`), 4 состояния (простой, работают, ждёт, готово). Клик — меню: агенты со статусом, тихий режим, подключение агентов, настройки, выход.
- **IslandServer** — слушает сокет, держит открытые соединения ждущих мостов, сопоставляет ответ по `id`.
- **Адаптеры агентов** — `ClaudeAdapter`, `CodexAdapter`, `AntigravityAdapter`. Переводят события агента в общую модель: `Session` (агент, проект, задача, статус, время, план) и `PermissionRequest` (что, детали, опасно ли, можно ли «Всегда»).
- **SessionStore** — живые сессии и их статус. Сессия без событий дольше N минут считается простаивающей.
- **RequestQueue** — очередь запросов, по одному на экране.
- **DisplayModeResolver** — выбирает режим для каждого экрана: есть ли системный Dynamic Island (macOS 27.3+ и экран PROLED; признак уточнить на реальном железе), есть ли вырез (`NSScreen.safeAreaInsets.top > 0` / `auxiliaryTopLeftArea`), запущено ли Alcove или похожее (по bundle id из списка). Пересчитывает при `didChangeScreenParametersNotification` и запуске/выходе приложений. Ручной выбор из настроек сильнее автоматики.
- **NotchPanel** — `NSPanel` без рамки, не забирает фокус (`nonactivatingPanel`), уровень окна выше меню-бара и выше Alcove. Три формы: плашка у выреза (Mac с чёлкой), пилюля под меню-баром (нет выреза, внешний монитор), плашка под системным островом (PROLED, если кнопки в Live Activity не работают).
- **LiveActivityPresenter** (macOS 27.3+) — для режима PROLED: запрос и статус как Live Activity через ActivityKit; отдельная цель — widget extension с `ActivityConfiguration` и представлениями `DynamicIsland` (compact, minimal, expanded). Кнопки — `Button(intent:)` с `LiveActivityIntent`, intent отвечает мосту через приложение. Если пользователь выключил Live Activities для приложения (`ActivityAuthorizationInfo`) или их нет — откат на NotchPanel. Ограничения из документации: активность живёт до 8 часов, данные до 4 КБ.
- **Overview** — список агентов: из меню значка и в той же панели у выреза по глобальной горячей клавише (настраиваемая, по умолчанию ⌃⌥I; регистрация через Carbon `RegisterEventHotKey` или библиотеку KeyboardShortcuts).
- **Notifier** — `UNUserNotificationCenter` для «задача готова» и напоминаний в тихом режиме.
- **WindowFocuser** — по `origin` поднимает нужное приложение (Терминал, iTerm, Ghostty, Zed, Antigravity) через `NSRunningApplication`; переход к конкретной вкладке терминала — по возможности, не обязательно.
- **HookInstaller** — экран «Подключить агентов»: показывает, что именно будет дописано, делает резервную копию и аккуратно добавляет свои записи в:
  - `~/.claude/settings.json` → `hooks` (Claude Code);
  - `~/.codex/hooks.json` (Codex);
  - `~/.gemini/config/hooks.json` (Antigravity).
  Чужие хуки не трогает, свои помечает и умеет удалить.
- **Settings** — UserDefaults: горячие клавиши, тихий режим, уведомления, список опасных команд, какие агенты включены.

### 4. Откуда берутся статус и задача

| Что показываем | Claude Code | Codex | Antigravity |
|---|---|---|---|
| Сессия появилась | `SessionStart` | `SessionStart` | `SessionStart` |
| Текущая задача | `UserPromptSubmit` (текст промпта, укороченный) | `UserPromptSubmit` | `PreInvocation` (`lastUserInput`) |
| Последнее действие | `PreToolUse` / `PostToolUse` | `PreToolUse` / `PostToolUse` | `PreToolUse` / `PostToolUse` |
| План с прогрессом | ввод инструмента списка задач в `PreToolUse` | не стандартизовано | не стандартизовано |
| Ждёт разрешения | `PermissionRequest` | `PermissionRequest` | `PreToolUse` |
| Готово | `Stop` | `Stop` | `Stop` |
| Сессия закрыта | `SessionEnd` | `SessionEnd` | — (по простою) |

## Сборка и окружение

- Swift 6, Xcode-проект с тремя целями: `AgentIsland` (приложение), `island-hook` (консольная программа, копируется в `Contents/Helpers`) и `IslandActivity` (widget extension для Live Activities).
- Без App Sandbox: нужен доступ к конфигам агентов и сокету в домашней папке.
- Минимальная macOS 14; Live Activities — только на 27.3+ (`if #available`).
- Подпись: пока локальная; для раздачи — Developer ID и нотаризация. Mac App Store под вопросом из-за песочницы (см. открытые вопросы в design.md).
- Без сторонних зависимостей, кроме, возможно, KeyboardShortcuts (горячие клавиши).

## Проверки

- Юнит-тесты на то, где ошибка дорого стоит: разбор событий каждого агента (по примерам JSON), формат ответа каждому агенту и **все пути безопасного отказа моста** (нет приложения, таймаут, мусор, `defer`).
- Остальное — ручная проверка на Mac: реальные Claude Code, Codex и Antigravity, ноутбук с вырезом, Mac без выреза, PROLED с системным островом (если будет доступ), внешний монитор, рядом с Alcove (свёрнутым и раскрытым), полноэкранный режим, «Не беспокоить».

## Что проверить до написания кода

1. Claude Code: если хук `PermissionRequest` ничего не вернул, сразу ли появляется обычный вопрос в терминале.
2. Codex: то же самое.
3. Antigravity: на какие действия срабатывает `PreToolUse` и как ведёт себя IDE на `ask`.
4. Zed: срабатывают ли хуки Claude Code / Codex / Antigravity, когда их запускает Zed.
5. Alcove: какой уровень окна у его плашки, чтобы наша гарантированно была выше.
6. Live Activities на macOS 27.3 (стоит у владельца): может ли наше приложение (без песочницы, Developer ID) запустить Live Activity; где она видна без PROLED (меню-бар); работают ли в ней кнопки с `LiveActivityIntent`; как быстро обновляется.

## Источники

- Claude Code hooks: https://code.claude.com/docs/en/hooks
- Codex hooks: https://learn.chatgpt.com/docs/hooks
- Antigravity hooks: https://antigravity.google/docs/hooks
- Zed: https://zed.dev/docs/ai/tool-permissions, https://zed.dev/docs/ai/external-agents
