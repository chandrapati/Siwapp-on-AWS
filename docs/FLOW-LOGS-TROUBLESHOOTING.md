# VPC Flow Logs — Troubleshooting (Siwapp + Cisco Secure Workload)

Use this guide when **flow logs are missing in S3** or **S3 has logs but CSW shows no traffic**.

Siwapp creates VPC-level flow logs to a **private S3 bucket** with a **CSW-compliant plain-text format** (including `version`, `pkt-srcaddr`, `pkt-dstaddr`).

---

## Quick triage (2 minutes)

Run from the machine where you applied Terraform (AWS CLI configured):

```bash
cd <siwapp-repo>
terraform output flow_logs_s3_bucket
terraform output flow_logs_view_command
bash scripts/verify-flow-logs.sh
```

| Result | Meaning |
|--------|---------|
| S3 has `.log.gz` files under `vpc-flow-logs/AWSLogs/...` | AWS delivery is working → focus on **CSW connector** (§4) |
| S3 bucket empty after 15+ min | AWS delivery problem → §3 |
| S3 has files, CSW empty after 30+ min | Connector / IAM / format → §4–§5 |

---

## 1. Where to look (common confusion)

| You are checking… | Where | Typical delay |
|-------------------|-------|----------------|
| Raw flow log **files** | S3 → bucket from `terraform output flow_logs_s3_bucket` → prefix `vpc-flow-logs/` | **5–15 min** after first traffic |
| Flow **records in CSW** | **Investigate → Traffic** (filter VPC CIDR `10.0.0.0/16`) | **+10–15 min** after S3 files appear |
| Connector sync | **Manage → Workloads → Connectors → AWS** | Inventory can work while flows do not |

Deploying Siwapp **alone** does not connect CSW. You must configure the **AWS connector** and enable **Flow Log Ingestion** for the Siwapp VPC with the correct bucket name.

---

## 2. Expected S3 layout

Bucket name pattern:

```text
siwapp-vpc-flow-logs-<AWS_ACCOUNT_ID>-<environment>
```

Object path (hourly partitions enabled):

```text
vpc-flow-logs/AWSLogs/<account_id>/vpcflowlogs/<region>/YYYY/MM/DD/HH/<flow-log-id>_flow_log_<region>_<account>_YYYYMMDDHHmmZ_<hash>.log.gz
```

List recent files:

```bash
BUCKET=$(terraform output -raw flow_logs_s3_bucket)
aws s3 ls "s3://${BUCKET}/vpc-flow-logs/" --recursive | tail -20
```

Inspect one record (must include `pkt-srcaddr` and `pkt-dstaddr` in the header line):

```bash
KEY=$(aws s3 ls "s3://${BUCKET}/vpc-flow-logs/" --recursive | tail -1 | awk '{print $4}')
aws s3 cp "s3://${BUCKET}/${KEY}" - | gunzip | head -3
```

Expected first line (field names):

```text
version srcaddr dstaddr srcport dstport protocol packets bytes start end action tcp-flags interface-id log-status flow-direction pkt-srcaddr pkt-dstaddr
```

---

## 3. No files in S3

### 3.1 Confirm the flow log resource exists

```bash
VPC_ID=$(terraform output -json 2>/dev/null | python3 -c "import json,sys; print('')" 2>/dev/null || true)
# Or from AWS Console: VPC → Your VPCs → siwapp VPC → Flow logs tab

aws ec2 describe-flow-logs \
  --filter "Name=resource-type,Values=VPC" \
  --query 'FlowLogs[?LogDestinationType==`s3`].[FlowLogId,FlowLogStatus,LogDestination,LogFormat]' \
  --output table
```

- **FlowLogStatus** must be `ACTIVE` (not `ERROR`).
- **LogDestination** should end with `.../vpc-flow-logs/`.

If status is `ERROR`, open the flow log in the EC2 console for the delivery error message (often bucket policy / ACL).

### 3.2 Generate traffic

