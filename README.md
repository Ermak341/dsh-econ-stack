# DSH Econ Stack

**Стек экономии контекста для [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness).**

Собирает в один профиль четыре слоя, которые не дают агенту тащить в контекст сырые логи,
целые файлы и устаревшие результаты инструментов. Плюс два наблюдателя, чтобы видеть, куда
вообще уходят токены.

Ставится одним скриптом. Ничего не патчит и не форкает: только официальные пакеты
и один локальный MCP-мостик, который скрипт создаёт сам.

---

## Для какой программы

| | |
|---|---|
| Программа | DeepSeek Harness (DSH), CLI или Desktop |
| Версия DSH | `0.3.0-rc.2` проверено; требуется `>= 0.2.1-rc.2` |
| Node | 24.x (тот, что идёт в комплекте с DSH Desktop) |
| ОС | Windows 10/11 (основная), Linux/macOS — скриптом `install.sh` |
| Профиль | по умолчанию `desktop`, задаётся параметром |

---

## Состав стека

### Экономия

| Компонент | Версия | Что делает | Автоматически? |
|---|---|---|---|
| **dsh-argp** | 2.5.1 | Детерминированно вытесняет устаревшие результаты инструментов (0 вызовов LLM), оригиналы остаются в журнале и достаются по меткам. Заменяет штатную `compaction-basic`. | **Да** |
| **CostMax** (`costmaxx`) | 0.2.0 | MCP-сервер: команда выполняется удалённо, в контекст попадает компактная сводка (падения, ошибки, счётчики), полный вывод лежит в локальном хранилище и достаётся по дайджесту. | По правилу — когда агент вызывает `costmax_run` |
| **dsh-context-lens** | 0.1.x | AST-скелеты кода вместо чтения файла целиком, сжатие логов тестов и сборки. | По правилу — когда агент вызывает `context_lens_code` / `context_lens_log` |

### Наблюдение (токенов в промпт не добавляют)

| Компонент | Версия | Что даёт |
|---|---|---|
| **dsh-context** | 0.95.3 (закреплена) | Страница «Обзор контекста», вкладки «Контекст» и «Флот», команда `/context`: из чего состоит контекст, как он менялся, попадания в кэш, стоимость. |
| **dsh-scope** | 0.3.0 | Lifetime-дашборд токенов: heatmap 52 недели, тренд по моделям, серии. Плюс context lens текущей сессии в шапке чата. |

Ни `dsh-context`, ни `dsh-scope` не регистрируют инструменты модели — на размер запроса они
не влияют, это чистый UI.

---

## Что это даёт на практике

Замер на реальном вызове в этом стеке:

```
302 строки вывода  ->  63 токена в контексте   (1409 -> 63, −94%)
полный вывод       ->  доступен из артефакта построчно (301 строка на месте)
```

Что честно сказать про остальное:

- **argp** экономит сам, но не бесплатно: каждая компакция — один полный перезапрос префикса
  (кэш-мисс). На коротких сессиях выигрыш близок к нулю.
- **CostMax** и **context-lens** экономят только если модель действительно ими пользуется.
  Поэтому в комплекте идёт `agents/AGENTS.md` — правило, которое делает это поведением
  по умолчанию, а не случайностью.
- Каждый подключённый инструмент — это его схема в каждом запросе. На очень коротких задачах
  стек может оказаться чуть дороже, чем без него.

---

## Установка

### Windows (PowerShell 7)

```powershell
# из корня этого репозитория
pwsh -File .\install.ps1

# другой профиль
pwsh -File .\install.ps1 -Profile my-profile

# посмотреть, что будет сделано, ничего не меняя
pwsh -File .\install.ps1 -DryRun

# плюс записать правило экономии в глобальные инструкции агента
pwsh -File .\install.ps1 -AgentRules
```

### Linux / macOS

```bash
./install.sh
./install.sh --profile my-profile --dry-run
./install.sh --agent-rules
```

### Параметры

| Windows | bash | Смысл |
|---|---|---|
| `-Profile` | `--profile` | профиль DSH (по умолчанию `$DSH_PROFILE` или `desktop`) |
| `-DshHome` | `--dsh-home` | каталог DSH (по умолчанию `$DSH_HOME` или `~/.dsh`) |
| `-SkipCostmax` | `--skip-costmax` | не ставить CostMax и его MCP-мост |
| `-AgentRules` | `--agent-rules` | записать правила экономии в `$DSH_HOME/AGENTS.md` (с бэкапом) |
| `-DryRun` | `--dry-run` | только показать план |
| `-CostmaxVersion` | `--costmax-version` | версия релиза CostMax (по умолчанию `v0.2.0`) |

### Что именно делает скрипт

1. Находит исполняемый файл `dsh` (PATH, `$DSH_NODE_EXECUTABLE`, `%LOCALAPPDATA%\Programs\*\resources\runtime\cli\bin\dsh.cmd`).
2. Ставит в профиль пакеты: `@goodandready/dsh-context-lens`, `dsh-argp`, `dsh-context@0.95.3`, `dsh-scope@0.3.0`.
3. Скачивает бинарник CostMax с официального релиза в `$DSH_HOME/tools/costmaxx/`.
4. Раскладывает MCP-мостик в `$DSH_HOME/stacks/dsh-costmaxx-mcp/` (из шаблона
   `bundle/dsh-costmaxx-mcp/cordis.patch.yml.tpl`) и подключает его к профилю.
   На Windows в конфиг мостика подставляется путь к `sh` из Git for Windows — без него
   `costmax_run` не работает (сервер исполняет команду как `sh -c`).
