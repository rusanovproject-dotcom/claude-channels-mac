#!/bin/bash
# smoke-test.sh — проверка, что бот установлен и реально стабилен.
# Прогоняет 7 проверок. Последняя (краш-тест) убивает ИМЕННО процесс claude и
# ждёт автоподъёма — сценарий, ради которого вся обвязка и строилась.
#
# Запуск:  bash test/smoke-test.sh
#   быстрый (без краш-теста):  bash test/smoke-test.sh --no-crash
set -u

USER_NAME="$(id -un)"
LABEL="com.${USER_NAME}.claude-channels"
STATE_DIR="$HOME/.claude/channels/telegram"
PASS=0; FAIL=0
ok()   { echo "  ✅ $*"; PASS=$((PASS+1)); }
bad()  { echo "  ❌ $*"; FAIL=$((FAIL+1)); }

TMUX_BIN="$(command -v tmux || echo tmux)"

# Вернуть PID именно бинарника claude (не tmux и не caffeinate, у которых
# 'claude --channels' тоже сидит в argv). Отличаем по basename исполняемого.
claude_pid() {
  local p comm
  for p in $(pgrep -f 'claude --channels' 2>/dev/null); do
    comm="$(ps -o comm= -p "$p" 2>/dev/null)"
    [ "$(basename "$comm")" = "claude" ] && { echo "$p"; return; }
  done
}

echo "=== smoke-test claude-channels ==="

# 1. бинарники
if command -v claude >/dev/null 2>&1 || [ -x "$HOME/.local/bin/claude" ]; then ok "claude найден"; else bad "claude не найден"; fi
if command -v tmux >/dev/null 2>&1; then ok "tmux найден"; else bad "tmux не найден"; fi

# 2. токен и доступ
if [ -f "$STATE_DIR/.env" ] && grep -q '^TELEGRAM_BOT_TOKEN=.\+' "$STATE_DIR/.env"; then ok "токен бота на месте"; else bad "нет токена в $STATE_DIR/.env"; fi
if [ -f "$STATE_DIR/access.json" ] && grep -q '"allowFrom"' "$STATE_DIR/access.json" && ! grep -qE '"allowFrom"[[:space:]]*:[[:space:]]*\[[[:space:]]*\]' "$STATE_DIR/access.json"; then
  ok "access.json настроен (allowlist не пустой)"
else
  bad "access.json пустой/не настроен — бот не пропустит твои сообщения"
fi

# 3. launchd-агент запущен
if launchctl print "gui/$(id -u)/${LABEL}" >/dev/null 2>&1; then
  STATE="$(launchctl print "gui/$(id -u)/${LABEL}" 2>/dev/null | grep -m1 'state =' | xargs)"
  ok "launchd-агент загружен ($STATE)"
else
  bad "launchd-агент не загружен — запусти coach-start или install.sh"
fi

# 4. ровно один поллер (главная грабля — дубль поллеров = бот молчит)
#    Матчим именно bun-поллер плагина, а не любой server.ts в системе.
POLLERS="$(pgrep -f 'bun server.ts' 2>/dev/null | wc -l | tr -d ' ')"
if [ "$POLLERS" = "1" ]; then ok "ровно 1 поллер (bun server.ts)"
elif [ "$POLLERS" = "0" ]; then bad "поллер не запущен — бот не слушает Telegram"
else bad "поллеров $POLLERS (нужен 1!) — дубль = бот молчит. Сделай coach-restart"; fi

# 5. tmux-сессия жива
if "$TMUX_BIN" has-session -t claude-channels 2>/dev/null; then ok "tmux-сессия claude-channels жива"; else bad "нет tmux-сессии"; fi

# 6. claude-процесс жив
CPID="$(claude_pid)"
if [ -n "$CPID" ]; then ok "процесс claude --channels жив (PID $CPID)"; else bad "claude --channels не запущен"; fi

# 7. краш-тест автоподъёма
if [ "${1:-}" = "--no-crash" ]; then
  echo "  ⏭  краш-тест пропущен (--no-crash)"
elif [ -n "$CPID" ]; then
  echo "  … краш-тест: убиваю claude (PID $CPID), жду автоподъёма до 25с..."
  kill "$CPID" 2>/dev/null || true
  NEW=""
  for _ in $(seq 1 25); do
    sleep 1
    CAND="$(claude_pid)"
    if [ -n "$CAND" ] && [ "$CAND" != "$CPID" ]; then NEW="$CAND"; break; fi
  done
  if [ -n "$NEW" ]; then ok "бот воскрес сам (новый PID $NEW) — автоподъём работает"
  else bad "бот НЕ поднялся за 25с — проверь launchd (coach-logs)"; fi
else
  bad "нечего крашить — claude не был запущен"
fi

echo
echo "=== итог: ${PASS} ✅ / ${FAIL} ❌ ==="
[ "$FAIL" = "0" ] && echo "Всё зелёное. Напиши боту в Telegram (ответ за 15-30с — это норма)." || echo "Есть провалы — смотри выше. Логи: coach-logs"
exit "$FAIL"
