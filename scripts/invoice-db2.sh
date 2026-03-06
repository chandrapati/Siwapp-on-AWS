#!/bin/bash
#=========================================
# PostgreSQL Setup Script for Siwapp - Replica (DB2)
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
PRIMARY_IP=${3}
REPL_USER="replicator"
REPL_PASS="ReplsiwappPass123"
SLOT_NAME="replica2_slot"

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

# Find PostgreSQL version and data directory
PG_DIR=$(find /etc/postgresql -maxdepth 1 -type d | grep -E '[0-9]+$')
PG_VER=$(basename "$PG_DIR")
DATA_DIR="/var/lib/postgresql/${PG_VER}/main"

# Stop PostgreSQL
echo "Stopping PostgreSQL..."
sudo systemctl stop postgresql

#===============================================================================
# pg_basebackup with retry - wipe and reclone on failure
#===============================================================================
pg_clone() {
    echo "Cleaning data directory..."
    sudo rm -rf ${DATA_DIR}
    sudo mkdir -p ${DATA_DIR}
    sudo chown postgres:postgres ${DATA_DIR}
    sudo chmod 700 ${DATA_DIR}

    echo "Cloning data from primary (${PRIMARY_IP})..."
    sudo -u postgres PGPASSWORD="${REPL_PASS}" pg_basebackup         -h ${PRIMARY_IP} -D ${DATA_DIR} -U ${REPL_USER} -Fp -Xs -P -R
    return $?
}

clone_attempt=1
until pg_clone; do
    echo "[WARN] pg_basebackup failed (attempt ${clone_attempt}/${MAX_RETRIES})."
    if [ $clone_attempt -ge $MAX_RETRIES ]; then
        echo "[ERROR] pg_basebackup failed after ${MAX_RETRIES} attempts. Giving up."
        exit 1
    fi
    echo "Waiting ${RETRY_WAIT}s before retry..."
    sleep $RETRY_WAIT
    clone_attempt=$((clone_attempt + 1))
done

echo "[OK] pg_basebackup clone successful."

#===============================================================================
# Write standby configuration
#===============================================================================
echo "Writing standby configuration..."
sudo tee ${DATA_DIR}/postgresql.auto.conf >/dev/null <<EOF
primary_conninfo = 'host=${PRIMARY_IP} user=${REPL_USER} password=${REPL_PASS}'
primary_slot_name = '${SLOT_NAME}'
EOF

# Allow external connections
echo "Configuring PostgreSQL to allow remote connections..."
sudo sed -i "s/^#listen_addresses = 'localhost'/listen_addresses = '*'/" /etc/postgresql/*/main/postgresql.conf
sudo bash -c "echo 'host all all 0.0.0.0/0 md5' >> /etc/postgresql/*/main/pg_hba.conf"

# Enable and start PostgreSQL
sudo systemctl enable postgresql
sudo systemctl start postgresql
sleep 5

#===============================================================================
# Verify PostgreSQL is running - restart first, reclone if persistently failing
#===============================================================================
pg_verify_start() {
    local attempt=1
    local restart_count=0

    while [ $attempt -le $MAX_RETRIES ]; do
        echo "Checking PostgreSQL is up (attempt ${attempt}/${MAX_RETRIES})..."
        if sudo systemctl is-active --quiet postgresql; then
            echo "[OK] PostgreSQL is running."
            return 0
        fi

        echo "[WARN] PostgreSQL not running (attempt ${attempt})."
        restart_count=$((restart_count + 1))

        # After 2 failed restarts, escalate to full reclone
        if [ $restart_count -ge 2 ]; then
            echo "[WARN] 2 consecutive restart failures - escalating to full reclone..."
            sudo systemctl stop postgresql 2>/dev/null || true

            local reclone_attempt=1
            until pg_clone; do
                echo "[WARN] Reclone attempt ${reclone_attempt}/${MAX_RETRIES} failed."
                if [ $reclone_attempt -ge $MAX_RETRIES ]; then
                    echo "[ERROR] Reclone failed after ${MAX_RETRIES} attempts. Giving up."
                    sudo journalctl -u postgresql --no-pager -n 30
                    sudo tail -20 /var/log/postgresql/postgresql-*-main.log 2>/dev/null || true
                    exit 1
                fi
                echo "Waiting ${RETRY_WAIT}s before reclone retry..."
                sleep $RETRY_WAIT
                reclone_attempt=$((reclone_attempt + 1))
            done

            # Rewrite standby config after reclone
            sudo tee ${DATA_DIR}/postgresql.auto.conf >/dev/null <<EOF
primary_conninfo = 'host=${PRIMARY_IP} user=${REPL_USER} password=${REPL_PASS}'
primary_slot_name = '${SLOT_NAME}'
EOF
            restart_count=0
            echo "[OK] Reclone successful - restarting PostgreSQL..."
        fi

        echo "Waiting ${RETRY_WAIT}s before restart..."
        sleep $RETRY_WAIT
        sudo systemctl restart postgresql
        sleep 5

        attempt=$((attempt + 1))
    done

    echo "[ERROR] PostgreSQL failed to start after ${MAX_RETRIES} attempts. Dumping logs..."
    sudo journalctl -u postgresql --no-pager -n 30
    sudo tail -20 /var/log/postgresql/postgresql-*-main.log 2>/dev/null || true
    exit 1
}

pg_verify_start

echo "[OK] PostgreSQL setup completed successfully!"
