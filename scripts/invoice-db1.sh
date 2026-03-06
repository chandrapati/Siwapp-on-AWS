#!/bin/bash
#=========================================
# PostgreSQL Setup Script for Siwapp - Primary (DB1)
# Tested on Ubuntu 24.04+
#=========================================

#-----------[ Configuration Variables ]-----------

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


HOSTNAME=${1}
DB_USER="siwapp"
DB_PASS="StrongDBPassword"
DB_NAME="siwapp_prod"
REPL_USER="replicator"
REPL_PASS="ReplsiwappPass123"

MAX_RETRIES=5
RETRY_WAIT=60
#--------------------------------------------------

# Set Hostname
echo "Setting hostname to ${HOSTNAME}..."
sudo hostnamectl set-hostname "${HOSTNAME}"

# Update system packages
echo "Updating system..."
apt_update_with_retry

# Install PostgreSQL
echo "Installing PostgreSQL..."
apt_install_with_retry postgresql postgresql-contrib

# Enable and start PostgreSQL
sudo systemctl enable --now postgresql

# Create database role and database
echo "Creating PostgreSQL role and database..."
sudo -u postgres psql -c "CREATE ROLE ${DB_USER} WITH LOGIN PASSWORD '${DB_PASS}';"
sudo -u postgres psql -c "CREATE ROLE ${REPL_USER} WITH REPLICATION LOGIN PASSWORD '${REPL_PASS}';"
sudo -u postgres psql -c "CREATE DATABASE ${DB_NAME} OWNER ${DB_USER} ENCODING 'UTF8';"
sudo -u postgres psql -c "SELECT * FROM pg_create_physical_replication_slot('replica2_slot');"
sudo -u postgres psql -c "SELECT * FROM pg_create_physical_replication_slot('replica3_slot');"

# Allow external connections
echo "Configuring PostgreSQL to allow remote connections..."
sudo sed -i "s/^#listen_addresses = 'localhost'/listen_addresses = '*'/" /etc/postgresql/*/main/postgresql.conf
sudo bash -c "echo 'host all all 0.0.0.0/0 md5' >> /etc/postgresql/*/main/pg_hba.conf"

# Configure Replication
sudo tee -a /etc/postgresql/*/main/postgresql.conf >/dev/null <<EOF
wal_level = replica
max_wal_senders = 10
max_replication_slots = 10
EOF
sudo bash -c "echo 'host replication all 0.0.0.0/0 md5' >> /etc/postgresql/*/main/pg_hba.conf"

# Restart PostgreSQL
echo "Restarting PostgreSQL service..."
sudo systemctl restart postgresql

#===============================================================================
# Verify PostgreSQL is running - retry up to MAX_RETRIES times
#===============================================================================
pg_verify_start() {
    local attempt=1
    while [ $attempt -le $MAX_RETRIES ]; do
        echo "Checking PostgreSQL is up (attempt $attempt/$MAX_RETRIES)..."
        if sudo systemctl is-active --quiet postgresql && \
           sudo -u postgres psql -c "SELECT 1;" >/dev/null 2>&1; then
            echo "[OK] PostgreSQL is running and accepting connections."
            return 0
        fi

        echo "[WARN] PostgreSQL not ready. Waiting ${RETRY_WAIT}s before retry..."
        sleep $RETRY_WAIT

        echo "Attempting restart (attempt $attempt)..."
        sudo systemctl restart postgresql
        sleep 5

        attempt=$((attempt + 1))
    done

    echo "[ERROR] PostgreSQL failed to start after $MAX_RETRIES attempts. Dumping logs..."
    sudo journalctl -u postgresql --no-pager -n 30
    sudo tail -20 /var/log/postgresql/postgresql-*-main.log 2>/dev/null || true
    exit 1
}

pg_verify_start

echo "[OK] PostgreSQL setup completed successfully!"
