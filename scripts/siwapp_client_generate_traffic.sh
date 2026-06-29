#!/usr/bin/env bash
###############################################################################
# siwapp_client_generate_traffic.sh
#
# Merge of:
#   - SIWAPP Orchestration Script's dual-scheme probe (HTTP + HTTPS)
#   - v10's rich page browsing + draft-invoice POST
#
# Each cron tick runs the probe TWICE — once over HTTP and once over HTTPS.
# Each pass:
#   1. GET  /users/log_in  -> extract CSRF
#   2. POST /users/log_in  -> authenticate as demo seed user
#   3. GET  /invoices, /invoices/new, /customers, /recurring_invoices,
#          /series, /templates, /taxes
#   4. POST /invoices  -> create a draft invoice
#
# Result: CSW sees cleartext (port 80) AND TLS (port 443) flows from
# client -> app-lb -> app nodes -> db-lb -> db nodes, plus the full app
# dependency map and DB write traffic for ADM.
#
# Usage:
#   sudo bash siwapp_client_generate_traffic.sh <IP-or-hostname> [cron-schedule]
#
# Optional env overrides:
#   SIWAPP_CRON_SCHEDULE  standard 5-field cron (default: * * * * * = every minute)
#   SIWAPP_EMAIL          (default: demo@example.com)
#   SIWAPP_PASSWORD       (default: secretsecret)
#   SIWAPP_CRON_USER      crontab owner (default: ubuntu)
#
# Examples:
#   sudo bash siwapp_client_generate_traffic.sh 10.0.1.10
#   SIWAPP_CRON_SCHEDULE="0 * * * *" sudo -E bash siwapp_client_generate_traffic.sh 10.0.1.10
#   sudo bash siwapp_client_generate_traffic.sh 10.0.1.10 "*/5 * * * *"
#
# NOTE: Always use the App LB *private* IP (e.g. 10.0.1.10) when running
# from inside the VPC. Cloud providers usually don't hairpin the public IP
# from the same VNet/VPC.
###############################################################################
set -e

TARGET="$1"
INSTALL_PATH="/usr/local/bin/login_probe.sh"
LOG_FILE="/var/log/login_probe.log"
CRON_TAG="# LOGIN_PROBE_CRON"
CRON_USER="${SIWAPP_CRON_USER:-ubuntu}"
DEFAULT_CRON="* * * * *"
CRON_SCHEDULE="${SIWAPP_CRON_SCHEDULE:-${2:-$DEFAULT_CRON}}"

validate_cron_schedule() {
  local sched="$1"
  local fields
  fields=$(echo "$sched" | awk '{print NF}')
  if [[ "$fields" -ne 5 ]]; then
    echo "ERROR: Cron schedule must have exactly 5 fields (min hour day month weekday)."
    echo "       Got $fields field(s): $sched"
    echo "Examples: '* * * * *' (every minute), '0 * * * *' (hourly), '*/5 * * * *' (every 5 min)"
    exit 1
  fi
}

if [[ -z "$TARGET" ]]; then
  echo "Usage: $0 <IP-or-domain> [cron-schedule]"
  echo ""
  echo "Optional env: SIWAPP_CRON_SCHEDULE, SIWAPP_EMAIL, SIWAPP_PASSWORD"
  exit 1
fi

validate_cron_schedule "$CRON_SCHEDULE"

echo "[+] Installing login probe for target: $TARGET"
echo "[+] Cron schedule: $CRON_SCHEDULE (user: $CRON_USER)"

# -----------------------------------------------------------------------------
# Worker script (runs every cron tick)
# -----------------------------------------------------------------------------
sudo tee "$INSTALL_PATH" > /dev/null << 'EOF'
#!/usr/bin/env bash
TARGET="$1"
EMAIL="${SIWAPP_EMAIL:-demo@example.com}"
PASSWORD="${SIWAPP_PASSWORD:-secretsecret}"
LOG_FILE="/var/log/login_probe.log"

timestamp() { date '+%Y-%m-%d %H:%M:%S'; }
log() { echo "[$(timestamp)] $1" | tee -a "$LOG_FILE"; }

extract_csrf() {
  local file="$1"
  local token
  token=$(grep -oP 'name="_csrf_token"[^>]*value="\K[^"]+' "$file" 2>/dev/null || true)
  if [[ -n "$token" ]]; then echo "$token"; return; fi
  token=$(grep -oP '<meta name="csrf-token" content="\K[^"]+' "$file" 2>/dev/null || true)
  if [[ -n "$token" ]]; then echo "$token"; return; fi
  token=$(grep -oP '<meta content="\K[^"]+(?=" name="csrf-token")' "$file" 2>/dev/null || true)
  echo "$token"
}

