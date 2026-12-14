#!/usr/bin/env bash
# DSH Econ Stack — удаление для Linux/macOS.

set -euo pipefail

PROFILE="${DSH_PROFILE:-desktop}"
DSH_HOME_DIR="${DSH_HOME:-$HOME/.dsh}"
AGENT_RULES=0
DRY_RUN=0

STACK_DIR="$DSH_HOME_DIR/stacks/dsh-costmaxx-mcp"
NPM_PACKAGES=(
  "@goodandready/dsh-context-lens"
  "dsh-argp"
  "dsh-context"
  "dsh-scope"
)

step() { printf '\n==> %s\n' "$1"; }
ok()   { printf '    OK: %s\n' "$1"; }
info() { printf '    %s\n' "$1"; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile)      PROFILE="$2"; shift 2 ;;
    --dsh-home)     DSH_HOME_DIR="$2"; shift 2 ;;
    --agent-rules)  AGENT_RULES=1; shift ;;
    --dry-run)      DRY_RUN=1; shift ;;
    -h|--help)      sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "неизвестный параметр: $1" >&2; exit 2 ;;
  esac
done

run() {
  if [[ $DRY_RUN -eq 1 ]]; then info "dry-run: $*"; return; fi
  "$@"
}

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
  echo "не удалось найти dsh" >&2
  exit 1
}

DSH_CLI="$(resolve_dsh)"
printf 'DSH Econ Stack — удаление\n'
info "профиль: $PROFILE"

step "MCP-мостик CostMax"
if [[ -d "$STACK_DIR" ]]; then
  run "$DSH_CLI" plugin --profile "$PROFILE" remove "$STACK_DIR" >/dev/null
  ok "отключён: $STACK_DIR"
else
  info "мостика нет — пропуск"
fi

step "Пакеты стека"
for pkg in "${NPM_PACKAGES[@]}"; do
  run "$DSH_CLI" plugin --profile "$PROFILE" remove "$pkg" >/dev/null
  ok "убран: $pkg"
done

if [[ $AGENT_RULES -eq 1 ]]; then
  step "Блок правил в AGENTS.md"
  TARGET="$DSH_HOME_DIR/AGENTS.md"
  MARKER="## DSH Econ Stack"
  if [[ ! -f "$TARGET" ]]; then
    info "AGENTS.md нет — пропуск"
  elif ! grep -qF "$MARKER" "$TARGET"; then
    info "блока нет — пропуск"
  elif [[ $DRY_RUN -eq 1 ]]; then
    info "dry-run: вырезать блок из $TARGET"
  else
    cp "$TARGET" "$TARGET.bak-$(date +%Y%m%d-%H%M%S)"
    awk -v marker="$MARKER" 'index($0, marker) { exit } { print }' "$TARGET" > "$TARGET.tmp"
    mv "$TARGET.tmp" "$TARGET"
    ok "блок вырезан"
  fi
fi

cat <<'EOF'

Готово. Бинарник CostMax и его артефакты не тронуты:
  удалить: <DshHome>/tools/costmaxx  и  ~/.costmax
EOF