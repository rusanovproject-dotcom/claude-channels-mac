#!/bin/bash
# install.sh — установка стабильного Claude Code Channels (Telegram) на macOS.
#
# Что делает:
#   1. Проверяет macOS, claude CLI, tmux, caffeinate (tmux ставит через brew при согласии).
#   2. Спрашивает токен бота и твой Telegram chat_id, пишет .env + access.json.
#   3. Создаёт ОТДЕЛЬНУЮ чистую рабочую папку для бота (важно — см. README).
#   4. Кладёт няньку в ~/.claude/bin, генерит LaunchAgent под твоего юзера.
#   5. Добавляет алиасы coach-* в ~/.zshrc и грузит launchd-агент.
#
# Запуск:  bash install.sh
set -euo pipefail

# ── цвета для читаемости ──────────────────────────────────────────────────────
if [ -t 1 ]; then BOLD=$(tput bold); GREEN=$(tput setaf 2); YELLOW=$(tput setaf 3); RED=$(tput setaf 1); RESET=$(tput sgr0); else BOLD=""; GREEN=""; YELLOW=""; RED=""; RESET=""; fi
say()  { echo "${GREEN}▸${RESET} $*"; }
warn() { echo "${YELLOW}⚠${RESET}  $*"; }
die()  { echo "${RED}✗ $*${RESET}" >&2; exit 1; }
ask()  { local p="$1" v; read -r -p "$(echo "${BOLD}?${RESET} $p ")" v; echo "$v"; }

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
USER_NAME="$(id -un)"
HOME_DIR="$HOME"
STATE_DIR="$HOME/.claude/channels/telegram"
BIN_DIR="$HOME/.claude/bin"
CONF="$HOME/.claude/channels/claude-channels.conf"
PLIST="$HOME/Library/LaunchAgents/com.${USER_NAME}.claude-channels.plist"
SUPERVISOR="$BIN_DIR/claude-channels-supervisor.sh"
LABEL="com.${USER_NAME}.claude-channels"

echo
echo "${BOLD}=== Claude Code Channels для macOS — установка ===${RESET}"
echo

# ── 1. окружение ──────────────────────────────────────────────────────────────
[ "$(uname)" = "Darwin" ] || die "Это скрипт для macOS. У тебя $(uname)."
[ -t 0 ] || die "Запускай интерактивно в терминале: bash install.sh (нужен ввод токена и chat_id). Через пайп/без stdin не сработает."

CLAUDE="$(command -v claude || true)"; [ -z "$CLAUDE" ] && [ -x "$HOME/.local/bin/claude" ] && CLAUDE="$HOME/.local/bin/claude"
[ -n "$CLAUDE" ] && [ -x "$CLAUDE" ] || die "claude CLI не найден. Установи Claude Code и залогинься (claude), потом запусти меня снова."
say "claude найден: $CLAUDE ($("$CLAUDE" --version 2>/dev/null | head -1))"

if ! command -v tmux >/dev/null 2>&1; then
  warn "tmux не установлен."
  if command -v brew >/dev/null 2>&1; then
    a="$(ask 'Поставить tmux через brew? (y/n)')"
    if [ "$a" = "y" ]; then
      brew install tmux || die "brew install tmux упал — смотри ошибку выше и поставь tmux вручную."
    else
      die "tmux обязателен. Поставь: brew install tmux"
    fi
  else
    die "Нет tmux и нет brew. Установи Homebrew (brew.sh), затем: brew install tmux"
  fi
fi
say "tmux найден: $(command -v tmux) ($(tmux -V))"
[ -x /usr/bin/caffeinate ] && say "caffeinate найден (встроен в macOS)" || warn "caffeinate не найден — бот будет работать, но не сможет оттягивать сон."

# ── 2. токен и доступ ─────────────────────────────────────────────────────────
echo
echo "${BOLD}--- Telegram-бот ---${RESET}"
echo "Если бота ещё нет: открой @BotFather → /newbot → получи токен."
echo "Свой chat_id узнай у @userinfobot (он пришлёт число)."
echo

mkdir -p "$STATE_DIR"
EXISTING_TOKEN=""
[ -f "$STATE_DIR/.env" ] && EXISTING_TOKEN="$(grep -E '^TELEGRAM_BOT_TOKEN=' "$STATE_DIR/.env" 2>/dev/null | cut -d= -f2- || true)"

if [ -n "$EXISTING_TOKEN" ]; then
  say ".env с токеном уже есть — оставляю как есть."
else
  TOKEN="$(ask 'Вставь токен бота (вида 1234567890:AAF...):')"
  [ -n "$TOKEN" ] || die "Токен пустой."
  printf 'TELEGRAM_BOT_TOKEN=%s\n' "$TOKEN" > "$STATE_DIR/.env"
  chmod 600 "$STATE_DIR/.env"
  say "Токен записан в $STATE_DIR/.env (права 600)."
fi

if [ -f "$STATE_DIR/access.json" ] && grep -q '"allowFrom"' "$STATE_DIR/access.json" 2>/dev/null && ! grep -q '\[\]' "$STATE_DIR/access.json" 2>/dev/null; then
  say "access.json уже настроен — оставляю."