# One full probe pass over a single scheme (http|https)
run_pass() {
  local SCHEME="$1"
  local BASE_URL="${SCHEME}://${TARGET}"
  local TMP
  TMP=$(mktemp -d)
  local COOKIE="$TMP/cookies.txt"
  local LOGIN_HTML="$TMP/login.html"
  local CURL_OPTS=("-s")
  if [[ "$SCHEME" == "https" ]]; then
    # self-signed cert in lab
    CURL_OPTS+=("-k")
  fi

  log "[$SCHEME] GET /users/log_in"
  curl "${CURL_OPTS[@]}" -c "$COOKIE" "${BASE_URL}/users/log_in" -o "$LOGIN_HTML" 2>/dev/null || true

  local CSRF
  CSRF=$(extract_csrf "$LOGIN_HTML")
  if [[ -z "$CSRF" ]]; then
    log "[$SCHEME] FAIL - CSRF extraction failed (target unreachable on $SCHEME?)"
    rm -rf "$TMP"
    return 0
  fi
  log "[$SCHEME] CSRF OK length=${#CSRF}"

  local LOGIN_STATUS
  LOGIN_STATUS=$(curl "${CURL_OPTS[@]}" \
    -b "$COOKIE" -c "$COOKIE" \
    -o /dev/null -w "%{http_code}" \
    -X POST "${BASE_URL}/users/log_in" \
    -H "Content-Type: application/x-www-form-urlencoded" \
    --data-urlencode "_csrf_token=${CSRF}" \
    --data-urlencode "user[email]=${EMAIL}" \
    --data-urlencode "user[password]=${PASSWORD}" \
    --data-urlencode "user[remember_me]=false" 2>/dev/null || echo "000")
  log "[$SCHEME] POST /users/log_in -> $LOGIN_STATUS"

  if [[ "$LOGIN_STATUS" != "302" && "$LOGIN_STATUS" != "200" ]]; then
    log "[$SCHEME] FAIL - login rejected (status $LOGIN_STATUS)"
    rm -rf "$TMP"
    return 0
  fi

  log "[$SCHEME] Browsing app pages"
  local path S
  for path in /invoices /invoices/new /customers /recurring_invoices /series /templates /taxes; do
    S=$(curl "${CURL_OPTS[@]}" -b "$COOKIE" -c "$COOKIE" \
      -o /dev/null -w "%{http_code}" \
      "${BASE_URL}${path}" 2>/dev/null || echo "000")
    log "[$SCHEME]   GET ${path} -> $S"
    sleep 1
  done

  log "[$SCHEME] POST new draft invoice"
  local NEW_HTML="$TMP/new.html"
  curl "${CURL_OPTS[@]}" -b "$COOKIE" -c "$COOKIE" \
    "${BASE_URL}/invoices/new" -o "$NEW_HTML" 2>/dev/null || true
  local INV_CSRF
  INV_CSRF=$(extract_csrf "$NEW_HTML")
  if [[ -n "$INV_CSRF" ]]; then
    local CS
    CS=$(curl "${CURL_OPTS[@]}" -b "$COOKIE" -c "$COOKIE" \
      -o /dev/null -w "%{http_code}" \
      -X POST "${BASE_URL}/invoices" \
      -H "Content-Type: application/x-www-form-urlencoded" \
      --data-urlencode "_csrf_token=${INV_CSRF}" \
      --data-urlencode "invoice[name]=TrafficTest-${SCHEME}-$(date +%s)" \
      --data-urlencode "invoice[status]=draft" 2>/dev/null || echo "000")
    log "[$SCHEME]   POST /invoices -> $CS"
  else
    log "[$SCHEME]   Skipping invoice create - no CSRF on new form"
  fi

  rm -rf "$TMP"
}

log "===== Run started (target=${TARGET}) ====="
run_pass "http"
run_pass "https"
log "===== Run finished ====="
EOF

sudo chmod +x "$INSTALL_PATH"
sudo touch "$LOG_FILE"
sudo chmod 644 "$LOG_FILE"

# -----------------------------------------------------------------------------
# Safe cron install: preserve other entries, replace only our tagged block
# -----------------------------------------------------------------------------
echo "[+] Installing cron job: $CRON_SCHEDULE"
TMPCRON=$(mktemp)
chmod 600 "$TMPCRON"
# Drop any prior LOGIN_PROBE_CRON entries and any direct login_probe.sh entries
sudo -u "$CRON_USER" crontab -l 2>/dev/null \
  | grep -v "$CRON_TAG" \
  | grep -v "login_probe" \
  > "$TMPCRON" || true
echo "$CRON_TAG" >> "$TMPCRON"
echo "$CRON_SCHEDULE $INSTALL_PATH $TARGET >> $LOG_FILE 2>&1" >> "$TMPCRON"
sudo -u "$CRON_USER" crontab "$TMPCRON"
rm -f "$TMPCRON"

echo "[+] Cron job installed for user $CRON_USER:"
sudo -u "$CRON_USER" crontab -l
echo ""
echo "[+] Installation complete"
echo "[+] Script   : $INSTALL_PATH"
echo "[+] Log file : $LOG_FILE"
echo "[+] Schedule : $CRON_SCHEDULE (HTTP + HTTPS each tick)"
echo ""
echo "Monitor: tail -f $LOG_FILE"
echo "Test:    sudo $INSTALL_PATH $TARGET"
