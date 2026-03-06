#!/usr/bin/env bash
###############################################################################
# siwapp_client_generate_traffic.sh
#
# Installs a cron-based login probe that:
#   1. Logs in to Siwapp as demo@example.com / secretsecret
#   2. Visits all main pages: invoices, customers, recurring_invoices,
#      series, templates, taxes, invoices/new
#   3. Creates a draft invoice each run
#   4. Runs every minute via cron
#   5. Logs to /var/log/login_probe.log
#
# Usage: sudo bash siwapp_client_generate_traffic.sh <IP-or-hostname>
#
# NOTE: Always use the App LB *private* IP (e.g. 10.0.1.10) when running
# from inside the VPC. AWS does not allow instances to reach each other via
# the public/Elastic IP from within the same VPC (hairpin NAT limitation).
###############################################################################
set -e

TARGET="$1"
INSTALL_PATH="/usr/local/bin/login_probe.sh"
LOG_FILE="/var/log/login_probe.log"
CRON_TAG="# LOGIN_PROBE_CRON"

if [[ -z "$TARGET" ]]; then
  echo "Usage: $0 <IP-or-domain>"
  exit 1
fi

echo "[+] Installing login probe for target: $TARGET"

sudo tee "$INSTALL_PATH" > /dev/null << 'EOF'
#!/usr/bin/env bash
TARGET="$1"
EMAIL="demo@example.com"
PASSWORD="secretsecret"
LOG_FILE="/var/log/login_probe.log"
BASE_URL="http://${TARGET}"

timestamp() { date '+%Y-%m-%d %H:%M:%S'; }
log() { echo "[$(timestamp)] $1" | tee -a "$LOG_FILE"; }

TMPDIR=$(mktemp -d)
COOKIE="$TMPDIR/cookies.txt"
LOGIN_HTML="$TMPDIR/login.html"

extract_csrf() {
  local file="$1"
  local token
  token=$(grep -oP 'name="_csrf_token"[^>]*value="\K[^"]+' "$file" 2>/dev/null || true)
  if [[ -n "$token" ]]; then echo "$token"; return; fi
  token=$(grep -oP '<meta name="csrf-token" content="\K[^"]+' "$file" 2>/dev/null || true)
  if [[ -n "$token" ]]; then echo "$token"; return; fi
  token=$(grep -oP '<meta content="\K[^"]+(?=" name="csrf-token")' "$file" 2>/dev/null || true)
  if [[ -n "$token" ]]; then echo "$token"; return; fi
  echo ""
}

log "===== Run started ====="

log "GET /users/log_in"
curl -s -c "$COOKIE" "${BASE_URL}/users/log_in" -o "$LOGIN_HTML" 2>/dev/null

CSRF=$(extract_csrf "$LOGIN_HTML")
if [[ -z "$CSRF" ]]; then
  log "FAIL - CSRF extraction failed"
  grep -i 'csrf\|input' "$LOGIN_HTML" | head -5 >> "$LOG_FILE" 2>/dev/null || true
  rm -rf "$TMPDIR"
  exit 1
fi
log "CSRF OK length=${#CSRF}"

log "POST /users/log_in"
LOGIN_STATUS=$(curl -s \
  -b "$COOKIE" -c "$COOKIE" \
  -o /dev/null -w "%{http_code}" \
  -X POST "${BASE_URL}/users/log_in" \
  -H "Content-Type: application/x-www-form-urlencoded" \
  --data-urlencode "_csrf_token=${CSRF}" \
  --data-urlencode "user[email]=${EMAIL}" \
  --data-urlencode "user[password]=${PASSWORD}" \
  --data-urlencode "user[remember_me]=false" 2>/dev/null)
log "Login status: $LOGIN_STATUS"

if [[ "$LOGIN_STATUS" != "302" && "$LOGIN_STATUS" != "200" ]]; then
  log "FAIL - login rejected with status $LOGIN_STATUS"
  rm -rf "$TMPDIR"
  exit 1
fi

log "Login OK - browsing pages"

for path in /invoices /invoices/new /customers /recurring_invoices /series /templates /taxes; do
  S=$(curl -s -b "$COOKIE" -c "$COOKIE" -o /dev/null -w "%{http_code}" "${BASE_URL}${path}" 2>/dev/null)
  log "  GET ${path} -> $S"
  sleep 1
done

log "POST new draft invoice"
NEW_HTML="$TMPDIR/new.html"
curl -s -b "$COOKIE" -c "$COOKIE" "${BASE_URL}/invoices/new" -o "$NEW_HTML" 2>/dev/null
INV_CSRF=$(extract_csrf "$NEW_HTML")
if [[ -n "$INV_CSRF" ]]; then
  CS=$(curl -s -b "$COOKIE" -c "$COOKIE" \
    -o /dev/null -w "%{http_code}" \
    -X POST "${BASE_URL}/invoices" \
    -H "Content-Type: application/x-www-form-urlencoded" \
    --data-urlencode "_csrf_token=${INV_CSRF}" \
    --data-urlencode "invoice[name]=TrafficTest-$(date +%s)" \
    --data-urlencode "invoice[status]=draft" 2>/dev/null)
  log "  POST /invoices -> $CS"
else
  log "  Skipping invoice create - no CSRF on new form"
fi

log "===== Run finished ====="
rm -rf "$TMPDIR"
EOF

sudo chmod +x "$INSTALL_PATH"
sudo touch "$LOG_FILE"
sudo chmod 666 "$LOG_FILE"

echo "[+] Installing cron job (every 1 minute)"
sudo crontab -r 2>/dev/null || true

TMPCRON=$(mktemp)
crontab -l 2>/dev/null | grep -v "$CRON_TAG" | grep -v "login_probe" > "$TMPCRON" || true
echo "$CRON_TAG" >> "$TMPCRON"
echo "* * * * * $INSTALL_PATH $TARGET >> $LOG_FILE 2>&1" >> "$TMPCRON"
crontab "$TMPCRON"
rm -f "$TMPCRON"

echo "[+] Cron job installed:"
crontab -l
echo ""
echo "[+] Installation complete"
echo "[+] Script   : $INSTALL_PATH"
echo "[+] Log file : $LOG_FILE"
echo "[+] Schedule : Every 1 minute"
echo ""
echo "Monitor: tail -f $LOG_FILE"
echo "Test:    $INSTALL_PATH $TARGET"
