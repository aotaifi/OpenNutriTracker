#!/usr/bin/env bash
# Sends one fake scanner event to the Apps Script web app.
# Usage: SHEET_URL=... SHEET_TOKEN=... ./simulate_scan.sh <barcode> [add|remove]
set -euo pipefail
: "${SHEET_URL:?set SHEET_URL}" "${SHEET_TOKEN:?set SHEET_TOKEN}"
barcode="${1:?barcode}"
mode="${2:-add}"
seq="$(date +%s)"
body=$(printf '{"token":"%s","action":"scan","event":{"schema":1,"id":"sim-%s","device":"sim","seq":%s,"at":"%s","mode":"%s","barcode":"%s","owner":""}}' \
  "$SHEET_TOKEN" "$seq" "$seq" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$mode" "$barcode")
# The body goes through stdin, so the token stays out of the process list.
# Apps Script answers with a redirect to the result; -L follows it as GET.
printf "%s" "$body" | curl -sSL -H "Content-Type: application/json" --data @- "$SHEET_URL"
echo