5. По флагу — дописывает правила экономии в `$DSH_HOME/AGENTS.md` (идемпотентно, с бэкапом).

Повторный запуск безопасен: пакеты уже стоят — pnpm скажет «already up to date»,
файлы мостика перезаписываются, блок правил не дублируется.

### Удаление

```powershell
pwsh -File .\uninstall.ps1            # Windows
./uninstall.sh                        # Linux/macOS
```

Убирает пакеты из профиля, MCP-мостик и (по флагу) блок правил из `AGENTS.md`.
Скачанный бинарник CostMax и его артефакты не трогаются: удалите
`$DSH_HOME/tools/costmaxx` и `~/.costmax` вручную, если они не нужны.

---

## Проверка после установки

1. Перезапустите DSH (или перезагрузите страницу GUI).
2. **Plugins** → должны быть строки `dsh-argp`, `dsh-context-lens`, `costmaxx-mcp`,
   `dsh-context`, `dsh-scope` в состоянии active.
3. В сессии:
   - `/argp` — карточка бюджета и статуса компакции;
   - `/context` — панель состава контекста;
   - в шапке чата и футере сайдбара — виджеты `dsh-scope`.
4. Экономия на выводе команд:
   ```
   mcp__costmaxx__costmax_run  command="for i in $(seq 1 300); do echo line $i; done"
   ```
   В ответе будет `Raw tokens` заметно больше `Model-visible tokens` и `Artifact ID`.
5. Сводка по CostMax: `costmaxx savings` (обычной командой, не через MCP).

---

## Ограничения и подводные камни

- **`dsh-argp` забирает компакцию себе.** Он отключает `compaction-basic` и заменяет секции
  пресетов `standard`/`cordis`/`ptc` целиком. Если у вас свой пресет со скопированной
  группой компакции — её нужно привести к тому же виду вручную.
- **`dsh-scope` объявляет peer `@deepseek-ai/dsh-session: >=0.1.0-rc.6 <0.3.0`.**
  На 0.3.0-rc.2 он сейчас загружается, но при пересборке профиля DSH может отклонить его
  по этому диапазону. Скрипт не обходит проверку версий и ничего не патчит: если строка
  пропала после обновления — причина в этом.
- **CostMax на Windows требует `sh`.** Нужен Git for Windows; скрипт ищет его и, если не
  нашёл, пропускает установку CostMax с предупреждением.
- **CostMax исполняет команды с правами вашего процесса.** Локальная телеметрия не отправляется,
  но всё, к чему обращается сама команда, уходит с машины.
- **`dsh-context` ходит в сеть:** прайс-лист `models.dev/api.json`, рекомендации
  с `cdn.jsdelivr.net`, проверка своей версии в npm. Прайс-книга кэшируется локально
  (`$DSH_HOME/storages/dsh-context/`, ~1.7 МБ).
- **Диск:** сами плагины ~4 МБ, но `dsh-scope` тянет `recharts`, `react-dom` и `zod` —
  суммарно ~23 МБ в `node_modules` профиля.
- **Отрисовку панелей скрипт не проверяет** — он проверяет только активацию строк и файлы.

---

## Структура репозитория

```
install.ps1                 установка для Windows
install.sh                  установка для Linux/macOS
uninstall.ps1 / .sh         удаление
agents/economy-rules.md     правило экономии для глобальных инструкций агента
bundle/dsh-costmaxx-mcp/    шаблон MCP-мостика к CostMax
  package.json
  cordis.patch.yml.tpl      подстановки: @@COSTMAXX_EXE@@, @@COSTMAXX_DIR@@, @@ENV_BLOCK@@
  icon.svg
  locale/ru.json, en.json
```

Мостик при установке создаётся в `$DSH_HOME/stacks/dsh-costmaxx-mcp/`, а не берётся
из репозитория напрямую: в его `cordis.patch.yml` попадают абсолютные пути конкретной
машины, поэтому готовый файл в репозитории не хранится.

---

## Лицензии

Скрипты и файлы этого репозитория — MIT (см. `LICENSE`).

Сторонние компоненты ставятся из npm и с GitHub Releases и сохраняют свои лицензии:
`dsh-argp` (MIT), `@goodandready/dsh-context-lens` (MIT), `dsh-context` (MIT),
`dsh-scope` (MIT), CostMax (MIT). Этот репозиторий их не переупаковывает и не модифицирует.

---

## English (short)

**DSH Econ Stack** is a one-script setup of a context-economy stack for DeepSeek Harness:
`dsh-argp` (deterministic pruning of stale tool results), CostMax over MCP (compact command
output with full evidence kept locally), `dsh-context-lens` (AST skeletons and log
compression), plus two observers — `dsh-context` (context composition dashboard, `/context`)
and `dsh-scope` (lifetime token dashboard). Run `./install.sh` from the repo root on
Linux/macOS, or `pwsh -File .\install.ps1` on Windows. The installers are idempotent and
never patch the packages they install.
