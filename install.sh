#!/usr/bin/env bash
# DSH Econ Stack — установка для Linux/macOS.
#
# Ставит в профиль DeepSeek Harness четыре слоя экономии контекста и два
# наблюдателя. Скрипт идемпотентен и ничего не патчит в устанавливаемых пакетах.
#
# Использование:
#   ./install.sh [--profile NAME] [--dsh-home DIR] [--skip-costmax]
#                [--agent-rules] [--dry-run] [--costmax-version TAG]

set -euo pipefail

PROFILE="${DSH_PROFILE:-desktop}"
DSH_HOME_DIR="${DSH_HOME:-$HOME/.dsh}"
SKIP_COSTMAX=0
AGENT_RULES=0
DRY_RUN=0
COSTMAX_VERSION="v0.2.0"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUNDLE_SRC="$REPO_ROOT/bundle/dsh-costmaxx-mcp"
RULES_SRC="$REPO_ROOT/agents/economy-rules.md"

NPM_PACKAGES=(
  "@goodandready/dsh-context-lens"
  "dsh-argp"
  "dsh-context@0.95.3"
  "dsh-scope@0.3.0"
)

step() { printf '\n==> %s\n' "$1"; }
ok()   { printf '    OK: %s\n' "$1"; }
warn() { printf '    !  %s\n' "$1" >&2; }
info() { printf '    %s\n' "$1"; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile)          PROFILE="$2"; shift 2 ;;
    --dsh-home)         DSH_HOME_DIR="$2"; shift 2 ;;
    --skip-costmax)     SKIP_COSTMAX=1; shift ;;
    --agent-rules)      AGENT_RULES=1; shift ;;
    --dry-run)          DRY_RUN=1; shift ;;
    --costmax-version)  COSTMAX_VERSION="$2"; shift 2 ;;
    -h|--help)          sed -n '2,20p' "$0"; exit 0 ;;
    *) warn "неизвестный параметр: $1"; exit 2 ;;
  esac
done

resolve_dsh() {
  if command -v dsh >/dev/null 2>&1; then command -v dsh; return; fi
  local candidates=(
    "${DSH_INSTALL_DIR:-}/resources/runtime/cli/bin/dsh"
    "$HOME/.local/share/deepseek-harness/resources/runtime/cli/bin/dsh"
    "/opt/DeepSeek Harness/resources/runtime/cli/bin/dsh"
    "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh"
  )
  local c
  for c in "${candidates[@]}"; do
    [[ -n "$c" && -x "$c" ]] && { echo "$c"; return; }
  done
  warn "не удалось найти dsh; добавьте его в PATH"
  exit 1
}

run() {
  if [[ $DRY_RUN -eq 1 ]]; then info "dry-run: $*"; return; fi
  "$@"
}

DSH_CLI="$(resolve_dsh)"

printf 'DSH Econ Stack — установка\n'
info "профиль:  $PROFILE"
info "DSH home: $DSH_HOME_DIR"
info "dsh:      $DSH_CLI"
info "версия:   $("$DSH_CLI" --version 2>&1 | head -1)"
[[ $DRY_RUN -eq 1 ]] && warn "режим dry-run: файлы и профиль не меняются"

step "Пакеты экономии и наблюдения"
run "$DSH_CLI" plugin --profile "$PROFILE" add "${NPM_PACKAGES[@]}"
ok "${NPM_PACKAGES[*]}"

if [[ $SKIP_COSTMAX -eq 1 ]]; then
  step "CostMax — пропущен (--skip-costmax)"
