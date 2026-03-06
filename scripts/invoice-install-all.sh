#!/bin/bash
set -euo pipefail

# ===============================
# Global Configuration
# ===============================
SSH_USER="ubuntu"          # Change to your SSH user
KEY_PATH="~/.ssh/id_rsa"   # SSH private key path
REMOTE_SCRIPT_DIR="/tmp"   # Remote location to copy installation scripts

# ===============================
# Node Variables
# ===============================

# --- Database Nodes ---
DB_LB_HOST="invoice-db-lb"
DB_LB_IP="10.1.3.217"

DB_HOSTS=("invoice-db1" "invoice-db2" "invoice-db3")
DB_IPS=("10.1.3.101" "10.1.3.71" "10.1.3.244")

# --- Application Nodes ---
APP_LB_HOST="invoice-app-lb"
APP_LB_IP="10.1.3.125"
APP_LB_FQDN="invoice.example.com"  # FQDN only for app-lb

APP_HOSTS=("invoice-app1" "invoice-app2" "invoice-app3")
APP_IPS=("10.1.3.230" "10.1.3.184" "10.1.3.137")

# ===============================
# Function to run remote installation
# ===============================
run_install() {
  local node_ip=$1
  local node_host=$2
  local script_name=$3
  local lb0=${4:-""}
  local lb1=${5:-""}
  local lb2=${6:-""}
  local lb3=${7:-""}

  echo "----------------------------------------"
  echo "- Installing on $node_host ($node_ip) using $script_name"
  echo "----------------------------------------"

  # Copy script
  scp -o StrictHostKeyChecking=no -i "$KEY_PATH" "$script_name" "$SSH_USER@$node_ip:$REMOTE_SCRIPT_DIR/" >/dev/null

  # Run remotely
    ssh -o StrictHostKeyChecking=no -i "$KEY_PATH" "$SSH_USER@$node_ip" "sudo bash $REMOTE_SCRIPT_DIR/$script_name $node_host $node_ip $lb0 $lb1 $lb2 $lb3"
}

# ===============================
# Execution Order
# ===============================

# 1. Database Nodes
for i in "${!DB_HOSTS[@]}"; do
  run_install "${DB_IPS[i]}" "${DB_HOSTS[$i]}" "invoice-db$((i+1)).sh" "${DB_IPS[0]}"
done

# 2. Database Load Balancer
run_install "$DB_LB_IP" "$DB_LB_HOST" "invoice-db-lb.sh" "${DB_IPS[0]}" "${DB_IPS[1]}" "${DB_IPS[2]}"

# 3. Application Nodes
for i in "${!APP_HOSTS[@]}"; do
  run_install "${APP_IPS[$i]}" "${APP_HOSTS[$i]}" "invoice-app$((i+1)).sh" "$DB_LB_IP"
done

# 4. Application Load Balancer (requires FQDN)
run_install "$APP_LB_IP" "$APP_LB_HOST" "invoice-app-lb.sh" "$APP_LB_FQDN" "${APP_IPS[@]}"

echo "[OK] All installations completed successfully!"