Flow logs only record **actual IP traffic**. Siwapp installs a cron traffic generator on the **client** instance (`10.0.2.40`).

```bash
# SSH via app LB (from terraform output ssh_client_via_app_lb)
tail -20 /var/log/login_probe.log
crontab -l -u ubuntu    # should show siwapp_client_generate_traffic.sh
```

If the app or DB failed to install, fix that first ([DB troubleshooting](./DB-Troubleshooting-Guide.md)), then re-run traffic manually:

```bash
sudo -u ubuntu /usr/local/bin/siwapp_client_generate_traffic.sh http://10.0.1.10
```

Wait **10–15 minutes**, then re-check S3.

### 3.3 Re-apply after repo updates

If you deployed **before** the CSW format fix (commit `8d1697e` or later), update the repo and re-apply:

```bash
git pull
terraform apply
```

This updates `log_format`, `destination_options` (plain-text), and `max_aggregation_interval`.

---

## 4. S3 has files but CSW shows no flows

### 4.1 AWS connector checklist

1. **Manage → Workloads → Connectors → AWS** — connector exists and last sync is recent.
2. Select the **Siwapp VPC** (CIDR `10.0.0.0/16`).
3. Enable **Gather Labels / Inventory** (required).
4. Enable **Flow Log Ingestion**.
5. Enter the **exact S3 bucket name** (not ARN):

   ```bash
   terraform output -raw flow_logs_s3_bucket
   ```

6. **Region** on the connector must match the VPC region (`terraform output` / `aws_region` in tfvars).
7. Click **Test and Apply**.

### 4.2 IAM (connector role)

The CloudFormation template from CSW must allow the connector role to read the bucket:

- `s3:ListBucket` on `arn:aws:s3:::siwapp-vpc-flow-logs-*`
- `s3:GetObject` on `arn:aws:s3:::siwapp-vpc-flow-logs-*/*`

Flow logs and connector role must be in the **same AWS account** (cross-account S3 ingest is not supported).

### 4.3 Timing and UI filters

- Allow **10–15 minutes** after new `.log.gz` files land in S3.
- In **Investigate → Traffic**, filter by Siwapp private IPs (e.g. `10.0.2.30` ↔ `10.0.2.20`) or CIDR `10.0.0.0/16`.
- Do not use CloudWatch as the source — CSW ingests **S3 only**.

### 4.4 Wrong bucket or old stack

If multiple environments exist, confirm the bucket matches **this** deployment:

```bash
terraform output flow_logs_s3_arn
```

---

## 5. Format / ingestion failures

CSW requires these fields in the log format: `version`, `srcaddr`, `dstaddr`, ports, `protocol`, `packets`, `bytes`, `start`, `end`, `action`, `tcp-flags`, `interface-id`, `log-status`, `flow-direction`, **`pkt-srcaddr`**, **`pkt-dstaddr`**.

Siwapp (current `main`) sets:

```hcl
log_format = "${version} ${srcaddr} ... ${pkt-srcaddr} ${pkt-dstaddr}"
destination_options { file_format = "plain-text" }
traffic_type = "ALL"
```

If the S3 sample in §2 is missing `pkt-srcaddr` / `pkt-dstaddr` in the header, pull latest Terraform and `terraform apply`.

---

## 6. Information to send support / SE

```bash
bash scripts/verify-flow-logs.sh --json > flow-logs-diagnostic.json
```

Include:

- `terraform output flow_logs_s3_bucket`
- Whether files exist in S3 (yes/no + approximate count)
- CSW connector screenshot: VPC + Flow Log Ingestion enabled + bucket name
- Approximate deploy time and when you last generated traffic

---

## Related docs

- [Non-agent options](./NON-AGENT-OPTIONS.md) — AWS connector without a host agent; copy-paste customer follow-up
- [CSW AWS Connector Guide](https://github.com/chandrapati/csw-aws-connector) — connector setup and flow log requirements
- [DB Troubleshooting](./DB-Troubleshooting-Guide.md) — if app/client traffic generator never started