else
  step "CostMax $COSTMAX_VERSION"
  TOOL_DIR="$DSH_HOME_DIR/tools/costmaxx"
  EXE_PATH="$TOOL_DIR/costmaxx"

  case "$(uname -s)-$(uname -m)" in
    Linux-x86_64)  ASSET="costmaxx-linux-amd64" ;;
    Linux-aarch64) ASSET="costmaxx-linux-arm64" ;;
    Darwin-arm64)  ASSET="costmaxx-darwin-arm64" ;;
    Darwin-x86_64) ASSET="costmaxx-darwin-amd64" ;;
    *) warn "неизвестная платформа $(uname -s)-$(uname -m)"; ASSET="" ;;
  esac

  if [[ -z "$ASSET" ]]; then
    warn "CostMax пропущен: нет сборки под эту платформу"
  else
    URL="https://github.com/derinbarutcu17/costmaxx/releases/download/$COSTMAX_VERSION/$ASSET"
    if [[ $DRY_RUN -eq 1 ]]; then
      info "dry-run: скачать $URL -> $EXE_PATH"
    else
      mkdir -p "$TOOL_DIR"
      if [[ -x "$EXE_PATH" ]]; then
        info "бинарник уже есть: $EXE_PATH"
      else
        curl -fsSL "$URL" -o "$EXE_PATH"
        chmod +x "$EXE_PATH"
      fi
      ok "costmaxx: $("$EXE_PATH" --version 2>&1 | head -1)"
    fi

    step "MCP-мостик CostMax"
    STACK_DIR="$DSH_HOME_DIR/stacks/dsh-costmaxx-mcp"
    if [[ $DRY_RUN -eq 1 ]]; then
      info "dry-run: разложить шаблон в $STACK_DIR и подключить к профилю $PROFILE"
    else
      mkdir -p "$STACK_DIR/locale"
      cp "$BUNDLE_SRC/package.json" "$STACK_DIR/package.json"
      cp "$BUNDLE_SRC/icon.svg"     "$STACK_DIR/icon.svg"
      cp "$BUNDLE_SRC/locale/ru.json" "$STACK_DIR/locale/ru.json"
      cp "$BUNDLE_SRC/locale/en.json" "$STACK_DIR/locale/en.json"

      # На Unix sh уже в PATH, дополнительный env не нужен.
      sed -e "s|@@COSTMAXX_EXE@@|$EXE_PATH|g" \
          -e "s|@@COSTMAXX_DIR@@|$TOOL_DIR|g" \
          -e "/^@@ENV_BLOCK@@/d" \
          "$BUNDLE_SRC/cordis.patch.yml.tpl" > "$STACK_DIR/cordis.patch.yml"

      ok "мостик: $STACK_DIR"
      run "$DSH_CLI" plugin --profile "$PROFILE" add "$STACK_DIR"
      ok "подключён к профилю $PROFILE"
    fi
  fi
fi

if [[ $AGENT_RULES -eq 1 ]]; then
  step "Правила экономии в глобальных инструкциях"
  TARGET="$DSH_HOME_DIR/AGENTS.md"
  MARKER="## DSH Econ Stack"
  if [[ $DRY_RUN -eq 1 ]]; then
    info "dry-run: дописать блок в $TARGET"
  else
    if [[ -f "$TARGET" ]] && grep -qF "$MARKER" "$TARGET"; then
      info "блок уже есть в $TARGET — оставляю как есть"
    else
      if [[ -f "$TARGET" ]]; then
        cp "$TARGET" "$TARGET.bak-$(date +%Y%m%d-%H%M%S)"
        printf '\n%s\n\n' "$MARKER" >> "$TARGET"
        cat "$RULES_SRC" >> "$TARGET"
      else
        printf '%s\n\n' "$MARKER" > "$TARGET"
        cat "$RULES_SRC" >> "$TARGET"
      fi
      ok "записано в $TARGET"
    fi
  fi
fi

cat <<'EOF'

Готово. Дальше:
  1. Перезапустите DSH (или перезагрузите страницу GUI).
  2. Plugins -> строки dsh-argp, dsh-context-lens, costmaxx-mcp, dsh-context, dsh-scope = active.
  3. В сессии: /argp, /context, виджеты dsh-scope в шапке чата.
  4. Экономия на выводе: вызовите mcp__costmaxx__costmax_run с длинной командой.
  5. Сводка: costmaxx savings
EOF
