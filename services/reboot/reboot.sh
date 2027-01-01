#!/bin/bash
# Monthly reboot on the 1st at 4am (see Dockerfile), once that day's backup is
# done. At boot, minilab.service updates everything (scripts/boot-update.sh).
# `reboot.sh --check` only checks that rebooting is allowed.

REPORT_FILE="/mnt/ssd/backup-report/last-run.log"
PENDING_FILE="/mnt/ssd/reboot/pending"
MAX_WAIT_MIN=180
# MinisButler reads PENDING_FILE every 5 min to announce the reboot
ANNOUNCE_DELAY_MIN=10

log() {
  echo "[reboot] $*"
}

login1() {
  dbus-send --system --print-reply --dest=org.freedesktop.login1 \
    /org/freedesktop/login1 "org.freedesktop.login1.Manager.$1" "${@:2}"
}

if [ "$1" = "--check" ]; then
  login1 CanReboot
  exit
fi

date +%s >"$PENDING_FILE"

today=$(date -d 00:00 +%s)
for ((i = 0; i < MAX_WAIT_MIN; i++)); do
  last=$(head -n 1 "$REPORT_FILE" 2>/dev/null)
  [[ "$last" =~ ^[0-9]+$ ]] && [ "$last" -ge "$today" ] && break
  sleep 60
done

if [ "$i" -lt "$MAX_WAIT_MIN" ]; then
  log "today's backup done, rebooting in ${ANNOUNCE_DELAY_MIN} min"
else
  log "no backup today after ${MAX_WAIT_MIN} min, rebooting anyway in ${ANNOUNCE_DELAY_MIN} min"
fi
sleep "$((ANNOUNCE_DELAY_MIN * 60))"

if ! login1 Reboot boolean:false; then
  log "reboot request failed"
  rm -f "$PENDING_FILE"
fi
