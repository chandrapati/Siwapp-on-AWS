#!/bin/bash
#===============================================================================
# Siwapp Traffic Generator Client Setup Script
# Tested on Ubuntu 24.04+
#
# Args:
#   $1  HOSTNAME        - this VM's hostname
#   $2  MY_IP           - this VM's private IP
#   $3  APP_LB_EIP      - App LB Elastic IP (public, preferred target)
#   $4  APP_LB_PRIV_IP  - App LB private IP (fallback target)
#   $5  CRON_SCHEDULE   - optional 5-field cron (default: * * * * *)
#
# Env (optional):
#   SIWAPP_CRON_SCHEDULE  same as $5; env wins if both are set
#===============================================================================


# apt update with retry (called from userdata - NAT may still be warming up)
apt_update_with_retry() {
  local retries=8
  local _pause=20
  # Force IPv4 in case not already set
  echo 'Acquire::ForceIPv4 "true";' > /etc/apt/apt.conf.d/99force-ipv4
  for i in $(seq 1 $retries); do
    echo "apt-get update attempt $i/$retries..."
    if apt-get update -y 2>&1; then
      echo "apt-get update succeeded on attempt $i"
      return 0
    fi
    echo "apt-get update failed. Waiting $_pause s before retry..."
    sleep $_pause
  done
  echo "ERROR: apt-get update failed after $retries attempts"
  return 1
}

apt_install_with_retry() {
  local retries=5
  local _pause=20
  local packages="$@"
  for i in $(seq 1 $retries); do
    echo "apt-get install attempt $i/$retries: $packages"
    if apt-get install -y --fix-missing $packages 2>&1; then
      echo "apt-get install succeeded on attempt $i"
      return 0
    fi
    echo "apt-get install failed. Waiting $_pause s before retry..."
    sleep $_pause
    apt-get update -y 2>/dev/null || true
  done
  echo "ERROR: apt-get install failed after $retries attempts for: $packages"
  return 1
}


set -uo pipefail

HOSTNAME=${1}
MY_IP=${2}
APP_LB_EIP=${3}
APP_LB_PRIV_IP=${4}
CRON_SCHEDULE="${SIWAPP_CRON_SCHEDULE:-${5:-* * * * *}}"

PROBE_SCRIPT="/tmp/siwapp_client_generate_traffic.sh"

# Set Hostname
echo "Setting hostname to ${HOSTNAME}..."
sudo hostnamectl set-hostname "${HOSTNAME}"

# Install prerequisites
echo "Installing prerequisites..."
apt_update_with_retry
apt_install_with_retry curl

#-------------------------------------------------------------------------------
# Determine target: try EIP first, fall back to private IP
#-------------------------------------------------------------------------------
# Always use the App LB private IP - instances in the same VPC cannot reach
# each other via public/Elastic IPs (AWS hairpin NAT limitation). The EIP is
# only reachable from outside the VPC.
TARGET="${APP_LB_PRIV_IP}"
echo "Traffic target set to App LB private IP: ${TARGET}"

#-------------------------------------------------------------------------------
# Run traffic generator
#-------------------------------------------------------------------------------
echo "Starting traffic generator against ${TARGET} (cron: ${CRON_SCHEDULE})..."
export SIWAPP_CRON_SCHEDULE="${CRON_SCHEDULE}"
sudo -E bash "${PROBE_SCRIPT}" "${TARGET}" "${CRON_SCHEDULE}"

echo "Traffic generator installed successfully!"
echo "Cron schedule: ${CRON_SCHEDULE} — monitor with: tail -f /var/log/login_probe.log"
