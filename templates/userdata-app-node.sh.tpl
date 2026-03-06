#!/bin/bash
###############################################################################
# User Data - ${hostname} (Siwapp Application Node)
# Waits for DB LB to be ready before starting app installation.
# App compile + release takes ~15-25 min on t3.micro.
# Logs to: /var/log/siwapp-install.log
###############################################################################
exec > /var/log/siwapp-install.log 2>&1
set -euo pipefail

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
echo " SIWAPP ${hostname} (App Node) - $(date)"
echo "=============================================="

# Install netcat for TCP health check
apt-get update -qq && apt-get install -y -qq netcat-openbsd

echo "Waiting for DB LB (${db_lb_ip}:5432) to be ready..."
until nc -z -w5 "${db_lb_ip}" 5432; do
  echo "  DB LB not ready, retrying in 20s..."
  sleep 20
done
echo "DB LB is up - proceeding with app installation."

# Extra buffer for HAProxy + DB to stabilise
sleep 20

# Write install script
cat > /tmp/invoice-app.sh << 'INSTALLEOF'
${script_content}
INSTALLEOF

chmod +x /tmp/invoice-app.sh
bash /tmp/invoice-app.sh "${hostname}" "${my_ip}" "${db_lb_ip}"

echo "=============================================="
echo " ${hostname} install complete - $(date)"
echo "=============================================="
