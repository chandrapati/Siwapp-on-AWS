# Siwapp Invoice App — AWS Multi-Tier Deployment (v10)

![Visitors](https://visitor-badge.laobi.icu/badge?page_id=chandrapati.Siwapp-on-AWS&left_text=visitors)

Terraform package for deploying Siwapp (open-source invoicing app) on AWS across
a fully private multi-tier architecture with HAProxy load balancers, PostgreSQL
primary-replica replication, and an automated traffic generator.

# **Need the non-agent (no host agent) answer?** See [`docs/NON-AGENT-OPTIONS.md`](./docs/NON-AGENT-OPTIONS.md) ([HTML](./docs/NON-AGENT-OPTIONS.html)). This lab already publishes CSW-format VPC flow logs and application/tier tags for the AWS connector.

# **Flow logs missing in CSW or S3?** See [`docs/FLOW-LOGS-TROUBLESHOOTING.md`](./docs/FLOW-LOGS-TROUBLESHOOTING.md) and run `bash scripts/verify-flow-logs.sh`.

**Database trouble after deploy?** See the step-by-step guide in [`docs/DB-Troubleshooting-Guide.md`](./docs/DB-Troubleshooting-Guide.md) ([HTML](./docs/DB-Troubleshooting-Guide.html)). Install logs on DB nodes also print this link at the end of `/var/log/siwapp-install.log`.

---

## Architecture

```
Internet
    |
    v
[Elastic IP] --> [invoice-app-lb]  10.0.1.10  (public subnet, HAProxy)
                       |
          .------------+------------.
          v            v            v
     [app1]        [app2]        [app3]     (private subnet, Siwapp/Elixir)
     10.0.2.30     10.0.2.31     10.0.2.32
          |
          v
    [invoice-db-lb]  10.0.2.20  (HAProxy TCP 5432)
          |
    .-----+-----.
    v     v     v
  [db1] [db2] [db3]             (PostgreSQL primary + 2 replicas)
  .10   .11   .12

[invoice-client]  10.0.2.40     (traffic generator, private subnet)
```

All instances except app-lb are in the private subnet (no public IPs).
NAT Gateway provides outbound internet for package installs.

---

## What's New in This Build

- **Dual-scheme traffic generator.** The client EC2 now runs each cron tick over **both HTTP and HTTPS**, executing a full SIWAPP user journey per scheme: login (CSRF flow) → browse `/invoices`, `/invoices/new`, `/customers`, `/recurring_invoices`, `/series`, `/templates`, `/taxes` → POST a draft invoice. This gives CSW (AWS connector flow logs or host agents) both cleartext and TLS flow visibility from the same client, plus a richer ADM dependency graph and continuous DB write traffic. Script: [`scripts/siwapp_client_generate_traffic.sh`](./scripts/siwapp_client_generate_traffic.sh). **Cron schedule is configurable** via `traffic_cron_schedule` in `terraform.tfvars` or `SIWAPP_CRON_SCHEDULE` on the install script (default: every minute).
- **IPv6 auto-detect (graceful).** Set `auto_detect_ipv6 = true` in `terraform.tfvars` and your host's public IPv6 is added to the security group rules alongside your IPv4/32 (AWS SG natively splits `cidr_blocks` / `ipv6_cidr_blocks`). Detection is graceful: on v4-only networks the v6 lookup returns empty and is silently dropped — your `terraform plan` will never break because v6 wasn't reachable today. Manual CIDRs (v4 or v6) can still be appended via `allowed_cidrs`.

## Prerequisites

- Terraform >= 1.3
- AWS CLI configured (`aws configure`)
- Internet access (IPv4 auto-detected at plan/apply time)

---

## Quick Start

```bash
cd siwapp-app-aws-v10
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars` — set region and tags. IP detection is automatic:

```hcl
# IPv4 is auto-detected from checkip.amazonaws.com — no manual IP needed.
# Add extra CIDRs only if you need IPv6 or additional IPs:
#   allowed_cidrs = ["2601:646:abcd::1/128"]

aws_region = "us-east-1"
```

```bash
terraform init
terraform plan    # shows your detected IP in the plan output
terraform apply
terraform output  # shows detected_ipv4 and effective_cidrs
```

Deployment takes 25-35 minutes (Elixir compile on t3.medium is slow).

Your public IPv4 is fetched automatically each time you run `terraform plan`
or `terraform apply`. If you switch networks, just re-run — no file edits needed.

---

## Outputs

| Output | Description |
|--------|-------------|
| `app_lb_public_ip` | Public IP — open in browser |
| `siwapp_url_http` | `http://IP` |
| `siwapp_url_https` | `https://IP` (self-signed cert) |
| `ssh_app_lb` | SSH command for app-lb |
| `ssh_app1_via_app_lb` | SSH jump command for app1 |
| `ssh_client_via_app_lb` | SSH jump command for client |
| `ssh_db1_via_app_lb` | SSH jump command for db1 |
| `instance_private_ips` | All private IPs |
| `detected_ipv4` | Auto-detected public IPv4 (from checkip.amazonaws.com) |
| `effective_cidrs` | All CIDRs used in security groups (auto-detected + manual) |
| `vpc_id` | VPC ID for the CSW AWS connector wizard |
| `vpc_cidr` | CIDR to filter in CSW Investigate → Traffic (`10.0.0.0/16`) |
| `csw_connector_checklist` | Region, VPC ID, CIDR, S3 bucket to paste into the AWS connector |
| `flow_logs_s3_bucket` | S3 bucket name for VPC flow logs |
| `flow_logs_view_command` | CLI command to list flow log files |
| `key_pair_file` | Path to generated PEM key |

---

## Accessing the App

Browser: http://<app_lb_public_ip>

Default credentials:

| Role  | Email                 | Password     |
|-------|-----------------------|--------------|
| Admin | admin@example.com     | 123456       |
| Demo  | demo@example.com      | secretsecret |

Available routes:
- /invoices
- /invoices/new
- /customers
- /recurring_invoices
- /series
- /templates
- /taxes
- /settings

---

## SSH Access

All instances except app-lb are in the private subnet.
Use the app-lb as a jump host with SSH agent forwarding (-A).

```bash
# Load key into agent
ssh-add ./siwapp-key.pem
ssh-add -l

# Connect to app-lb with agent forwarding
ssh -A -i ./siwapp-key.pem ubuntu@<app_lb_public_ip>

# From inside app-lb, jump to private instances
ssh ubuntu@10.0.2.40   # client
ssh ubuntu@10.0.2.30   # app1
ssh ubuntu@10.0.2.10   # db1

# Or use Terraform jump commands directly from Mac
ssh -i siwapp-key.pem -J ubuntu@<EIP> ubuntu@10.0.2.40
```

NOTE: The key file is in the project directory. Use ./siwapp-key.pem
Do NOT use -o IdentitiesOnly=yes unless the key is in ~/.ssh/

AWS HAIRPIN NAT: Instances in the VPC cannot reach each other via the
public Elastic IP. Always use private IPs for internal communication.

---

## Traffic Generator

The invoice-client instance (`10.0.2.40`) runs an automated login probe on a
**configurable cron schedule** (default: **every minute**).

Each cron tick runs **two** full probes — **HTTP** and **HTTPS** — so CSW sees
both cleartext and TLS flows.

### Cron schedule (default: every minute)

| Setting | Where | Example |
|---------|--------|---------|
| **Terraform deploy** | `traffic_cron_schedule` in `terraform.tfvars` | `traffic_cron_schedule = "0 * * * *"` |
| **Install script** | env var or 2nd argument | `SIWAPP_CRON_SCHEDULE="0 * * * *" sudo -E bash ...` |
| **Running VM** | `crontab -e` as `ubuntu` on client | edit the schedule field only |

**Common schedules:**

| Goal | Cron expression |
|------|-----------------|
| Every minute (default) | `* * * * *` |
| Every 5 minutes | `*/5 * * * *` |
| Every 15 minutes | `*/15 * * * *` |
| Every hour (top of hour) | `0 * * * *` |
| Every hour at :30 | `30 * * * *` |

**Set at deploy time** in `terraform.tfvars`:

```hcl
traffic_cron_schedule = "0 * * * *"   # hourly instead of every minute
```

Then `terraform apply`. Replacing the client instance applies the new schedule
to fresh userdata.

**Change on a running client** (no Terraform):

```bash
# SSH to invoice-client (10.0.2.40)
ssh -A -i ./siwapp-key.pem -J ubuntu@<app_lb_public_ip> ubuntu@10.0.2.40

# Reinstall with new schedule (recommended — replaces tagged cron entry cleanly)
SIWAPP_CRON_SCHEDULE="0 * * * *" sudo -E bash /tmp/siwapp_client_generate_traffic.sh 10.0.1.10

# Or pass schedule as 2nd argument
sudo bash /tmp/siwapp_client_generate_traffic.sh 10.0.1.10 "*/5 * * * *"

# Or edit crontab directly
crontab -e
# Change only the first five fields, e.g.:
# 0 * * * * /usr/local/bin/login_probe.sh 10.0.1.10 >> /var/log/login_probe.log 2>&1
```

**One-off test** (does not wait for cron):

```bash
sudo /usr/local/bin/login_probe.sh 10.0.1.10
```

### What it does each run

1. GET /users/log_in        - fetches CSRF token
2. POST /users/log_in       - authenticates as demo@example.com
3. GET /invoices            - invoice list
4. GET /invoices/new        - new invoice form
5. GET /customers           - customer list
6. GET /recurring_invoices  - recurring invoices
7. GET /series              - invoice series
8. GET /templates           - invoice templates
9. GET /taxes               - tax settings
10. POST /invoices          - creates a draft invoice

### Verify it's working

Step 1 - SSH to client:
```bash
ssh-add ./siwapp-key.pem
ssh -A -i ./siwapp-key.pem ubuntu@<app_lb_public_ip>
ssh ubuntu@10.0.2.40
```

Step 2 - Check cron:
```bash
crontab -l
# Expected output:
# # LOGIN_PROBE_CRON
# * * * * * /usr/local/bin/login_probe.sh 10.0.1.10 >> /var/log/login_probe.log 2>&1
```

Step 3 - Watch live log:
```bash
tail -f /var/log/login_probe.log
```

Healthy output:
```
[2026-03-05 00:41:01] ===== Run started =====
[2026-03-05 00:41:01] GET /users/log_in
[2026-03-05 00:41:01] CSRF OK length=56
[2026-03-05 00:41:01] POST /users/log_in
[2026-03-05 00:41:02] Login status: 302
[2026-03-05 00:41:02] Login OK - browsing pages
[2026-03-05 00:41:02]   GET /invoices -> 200
[2026-03-05 00:41:03]   GET /invoices/new -> 200
[2026-03-05 00:41:04]   GET /customers -> 200
[2026-03-05 00:41:05]   GET /recurring_invoices -> 200
[2026-03-05 00:41:06]   GET /series -> 200
[2026-03-05 00:41:07]   GET /templates -> 200
[2026-03-05 00:41:08]   GET /taxes -> 200
[2026-03-05 00:41:09] POST new draft invoice
[2026-03-05 00:41:09]   POST /invoices -> 302
[2026-03-05 00:41:09] ===== Run finished =====
```

Step 4 - Cross-verify on app-lb:
```bash
# In a second terminal
ssh -A -i ./siwapp-key.pem ubuntu@<app_lb_public_ip>
sudo tail -f /var/log/haproxy.log | grep 10.0.2.40
# Client IP should appear every minute
```

### Manual install / reinstall

```bash
# On client instance — default every minute
sudo bash /tmp/siwapp_client_generate_traffic.sh 10.0.1.10

# Hourly
sudo bash /tmp/siwapp_client_generate_traffic.sh 10.0.1.10 "0 * * * *"

# Or via env var
SIWAPP_CRON_SCHEDULE="*/5 * * * *" sudo -E bash /tmp/siwapp_client_generate_traffic.sh 10.0.1.10

# IMPORTANT: Always use private IP 10.0.1.10, never the public EIP
# AWS hairpin NAT blocks intra-VPC public IP access (curl will hang)
```

---

## Monitoring

### Install log (all instances)
```bash
sudo tail -f /var/log/siwapp-install.log
```

### HAProxy backends - app tier
```bash
# On invoice-app-lb (10.0.1.10)
echo "show stat" | sudo socat stdio /var/run/haproxy/admin.sock | cut -d',' -f1,2,18 | column -t -s','
# Expected: app1/app2/app3 all UP
```

### HAProxy backends - db tier
```bash
# On invoice-db-lb (10.0.2.20)
echo "show stat" | sudo socat stdio /var/run/haproxy/admin.sock | cut -d',' -f1,2,18 | column -t -s','
# Expected: db1/db2/db3 all UP
```

### App nodes
```bash
# On any app node (10.0.2.30-32)
systemctl status siwapp
nc -z localhost 8080 && echo "App port OK"
```

### Database nodes
```bash
# On db1 (10.0.2.10) - primary
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"   # returns false

# On db2/db3 (replicas)
sudo -u postgres psql -c "SELECT pg_is_in_recovery();"   # returns true
```

### VPC Flow Logs (CSW connector)

Flow logs publish to a **private S3 bucket** as **plain text** with the
**Cisco Secure Workload AWS connector** field set (`version`, `pkt-srcaddr`,
`pkt-dstaddr`, `flow-direction`, `log-status`, etc.). `traffic_type = ALL`
captures ACCEPT and REJECT.

```bash
terraform output flow_logs_s3_bucket
terraform output flow_logs_view_command

# Verify CSW field header in latest gzip log
BUCKET=$(terraform output -raw flow_logs_s3_bucket)
KEY=$(aws s3 ls "s3://${BUCKET}/vpc-flow-logs/" --recursive | tail -1 | awk '{print $4}')
aws s3 cp "s3://${BUCKET}/${KEY}" - | gunzip -c | head -1
```

Configure the CSW AWS connector to ingest from this bucket (S3 destination only). Agentless walkthrough (inventory, flows, optional Security Group enforcement): [`docs/NON-AGENT-OPTIONS.md`](./docs/NON-AGENT-OPTIONS.md). Connector paste-values: `terraform output csw_connector_checklist`.

---

## Troubleshooting

### Database not coming up

Full customer runbook (log checks, tier verification, manual recovery):

- **Markdown:** [`docs/DB-Troubleshooting-Guide.md`](./docs/DB-Troubleshooting-Guide.md)
- **HTML:** [`docs/DB-Troubleshooting-Guide.html`](./docs/DB-Troubleshooting-Guide.html)

Quick start — check install log on the DB primary:

```bash
ssh -A -i ./siwapp-key.pem -J ubuntu@<app_lb_public_ip> ubuntu@10.0.2.10
sudo tail -100 /var/log/siwapp-install.log
```

Wait **30 minutes** after `terraform apply` before declaring failure. Elixir compile on app nodes takes 15–25 min.

### App not loading in browser

```bash
# 1. Check HAProxy on app-lb
systemctl status haproxy

# 2. Hit app nodes directly (bypass LB)
curl -sk -o /dev/null -w "HTTP %{http_code}\n" http://10.0.2.30:8080  # expects 302
curl -sk -o /dev/null -w "HTTP %{http_code}\n" http://10.0.2.31:8080
curl -sk -o /dev/null -w "HTTP %{http_code}\n" http://10.0.2.32:8080

# 3. Check install still running (Elixir compile = 15-25 min)
sudo tail -f /var/log/siwapp-install.log
```

### SSH: key not accessible warning

```bash
# WRONG - key is not in ~/.ssh/
ssh -i ~/.ssh/siwapp-key.pem ubuntu@...

# CORRECT - key is in project directory
ssh -i ./siwapp-key.pem ubuntu@...

# Or copy it permanently
cp siwapp-key.pem ~/.ssh/siwapp-key.pem && chmod 400 ~/.ssh/siwapp-key.pem
```

### Can't jump from app-lb to private instances

```bash
# WRONG - no agent forwarding, key not available inside app-lb
ssh -i ./siwapp-key.pem ubuntu@<EIP>

# CORRECT - load key into agent first, then use -A
ssh-add ./siwapp-key.pem
ssh -A -i ./siwapp-key.pem ubuntu@<EIP>
# Now from inside app-lb:
ssh ubuntu@10.0.2.40
```

### Traffic generator curl hangs

```bash
# Hanging means you're trying the public EIP from inside the VPC
# AWS hairpin NAT is not supported - use private IP only

# WRONG - hangs inside VPC
curl http://34.x.x.x/users/log_in

# CORRECT
curl http://10.0.1.10/users/log_in
```

### Traffic generator CSRF failure

```bash
# Test CSRF extraction manually on the client
curl -s http://10.0.1.10/users/log_in | grep -i 'csrf\|_token\|<input'
# Should show: <input name="_csrf_token" ... value="...">
```

### Duplicate cron entries

```bash
sudo crontab -r 2>/dev/null || true   # clear root
crontab -r 2>/dev/null || true        # clear ubuntu
sudo bash /tmp/siwapp_client_generate_traffic.sh 10.0.1.10
crontab -l  # verify exactly 1 entry
```

### user_data size error during terraform plan

```
Error: expected length of user_data to be in the range (0 - 16384)
```

This package uses base64gzip() instead of base64encode() to compress
user_data below the 16KB AWS limit. Ensure you're using v10.

---

## Destroy

```bash
terraform destroy
```

If destroy hangs on VPC (EIP/NAT ordering issue):
```bash
aws ec2 release-address --allocation-id <eip-alloc-id> --region <region>
terraform destroy
```

---

## Security Notes

- **Auto-detect IP**: IPv4 fetched from `checkip.amazonaws.com` at each plan/apply — always current, never stale
- **Dual-stack**: Security groups use `cidr_blocks` (IPv4) and `ipv6_cidr_blocks` (IPv6) — add IPv6 via `allowed_cidrs`
- **No open ranges**: `0.0.0.0/0` and `::/0` are blocked by validation
- **App-lb as bastion**: SSH to private instances via jump host
- **EBS volumes**: gp3, encrypted at rest by default
- **Flow logs**: Stored in a private S3 bucket with AES-256 encryption and lifecycle expiry
- **DB passwords**: Hardcoded in scripts (`StrongDBPassword`, `ReplsiwappPass123`) — suitable for demo/dev only
- **Self-signed SSL**: HAProxy and Nginx use self-signed certificates

---

## Changelog

### v13
- **Non-agent CSW follow-up** — [`docs/NON-AGENT-OPTIONS.md`](./docs/NON-AGENT-OPTIONS.md): AWS Cloud Connector without a host agent (inventory, VPC flow logs, optional Security Group enforcement), copy-paste customer reply, other agentless paths, licensing conversion
- EC2 (and VPC) tags for agentless labels: `Application=Siwapp`, `App=Invoice`, `Tier=Database|Application|LoadBalancer|Client`
- Terraform outputs `vpc_id`, `vpc_cidr`, `csw_connector_checklist`

### v12
- Added [`docs/DB-Troubleshooting-Guide.md`](./docs/DB-Troubleshooting-Guide.md) — customer runbook for PostgreSQL tier (log checks, verification, manual fixes)
- DB install logs now include troubleshooting commands and link to the guide
- **Configurable traffic generator cron** — `traffic_cron_schedule` Terraform variable (default every minute); `SIWAPP_CRON_SCHEDULE` env / 2nd CLI arg on install script; cron always installed for `ubuntu` user
- **CSW-compatible VPC flow logs** — custom `log_format` with `pkt-srcaddr`/`pkt-dstaddr`, plain-text S3 delivery, hourly partitions

### v11
- Auto-detect public IPv4 via `checkip.amazonaws.com` at plan/apply time (no manual IP updates)
- Added `auto_detect_ip` variable (default true) to control auto-detection
- Dual-stack: security groups accept both IPv4 and IPv6 CIDRs
- `allowed_cidrs` now optional — used for extra CIDRs (IPv6, second office, etc.)
- Added `detected_ipv4` and `effective_cidrs` outputs

### v10
- Fixed traffic generator routes: removed non-existent /reports, added
  /recurring_invoices, /series, /templates, /taxes (verified against live app)
- Fixed cron: runs as ubuntu user, clears stale root cron on reinstall
- Fixed log permissions: chmod 666 so ubuntu can write without sudo
- Fixed AWS hairpin NAT: client always uses private IP 10.0.1.10
- Added comprehensive verification, monitoring, and troubleshooting docs

### v9
- Fixed userdata-client.sh.tpl double-dollar escaping ($${app_lb_private_ip})
  causing "unbound variable" crash before traffic generator ran
- Fixed invoice-client.sh: removed hanging EIP reachability check
- Enhanced login probe: multi-pattern CSRF, --data-urlencode, multi-page browsing

### v8
- Fixed double-dollar escaping in userdata-client.sh.tpl

### v7
- Fixed EC2 user_data 16KB limit: base64encode -> base64gzip for all instances
- Fixed apt retry function recursion bug in all 9 embedded install scripts

### v6
- Fixed templatefile() wait variable conflict in all .tpl files
- Added NAT Gateway race condition fix
- Added VPC flow logs, health checks, SSH jump host SG rules