else
  CHAT_ID="$(ask 'Вставь свой Telegram chat_id (число от @userinfobot):')"
  [[ "$CHAT_ID" =~ ^-?[0-9]+$ ]] || die "chat_id должен быть числом."
  cat > "$STATE_DIR/access.json" <<JSON
{
  "dmPolicy": "allowlist",
  "allowFrom": ["$CHAT_ID"],
  "groups": {},
  "pending": {}
}
JSON
  say "Доступ настроен: писать боту можешь только ты (chat_id $CHAT_ID)."
fi

# ── 3. рабочая папка бота ─────────────────────────────────────────────────────
echo
DEFAULT_WORKDIR="$HOME/claude-bot-workspace"
echo "${BOLD}--- Рабочая папка бота ---${RESET}"
echo "ВАЖНО: бот должен жить в ОТДЕЛЬНОЙ чистой папке, а НЕ в большом рабочем"
echo "проекте. Иначе он подхватит тяжёлый CLAUDE.md, будет долго думать и лезть"
echo "в задачи вместо ответов. По умолчанию: $DEFAULT_WORKDIR"
WD="$(ask "Папка бота [Enter = $DEFAULT_WORKDIR]:")"; WORKDIR="${WD:-$DEFAULT_WORKDIR}"
mkdir -p "$WORKDIR"
if [ ! -f "$WORKDIR/CLAUDE.md" ]; then
  cat > "$WORKDIR/CLAUDE.md" <<'MD'
# Telegram-бот (Claude Code Channels)

Ты отвечаешь на сообщения из Telegram. Будь полезным и кратким.
Отвечай по-русски, если к тебе обращаются по-русски.

Это отдельная рабочая папка только для бота — здесь нет большого проекта.
Не выполняй тяжёлых задач без явной просьбы. Сначала ответь, потом действуй.
MD
  say "Создал $WORKDIR с минимальным CLAUDE.md."
fi

# ── 4. нянька + plist + конфиг ────────────────────────────────────────────────
echo
mkdir -p "$BIN_DIR" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
install -m 755 "$REPO_DIR/bin/claude-channels-supervisor.sh" "$SUPERVISOR"
say "Нянька установлена: $SUPERVISOR"

cat > "$CONF" <<CONF
# Конфиг claude-channels (читается нянькой). Меняй и делай coach-restart.
CHANNELS_WORKDIR="$WORKDIR"
CHANNELS_PLUGIN="plugin:telegram@claude-plugins-official"
CONF
say "Конфиг записан: $CONF"

sed -e "s#__USER__#${USER_NAME}#g" -e "s#__HOME__#${HOME_DIR}#g" -e "s#__SUPERVISOR__#${SUPERVISOR}#g" \
  "$REPO_DIR/templates/launchd.plist.template" > "$PLIST"
say "LaunchAgent сгенерирован: $PLIST"

# ── 5. алиасы ─────────────────────────────────────────────────────────────────
# Целевой rc-файл по реальной оболочке (на macOS обычно zsh, но бывает bash).
case "${SHELL:-}" in
  *zsh)  RC="$HOME/.zshrc" ;;
  *bash) RC="$HOME/.bash_profile" ;;
  *)     RC="$HOME/.profile" ;;
esac
touch "$RC"
if ! grep -q "claude-channels (Telegram бот)" "$RC" 2>/dev/null; then
  cat >> "$RC" <<ALIASES

# === claude-channels (Telegram бот) — управление ===
alias coach-status='launchctl print gui/\$(id -u)/${LABEL} 2>/dev/null | grep -E "state =|pid =|last exit" ; tmux has-session -t claude-channels 2>/dev/null && echo "tmux: жив" || echo "tmux: мёртв"'
alias coach-look='tmux attach -t claude-channels'            # заглянуть глазами (выход: Ctrl-b затем d)
alias coach-logs='tail -f ~/Library/Logs/claude-channels.log'
alias coach-restart='tmux kill-session -t claude-channels'   # нянька + launchd пересоздадут бота
alias coach-stop='launchctl bootout gui/\$(id -u)/${LABEL}'
alias coach-start='launchctl bootstrap gui/\$(id -u) ${PLIST}'
ALIASES
  say "Алиасы coach-* добавлены в $RC (заработают в новом терминале)."
else
  say "Алиасы coach-* уже есть в $RC."
fi

# ── 6. загрузка launchd ───────────────────────────────────────────────────────
echo
launchctl bootout "gui/$(id -u)/${LABEL}" 2>/dev/null || true   # на случай повторной установки
sleep 1                                                          # bootout асинхронен — даём ему завершиться
launchctl bootstrap "gui/$(id -u)" "$PLIST" || die "launchctl bootstrap не сработал. Выполни вручную: launchctl bootout gui/\$(id -u)/${LABEL} ; затем запусти install.sh снова."
say "launchd-агент загружен."
echo
warn "ПЕРВЫЙ запуск: может выскочить окно «claude хочет доступ к связке ключей» —"
warn "жми «Всегда разрешать» (иначе будет спрашивать каждый раз)."
echo
echo "${BOLD}${GREEN}Готово.${RESET} Жди ~15 секунд, потом напиши своему боту в Telegram."
echo "Полезное:  ${BOLD}coach-status${RESET} (жив?)  ${BOLD}coach-restart${RESET} (перезапуск)  ${BOLD}coach-look${RESET} (заглянуть)"
echo "Проверка:  ${BOLD}bash test/smoke-test.sh${RESET}"
echo
echo "${YELLOW}Важно:${RESET} ответ бота приходит за 15-30 секунд и БЕЗ индикатора «печатает» —"
echo "это нормально для базового channels. Подожди, не считай что сломалось."
