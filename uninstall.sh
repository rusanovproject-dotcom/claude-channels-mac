#!/bin/bash
# uninstall.sh — снять Claude Code Channels с автозапуска.
# НЕ трогает токен/доступ (~/.claude/channels/telegram) и рабочую папку бота —
# их удалишь вручную, если нужно. Снимает только launchd-агент, няньку и сессию.
set -u

USER_NAME="$(id -un)"
LABEL="com.${USER_NAME}.claude-channels"
PLIST="$HOME/Library/LaunchAgents/${LABEL}.plist"
SUPERVISOR="$HOME/.claude/bin/claude-channels-supervisor.sh"

echo "=== удаление автозапуска claude-channels ==="

launchctl bootout "gui/$(id -u)/${LABEL}" 2>/dev/null && echo "✓ launchd-агент выгружен" || echo "• launchd-агент уже не загружен"
tmux kill-session -t claude-channels 2>/dev/null && echo "✓ tmux-сессия убита" || echo "• tmux-сессии нет"
[ -f "$PLIST" ] && rm -f "$PLIST" && echo "✓ удалён $PLIST" || echo "• plist уже нет"
[ -f "$SUPERVISOR" ] && rm -f "$SUPERVISOR" && echo "✓ удалена нянька" || echo "• няньки уже нет"

echo
echo "Остались (удали вручную, если хочешь начисто):"
echo "  • токен и доступ: ~/.claude/channels/telegram/"
echo "  • конфиг:         ~/.claude/channels/claude-channels.conf"
echo "  • алиасы coach-*: строки в ~/.zshrc"
echo "  • логи:           ~/Library/Logs/claude-channels*.log"
echo "  • рабочая папка бота (где указал при установке)"
