#!/bin/bash
# claude-channels-supervisor.sh
# ─────────────────────────────────────────────────────────────────────────────
# Нянька, которую держит launchd на переднем плане. Она НЕ выходит, пока жив бот.
#
# Зачем нянька, а не запуск claude напрямую из launchd:
#   launchd с KeepAlive перезапускает всё, что завершилось. Голый `tmux new -d`
#   завершается мгновенно (код 0) → launchd крутил бы рестарт каждые N секунд.
#   Поэтому launchd держит ЭТОТ скрипт: он блокируется, пока жива tmux-сессия,
#   и выходит (код 1) только когда сессия реально исчезла — тогда launchd
#   поднимает няньку заново, и она пересоздаёт сессию. Бесконечного цикла нет.
#
# tmux нужен не ради pty (channels — headless event-loop, не TUI), а чтобы:
#   1) пережить закрытие терминала (SIGHUP);
#   2) можно было заглянуть в живого бота глазами: `tmux attach -t claude-channels`.
# ─────────────────────────────────────────────────────────────────────────────
set -u

# launchd даёт куцый PATH — расширяем типовыми локациями macOS (Apple Silicon + Intel).
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"

SESSION="claude-channels"

# Рабочая папка бота и плагин берутся из конфига, который пишет install.sh.
CONF="$HOME/.claude/channels/claude-channels.conf"
# shellcheck source=/dev/null
[ -f "$CONF" ] && source "$CONF"
WORKDIR="${CHANNELS_WORKDIR:-$HOME/claude-bot-workspace}"
PLUGIN="${CHANNELS_PLUGIN:-plugin:telegram@claude-plugins-official}"

# Резолвим бинарники. claude может лежать в ~/.local/bin или в PATH.
CLAUDE="$(command -v claude || true)"
[ -z "$CLAUDE" ] && CLAUDE="$HOME/.local/bin/claude"
TMUX_BIN="$(command -v tmux || true)"

# caffeinate опционален: есть — оттягиваем сон, нет — стартуем claude напрямую
# (иначе exec несуществующего caffeinate уронил бы сессию в цикл рестартов).
CAFFEINATE_PREFIX=""
[ -x /usr/bin/caffeinate ] && CAFFEINATE_PREFIX="/usr/bin/caffeinate -is "

# Без этих двоих стартовать нельзя — громко падаем в лог.
if [ ! -x "$CLAUDE" ]; then
  echo "$(date) FATAL: claude не найден ($CLAUDE). Установи Claude Code CLI." >&2
  exit 1
fi
if [ -z "$TMUX_BIN" ]; then
  echo "$(date) FATAL: tmux не найден. Установи: brew install tmux" >&2
  exit 1
fi

# Если сессии нет — создаём ровно одну (не плодим вторую).
if ! "$TMUX_BIN" has-session -t "$SESSION" 2>/dev/null; then
  echo "$(date) запускаю claude --channels в tmux-сессии '$SESSION' (workdir: $WORKDIR)" >&2
  "$TMUX_BIN" new-session -d -s "$SESSION" \
    "cd '$WORKDIR' && exec ${CAFFEINATE_PREFIX}'$CLAUDE' --channels '$PLUGIN'"
fi

# Foreground-нянька: блокируемся, пока tmux-сессия жива.
while "$TMUX_BIN" has-session -t "$SESSION" 2>/dev/null; do
  sleep 5
done

echo "$(date) сессия '$SESSION' исчезла — выхожу с кодом 1, launchd поднимет заново" >&2
exit 1
