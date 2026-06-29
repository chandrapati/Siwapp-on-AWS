# Siwapp on AWS — Database Troubleshooting Guide

**Repository:** [Siwapp-on-AWS](https://github.com/chandrapati/Siwapp-on-AWS)  
**Purpose:** Step-by-step instructions to verify, troubleshoot, and manually recover the PostgreSQL database tier after `terraform apply`.

> **Quick link:** [View HTML version](./DB-Troubleshooting-Guide.html) · [README troubleshooting](../README.md#troubleshooting)

---

## Before you start

| Item | Detail |
|------|--------|
| **Deploy time** | Full stack install takes **25–35 minutes** after `terraform apply` completes. Elixir compile on app nodes is slow. |
| **Do not panic early** | `terraform apply` finishing does **not** mean the database is ready. Always check install logs first. |
| **Primary log file** | `/var/log/siwapp-install.log` on every EC2 instance |
| **Terraform health log** | `/tmp/siwapp-health-*.log` on the laptop where you ran `terraform apply` (written ~20 min after apply) |
| **SSH bastion** | App load balancer (`invoice-app-lb`) — only instance with a public IP |

---

## Architecture

```
Internet
    |
    v
[App LB]  10.0.1.10  (public — SSH jump host)
    |
    +-- [App1/2/3]  10.0.2.30–32  (Siwapp)
    |         |
    |         v  TCP 5432
    +-- [DB LB]  10.0.2.20  (HAProxy — routes to PRIMARY only)
              |
        +-----+-----+
        v     v     v
      db1   db2   db3
     .10   .11   .12
   PRIMARY REPLICA REPLICA
```

### Fixed private IPs

| Hostname | IP | Role |
|----------|-----|------|
| invoice-db1 | 10.0.2.10 | PostgreSQL primary |
| invoice-db2 | 10.0.2.11 | PostgreSQL replica |
| invoice-db3 | 10.0.2.12 | PostgreSQL replica |
| invoice-db-lb | 10.0.2.20 | HAProxy (port 5432) |
| invoice-app1 | 10.0.2.30 | Siwapp app |
| invoice-app2 | 10.0.2.31 | Siwapp app |
| invoice-app3 | 10.0.2.32 | Siwapp app |
| invoice-client | 10.0.2.40 | Traffic generator |

### Database credentials (demo / lab only)

| Purpose | User | Password | Database |
|---------|------|----------|----------|
| Application | `siwapp` | `StrongDBPassword` | `siwapp_prod` |
| Replication | `replicator` | `ReplsiwappPass123` | — |

---

## Step 1 — Gather connection info from Terraform

On the machine where you deployed:

```bash
cd <terraform-directory>
terraform output app_lb_public_ip
terraform output ssh_db1_via_app_lb
terraform output key_pair_file
terraform output instance_private_ips
```

Save the **app LB public IP** and path to **`siwapp-key.pem`**.

---

## Step 2 — SSH into the environment

```bash
# From your laptop — load the key
chmod 400 ./siwapp-key.pem
ssh-add ./siwapp-key.pem

# Connect to DB primary via app-lb jump host
ssh -A -i ./siwapp-key.pem -J ubuntu@<APP_LB_PUBLIC_IP> ubuntu@10.0.2.10
```

**SSH troubleshooting**

| Problem | Fix |
|---------|-----|
| `Permission denied (publickey)` | Use `./siwapp-key.pem` in the project directory, not `~/.ssh/` unless you copied it there |
| Connection timeout | Re-run `terraform plan` and `terraform apply` from your **current network** so your IP is in the security group (`auto_detect_ip = true`) |
| Cannot jump to private host | Use `-A` (agent forwarding): `ssh-add ./siwapp-key.pem` then `ssh -A -i ./siwapp-key.pem ...` |

---

## Step 3 — Check install logs (do this first on every DB node)

Install progress is logged to **`/var/log/siwapp-install.log`**. Check this before running any manual fixes.

### 3A — DB primary (invoice-db1, 10.0.2.10)

```bash
ssh -A -i ./siwapp-key.pem -J ubuntu@<APP_LB_PUBLIC_IP> ubuntu@10.0.2.10

# Last 100 lines
sudo tail -100 /var/log/siwapp-install.log

# Follow live (Ctrl+C to stop)
sudo tail -f /var/log/siwapp-install.log
```

**Healthy log ending on db1:**

```
[OK] PostgreSQL is running and accepting connections.
[OK] PostgreSQL setup completed successfully!
==============================================
 DB1 install complete - <timestamp>
==============================================
```

### 3B — DB replicas (invoice-db2 / db3, 10.0.2.11 / .12)

```bash
ssh -A -i ./siwapp-key.pem -J ubuntu@<APP_LB_PUBLIC_IP> ubuntu@10.0.2.11
sudo tail -100 /var/log/siwapp-install.log
```

**Healthy log sequence on replicas:**

```
Waiting for DB1 primary (10.0.2.10:5432) to be ready...
DB1 is up - proceeding with replica setup.
[OK] pg_basebackup clone successful.
[OK] PostgreSQL is running.
 invoice-db2 install complete - <timestamp>
```

### 3C — DB load balancer (invoice-db-lb, 10.0.2.20)

```bash
ssh -A -i ./siwapp-key.pem -J ubuntu@<APP_LB_PUBLIC_IP> ubuntu@10.0.2.20
sudo tail -100 /var/log/siwapp-install.log
```

**Healthy log ending on db-lb:**

```
Waiting for DB node (10.0.2.10:5432)...
  10.0.2.10 is ready.
  ... (db2, db3 ready)
[OK] HAProxy role-aware setup completed!
 invoice-db-lb install complete - <timestamp>
```

### 3D — App nodes (if DB is up but browser fails)

```bash
ssh -A -i ./siwapp-key.pem -J ubuntu@<APP_LB_PUBLIC_IP> ubuntu@10.0.2.30
sudo tail -100 /var/log/siwapp-install.log
```

Look for `mix ecto.create`, `mix ecto.migrate`, and `install complete`.

### 3E — Terraform automated health log (on your laptop)

```bash
ls -lt /tmp/siwapp-health-*.log | head -3
cat $(ls -t /tmp/siwapp-health-*.log | head -1)
```

Look for `STATUS: ALL CHECKS PASSED` or which tier failed (`DB1`, `DB2`, `DB-LB`, etc.).

---

## Step 4 — Verify each database tier (bottom-up)

Work in this order: **db1 → db2/db3 → db-lb → app**.

### 4A — DB1 primary checks (10.0.2.10)

```bash
sudo systemctl status postgresql
sudo -u postgres psql -c "SELECT version();"
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"     # expect: f
sudo -u postgres psql -c "\du"                              # siwapp + replicator
sudo -u postgres psql -c "\l"                                 # siwapp_prod
sudo -u postgres psql -c "SELECT * FROM pg_replication_slots;"
nc -z localhost 5432 && echo "port 5432 OK"

# Test app credentials on primary
PGPASSWORD=StrongDBPassword psql -h localhost -U siwapp -d siwapp_prod -c "SELECT 1;"
```

Expected replication slots: `replica2_slot`, `replica3_slot`.

### 4B — DB2 / DB3 replica checks (10.0.2.11, 10.0.2.12)

On each replica:

```bash
sudo systemctl status postgresql
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"     # expect: t
nc -z localhost 5432 && echo "port 5432 OK"
```

On **db1**, confirm streaming replication:

```bash
sudo -u postgres psql -c "SELECT client_addr, state, sync_state FROM pg_stat_replication;"
```

Both replica IPs should show `state = streaming`.

### 4C — DB load balancer checks (10.0.2.20)

```bash
sudo systemctl status haproxy
nc -z localhost 5432 && echo "HAProxy listening"

# Backend status
echo "show stat" | sudo socat stdio /var/run/haproxy/admin.sock | cut -d',' -f1,2,18 | column -t -s','

# Force primary-only routing (disables replicas for writes)
sudo /usr/local/bin/pg_role_check.sh
systemctl status pg_role_check.timer

# End-to-end SQL through the LB (same path the app uses)
PGPASSWORD=StrongDBPassword psql -h 10.0.2.20 -U siwapp -d siwapp_prod -c "SELECT 1;"
```

---

## Step 5 — End-to-end “database is working” test

Run from an **app node** (10.0.2.30) after Step 4 passes:

```bash
# TCP connectivity to DB LB
nc -zv 10.0.2.20 5432

# SQL through LB
PGPASSWORD=StrongDBPassword psql -h 10.0.2.20 -U siwapp -d siwapp_prod -c "\dt"

# If app install finished, tables should exist
PGPASSWORD=StrongDBPassword psql -h 10.0.2.20 -U siwapp -d siwapp_prod -c "SELECT count(*) FROM users;"
```

**Full stack proof (from laptop):**

```bash
curl -I http://<APP_LB_PUBLIC_IP>        # expect 302
curl -sk https://<APP_LB_PUBLIC_IP>     # expect 302 (self-signed cert)
```

Browser login: `demo@example.com` / `secretsecret`

---

## Step 6 — Common log errors and manual fixes

### Fix A — apt / NAT timeout in install log

**Log symptoms:** `apt-get update failed`, `connection timed out`, `NAT not ready`

**Verify NAT from the affected node:**

```bash
curl -sf --max-time 10 http://checkip.amazonaws.com && echo "NAT OK"
```

**Manual re-run (on the affected node):**

```bash
# db1
sudo bash /tmp/invoice-db1.sh invoice-db1 10.0.2.10 10.0.2.20

# db2
sudo bash /tmp/invoice-db2.sh invoice-db2 10.0.2.11 10.0.2.10

# db3
sudo bash /tmp/invoice-db3.sh invoice-db3 10.0.2.12 10.0.2.10

# db-lb
sudo bash /tmp/invoice-db-lb.sh invoice-db-lb 10.0.2.20 10.0.2.10 10.0.2.11 10.0.2.12
```

If `/tmp/invoice-*.sh` is missing, copy from the repo [`scripts/`](../scripts/) folder via `scp`.

---

### Fix B — PostgreSQL won't start on db1

```bash
sudo journalctl -u postgresql --no-pager -n 50
sudo tail -50 /var/log/postgresql/postgresql-*-main.log
sudo systemctl restart postgresql
sudo systemctl status postgresql
```

If re-running the install script reports "role already exists", that is OK — focus on getting `postgresql` active and port 5432 open.

---

### Fix C — Replica pg_basebackup failed

**Log symptoms:** `[ERROR] pg_basebackup failed after 5 attempts`

**On db1 first — confirm primary is ready:**

```bash
sudo -u postgres psql -c "\du replicator"
sudo -u postgres psql -c "SELECT * FROM pg_replication_slots;"
nc -z 10.0.2.10 5432    # run from db2 or db3
```

**On failed replica (example: db2):**

```bash
sudo systemctl stop postgresql
PG_VER=$(basename $(find /etc/postgresql -maxdepth 1 -type d | grep -E '[0-9]+$'))
DATA_DIR="/var/lib/postgresql/${PG_VER}/main"
sudo rm -rf ${DATA_DIR}
sudo mkdir -p ${DATA_DIR}
sudo chown postgres:postgres ${DATA_DIR}
sudo chmod 700 ${DATA_DIR}

sudo -u postgres PGPASSWORD=ReplsiwappPass123 pg_basebackup \
  -h 10.0.2.10 -D ${DATA_DIR} -U replicator -Fp -Xs -P -R

# db2 — use replica2_slot; db3 — use replica3_slot
sudo tee ${DATA_DIR}/postgresql.auto.conf >/dev/null <<EOF
primary_conninfo = 'host=10.0.2.10 user=replicator password=ReplsiwappPass123'
primary_slot_name = 'replica2_slot'
EOF

sudo systemctl start postgresql
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"   # expect: t
```

Re-check install log:

```bash
sudo tail -20 /var/log/siwapp-install.log
```

---

### Fix D — DB-LB up but psql to 10.0.2.20 fails

```bash
sudo systemctl status haproxy
sudo /usr/local/bin/pg_role_check.sh
PGPASSWORD=StrongDBPassword psql -h 10.0.2.10 -U siwapp -d siwapp_prod -c "SELECT NOT pg_is_in_recovery();"
# must return: t

# Re-run db-lb install if needed
sudo bash /tmp/invoice-db-lb.sh invoice-db-lb 10.0.2.20 10.0.2.10 10.0.2.11 10.0.2.12
```

---

### Fix E — DB works but app shows “relation does not exist”

Database is up but schema was not migrated. On **app1** (repeat on app2/app3 if needed):

```bash
sudo -u siwapp bash -c '
  export MIX_ENV=prod
  export DATABASE_URL=ecto://siwapp:StrongDBPassword@10.0.2.20/siwapp_prod
  export SECRET_KEY_BASE=$(grep SECRET_KEY_BASE /etc/default/siwapp | cut -d= -f2)
  cd /var/www/siwapp
  mix ecto.create
  mix ecto.migrate
  mix siwapp.demo force
'
sudo systemctl restart siwapp
systemctl status siwapp
```

Verify in log:

```bash
sudo tail -30 /var/log/siwapp-install.log
```

---

### Fix F — Full DB tier recovery (order matters)

Only if multiple nodes failed. **Do not skip order.**

1. **db1** (primary) — must complete first  
2. **db2, db3** (replicas) — wait for db1 port 5432 + replication slots  
3. **db-lb** — wait for all three DB nodes  
4. **app1–3** — wait for db-lb port 5432  

After each step, confirm in the install log:

```bash
sudo grep -E "install complete|ERROR|failed" /var/log/siwapp-install.log | tail -10
```

---

## Decision tree

```
terraform apply finished?
  |
  +-- Wait 30 minutes
  |
  +-- Check /var/log/siwapp-install.log on db1 (Step 3A)
        |
        +-- Still installing?  --> Wait; do not intervene
        +-- apt/NAT errors?    --> Fix A
        +-- db1 postgresql down? --> Fix B
        +-- db2/db3 basebackup fail? --> Fix C (db1 must be healthy first)
        +-- db-lb port 5432 closed?  --> Fix D
        +-- psql to 10.0.2.20 OK but no tables? --> Fix E
        +-- DB OK, browser fails?  --> Check app: systemctl status siwapp on 10.0.2.30
```

---

## Customer checklist

- [ ] Waited **30 minutes** after `terraform apply`
- [ ] Checked `/tmp/siwapp-health-*.log` on laptop (Step 3E)
- [ ] SSH to db1 works (Step 2)
- [ ] `/var/log/siwapp-install.log` on db1 shows **install complete** (Step 3A)
- [ ] `pg_is_in_recovery()` = **f** on 10.0.2.10 (Step 4A)
- [ ] `pg_is_in_recovery()` = **t** on 10.0.2.11 and 10.0.2.12 (Step 4B)
- [ ] `psql -h 10.0.2.20` returns `SELECT 1` (Step 4C)
- [ ] `\dt` shows tables, or Fix E applied (Step 5)
- [ ] Browser loads `http://<APP_LB_EIP>` and login works (Step 5)

---

## Support information to collect before escalating

Copy and send these outputs:

```bash
# From each DB node
hostname
sudo tail -50 /var/log/siwapp-install.log
sudo systemctl status postgresql
sudo journalctl -u postgresql --no-pager -n 20

# From db-lb
sudo systemctl status haproxy
echo "show stat" | sudo socat stdio /var/run/haproxy/admin.sock | grep pg

# From laptop
terraform output app_lb_public_ip
cat $(ls -t /tmp/siwapp-health-*.log | head -1) | tail -40
```

---

*Document version: June 2026 — Siwapp-on-AWS v10/v11*
