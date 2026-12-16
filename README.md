# PocketCode

ИИ-агент для кода на iPhone в духе [opencode](https://opencode.ai). Нативный дизайн iOS: материалы и Liquid Glass, светлая и тёмная тема, SF-шрифты.

## Два режима

**1. Агент на телефоне.** Проекты хранятся в приложении и видны в «Файлах» (папка PocketCode). Агент сам вызывает модель по вашему API-ключу и работает с файлами проекта:

- инструменты как в opencode: `list`, `read`, `write`, `edit`, `glob`, `grep`, `delete`, `move`, `webfetch`;
- режимы **Build** (все инструменты) и **Plan** (только чтение и анализ);
- провайдеры: OpenRouter, Anthropic, OpenAI, Google Gemini, DeepSeek, Groq, Ollama или любой OpenAI-совместимый;
- стриминг ответа, блоки рассуждений, карточки инструментов с diff;
- учитываются `AGENTS.md` / `CLAUDE.md` из проекта и ваши собственные инструкции;
- импорт репозитория с GitHub, импорт папки из «Файлов», экспорт проекта в zip;
- просмотр и редактирование файлов с подсветкой синтаксиса.

Выполнять команды терминала на iOS нельзя, поэтому `bash` есть только во втором режиме.

**2. Пульт для opencode на компьютере.** Телефон подключается к `opencode serve`. Сессии, модели, разрешения и файлы берутся с компьютера, агент получает полный доступ: терминал, git, LSP.

```bash
npm i -g opencode-ai
cd ~/my-project
opencode serve --hostname 0.0.0.0 --port 4096
# если нужен пароль:
# OPENCODE_SERVER_PASSWORD=secret opencode serve --hostname 0.0.0.0 --port 4096
```

В приложении: **+ → Подключить компьютер**, адрес `http://IP-компьютера:4096`. Вне домашней сети удобно использовать Tailscale.

## Сборка IPA на GitHub

Сборку делает workflow [.github/workflows/build-ipa.yml](.github/workflows/build-ipa.yml): runner `macos-15`, Xcode, XcodeGen.

1. Залейте репозиторий на GitHub.
2. Сборка запускается при каждом push в `main`. Вручную её можно запустить из **Actions → Build IPA → Run workflow**.
3. Готовый файл лежит в артефакте **PocketCode-ipa** на странице запуска.
4. Тег `v*` (например `git tag v1.0.0 && git push --tags`) дополнительно создаёт релиз с `.ipa`.

IPA собирается **без подписи**. Установить его можно так:

- **AltStore / SideStore** или **Sideloadly**: подпишут файл вашим Apple ID (бесплатный аккаунт: 7 дней, потом нужно переподписать);
- **TrollStore**: если поддерживается вашей версией iOS;
- своим сертификатом разработчика (например, через `zsign` или Sideloadly).

## Локальная разработка (macOS)

```bash
brew install xcodegen
xcodegen generate
open PocketCode.xcodeproj
```

Требования: Xcode 16+, iOS 17+. На Xcode 26 с iOS 26 SDK включается Liquid Glass, на более старых используются системные материалы.

## Структура

```
PocketCode/
  App/        точка входа и навигация
  Design/     тема, компоненты, Markdown, подсветка, diff
  Models/     модели чата и конфигурации
  Services/   настройки, проекты, Keychain, LLM-клиенты, импорт с GitHub
  Agent/      цикл агента, инструменты, системный промпт
  Remote/     клиент API opencode serve
  Views/      экраны
```
