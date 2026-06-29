#!/bin/bash
###############################################################################
# User Data - invoice-db-lb (HAProxy DB Load Balancer)
# Waits for all 3 PostgreSQL nodes before starting HAProxy.
# Logs to: /var/log/siwapp-install.log
###############################################################################
exec > /var/log/siwapp-install.log 2>&1
set -euo pipefail

log_db_troubleshoot_footer() {
  echo ""
  echo "=============================================="
  echo " DB TROUBLESHOOTING"
  echo "=============================================="
  echo " sudo tail -100 /var/log/siwapp-install.log"
  echo " sudo systemctl status haproxy"
  echo " sudo /usr/local/bin/pg_role_check.sh"
  echo " Guide: https://github.com/chandrapati/Siwapp-on-AWS/blob/main/docs/DB-Troubleshooting-Guide.md"
  echo "=============================================="
}
trap 'log_db_troubleshoot_footer' ERR

# Force IPv4 for apt - NAT Gateway does not route IPv6
echo 'Acquire::ForceIPv4 "true";' > /etc/apt/apt.conf.d/99force-ipv4

# Disable apt automatic updates that could lock dpkg
systemctl stop unattended-upgrades 2>/dev/null || true
systemctl disable unattended-upgrades 2>/dev/null || true

###############################################################################
# NAT Gateway Connectivity Check
# Private subnet EC2 instances boot in ~60s but NAT Gateway may take 2-5 min.
# We wait up to 5 minutes checking multiple endpoints before proceeding.
###############################################################################
echo "$(date) - Waiting for NAT Gateway to be fully routing..."
NAT_READY=false
for i in $(seq 1 30); do
  # Try multiple endpoints - if ANY responds, NAT is ready
  if curl -sf --max-time 8 --retry 1 http://us-east-1.ec2.archive.ubuntu.com/ubuntu/ >/dev/null 2>&1 || \
     curl -sf --max-time 8 --retry 1 http://checkip.amazonaws.com >/dev/null 2>&1 || \
     curl -sf --max-time 8 --retry 1 http://169.254.169.254/latest/meta-data/instance-id >/dev/null 2>&1; then
    echo "$(date) - NAT Gateway is ready after $i attempts ($(( i * 10 ))s)"
    NAT_READY=true
    break
  fi
  echo "$(date) - NAT not ready yet ($i/30), waiting 10s..."
  sleep 10
done

if [ "$NAT_READY" = "false" ]; then
  echo "$(date) - WARNING: NAT Gateway check timed out after 5 min. Proceeding anyway..."
fi

# Extra buffer after NAT becomes available
sleep 10

###############################################################################
# Robust apt-get Functions
###############################################################################

# Kill any existing apt locks
kill_apt_locks() {
  killall apt apt-get dpkg 2>/dev/null || true
  rm -f /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock \
        /var/cache/apt/archives/lock /var/lib/apt/lists/lock 2>/dev/null || true
  dpkg --configure -a 2>/dev/null || true
}

apt_update_with_retry() {
  local retries=8
  local _pause=20
  kill_apt_locks
  for i in $(seq 1 $retries); do
    echo "$(date) - apt-get update attempt $i/$retries..."
    if apt-get update -y 2>&1; then
      echo "$(date) - apt-get update succeeded"
      return 0
    fi
    echo "$(date) - apt-get update failed. Waiting $_pause s..."
    kill_apt_locks
    sleep $_pause
  done
  echo "$(date) - ERROR: apt-get update failed after $retries attempts"
  return 1
}

apt_install_with_retry() {
  local retries=5
  local _pause=20
  local packages="$@"
  for i in $(seq 1 $retries); do
    echo "$(date) - apt-get install attempt $i/$retries: $packages"
    if DEBIAN_FRONTEND=noninteractive apt-get install -y --fix-missing $packages 2>&1; then
      echo "$(date) - apt-get install succeeded: $packages"
      return 0
    fi
    echo "$(date) - apt-get install failed. Waiting $_pause s..."
    kill_apt_locks
    apt-get update -y 2>/dev/null || true
    sleep $_pause
  done
  echo "$(date) - ERROR: apt-get install failed after $retries attempts for: $packages"
  return 1
}

# Pre-install essential tools immediately while the rest of the script runs
echo "$(date) - Pre-installing essential tools..."
apt_update_with_retry
apt_install_with_retry curl wget netcat-openbsd gnupg ca-certificates
echo "$(date) - Essential tools ready."


echo "=============================================="
echo " SIWAPP DB-LB - $(date)"
echo "=============================================="

# Install netcat for TCP health checks
apt-get update -qq && apt-get install -y -qq netcat-openbsd

for node_ip in "${db1_ip}" "${db2_ip}" "${db3_ip}"; do
  echo "Waiting for DB node ($node_ip:5432)..."
  until nc -z -w5 "$node_ip" 5432; do
    echo "  $node_ip not ready, retrying in 15s..."
    sleep 15
  done
  echo "  $node_ip is ready."
done

# Write install script
cat > /tmp/invoice-db-lb.sh << 'INSTALLEOF'
${script_content}
INSTALLEOF

chmod +x /tmp/invoice-db-lb.sh
bash /tmp/invoice-db-lb.sh "${hostname}" "${my_ip}" "${db1_ip}" "${db2_ip}" "${db3_ip}"

echo "=============================================="
echo " DB-LB install complete - $(date)"
echo "=============================================="
log_db_troubleshoot_footer
