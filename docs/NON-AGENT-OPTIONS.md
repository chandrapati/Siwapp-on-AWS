# Cisco Secure Workload — Non-Agent Options

**Repository:** [Siwapp-on-AWS](https://github.com/chandrapati/Siwapp-on-AWS)  
**Audience:** customer follow-up after a Secure Workload (CSW) lab or architecture session  
**HTML:** [NON-AGENT-OPTIONS.html](./NON-AGENT-OPTIONS.html)

> Community reference from Cisco Solutions Engineering — not an official Cisco product document. Authoritative pages: [Configure and Manage Connectors (SaaS 4.0)](https://www.cisco.com/c/en/us/td/docs/security/workload_security/secure_workload/user-guide/4_0/cisco-secure-workload-user-guide-saas-v40/m-connectors.html) and the [Compatibility Matrix](https://www.cisco.com/c/m/en_us/products/security/secure-workload-compatibility-matrix.html).

---

## Direct answer

**Yes — this AWS three-tier app can be inventoried, mapped, and (when you choose) segmented without installing a Secure Workload agent on any EC2 instance.**

Secure Workload’s **AWS Cloud Connector** talks to AWS APIs over HTTPS. There is **no ingest virtual appliance** and **no host software** on the VMs. This Terraform package already publishes **VPC flow logs to S3** in the field set the connector needs, and every instance carries **application / tier tags** the connector imports as labels.

The host agent remains available on the same policy engine when you want process, user, package/CVE, and host-firewall depth. Agent and agentless are one product, not two SKUs.

---

## Reply you can send

Copy, paste, and trim:

> Follow-up on non-agent options, as requested.
>
> For the AWS three-tier Siwapp environment we walked: **Cisco Secure Workload can do this without a host agent.** The AWS Cloud Connector (no virtual appliance) imports EC2 inventory and tags, ingests VPC flow logs from S3, and — when you turn on segmentation — programs **native AWS Security Groups** from the same label-based policy you would use with agents. The lab already emits CSW-format flow logs to a private S3 bucket; the remaining step is to point the connector at that VPC and bucket.
>
> What you get without an agent: workload inventory, L3/L4 conversations, Automatic Policy Discovery, simulate / would-block, and cloud-native enforcement at the ENI.
>
> What the optional host agent adds on the same console: process and user on the flow, installed packages and CVEs, host OS firewall enforcement, and forensics / MITRE. Use it where that depth is required; leave it off where a host agent is not an option.
>
> The same pattern exists outside this lab: Azure NSGs, GCP VPC firewalls, NetFlow/IPFIX and ERSPAN for devices that will never take an agent, Cisco Secure Firewall (NSEL + dynamic objects + CVE→IPS), F5 / NetScaler at the VIP, and ACI contracts. In-network zone / ring-fence coverage is available today on **Hypershield on the Nexus Smart Switch** (its own controller). Agentless Kubernetes (CNI policy from CSW, no node DaemonSet) and a CSW connector into the Smart Switch controller are **on the product roadmap**.
>
> Happy to run the AWS-connector walk on this lab next — inventory and flows first, Security Group enforcement only after the policy is reviewed.

---

## What you can do on this lab without an agent

| Capability | How | In this package |
|---|---|---|
| **Inventory + labels** | AWS connector **Gather Labels** — EC2 (and ENI) tags become `orchestrator_*` labels | **Yes.** Instances are tagged `Application=Siwapp`, `App=Invoice`, `Tier`, `Role`, `Environment`, `Name` |
| **Traffic visibility** | AWS connector **Flow Log Ingestion** — VPC-level logs from **S3 only** (not CloudWatch) | **Yes.** See [`FLOW-LOGS-TROUBLESHOOTING.md`](./FLOW-LOGS-TROUBLESHOOTING.md) |
| **Policy discovery (ADM)** | Flow summaries → application map and allow-list draft | **Yes**, once flows are in the tenant |
| **Simulate / would-block** | Analyze policy before it hits Security Groups | **Yes** |
| **Enforcement** | Connector **Segmentation** programs **native AWS Security Groups** (allow-list + workspace catch-all Deny) | **Available.** Leave it off until the workspace is reviewed. Enabling Segmentation **replaces** the VPC’s Security Groups; CSW backs them up and restores on disable |

This stack does **not** install a CSW agent. The traffic generator (`invoice-client`) is there so the connector has HTTP and HTTPS conversations to map.

### Connector settings for this VPC

| Field | Value |
|---|---|
| CSW UI | **Manage → Workloads → Connectors → AWS** |
| Capabilities to start | **Gather Labels** + **Flow Log Ingestion**. Leave **Segmentation** off |
| Region | `terraform output` / `aws_region` in `terraform.tfvars` |
| VPC CIDR | `10.0.0.0/16` (override: `vpc_cidr`) |
| VPC ID | `terraform output -raw vpc_id` |
| S3 bucket (name, not ARN) | `terraform output -raw flow_logs_s3_bucket` |
| Filter in **Investigate → Traffic** | `10.0.0.0/16` |

IAM: download the CloudFormation template from the connector wizard and deploy it in the same AWS account as the bucket. Role-based authentication (assume-role + External ID) is the preferred pattern.

Step-by-step wizard: [csw-aws-connector](https://github.com/chandrapati/csw-aws-connector). Official: [AWS Connector (SaaS 4.0)](https://www.cisco.com/c/en/us/td/docs/security/workload_security/secure_workload/user-guide/4_0/cisco-secure-workload-user-guide-saas-v40/m-connectors.html).

---

## Agent vs agentless — one policy engine

| Outcome | AWS connector (this lab) | Host agent (optional add) |
|---|---|---|
| See the workload in inventory | EC2 + tags | Agent registration + tags/labels |
| See conversations | VPC flow logs (L3/L4, ACCEPT + REJECT) | Host flow export, including process / user when the flow lives long enough |
| Discover allow-list (ADM) | From ingested flows | From ingested flows + richer context |
| Enforce | Native **Security Groups** on the ENI | Native OS firewall (Linux nftables / iptables, Windows WFP or WAF) |
| Packages, CVEs, open ports | Cloud inventory | Agent package and vuln inventory |
| Forensics / MITRE on the host | — | Forensics profile on the agent |
| Overlapping IPs (shared address space) | Address + cloud tags | Workload identity (labels + machine id) |

Use the connector where a host agent is not an option (managed service, locked OS, change-window). Add the agent on the same scopes when you want host-level evidence or host-firewall enforcement. Mixed mode in one tenant is expected.

**NVIDIA BlueField DPU** is the third placement: the CSW agent runs on the DPU’s ARM cores (DOCA / OVS), and the **guest OS stays untouched**. That is still an agent, just not in the VM. It is GA on CSW 4.0 and is a different product from Hypershield on the Smart Switch.

---

## Non-agent options outside this lab

Same Secure Workload policy intent; different enforcement and telemetry points.

### Cloud connectors (no virtual appliance)

| Cloud | Inventory | Flows | Enforcement |
|---|---|---|---|
| **AWS** (this lab) | EC2 / ENI tags | VPC flow logs → **S3** | Security Groups |
| **Azure** | VM tags | VNet flow logs | Network Security Groups |
| **GCP** | GCE labels | VPC flow logs | VPC firewall rules |

Guides: [AWS](https://github.com/chandrapati/csw-aws-connector) · [Azure](https://github.com/chandrapati/csw-azure-connector) · [GCP](https://github.com/chandrapati/csw-gcp-connector).

### Network and load-balancer connectors (ingest appliance)

| Connector | Visibility | Enforcement |
|---|---|---|
| **NetFlow v9 / IPFIX** | Switches, routers, and anything that exports NetFlow/IPFIX | Surrounding policy + fabric/firewall points below |
| **ERSPAN / SPAN** | Packet-mirror path for hosts and OT/IoT that will not run an agent | Surrounding policy |
| **Cisco Secure Firewall (NSEL)** | Firewall flow | Dynamic objects on FTD/FMC; **CVE → IPS virtual patch** is GA in CSW 4.0 |
| **F5 BIG-IP** | IPFIX + virtual-server inventory / `service_name` labels (LTM is enough to read) | AFM Network Firewall policy on the virtual server (**AFM licensed and provisioned**) |
| **Citrix NetScaler** | AppFlow / IPFIX + virtual-server labels | ACL on the VIP |

F5 visibility vs AFM: [csw-f5-integration](https://github.com/chandrapati/csw-f5-integration). NetFlow: [csw-netflow-integration](https://github.com/chandrapati/csw-netflow-integration). ERSPAN: [csw-erspan-integration](https://github.com/chandrapati/csw-erspan-integration). Secure Firewall: [CSW-Secure-Firewall-Integration-Guide](https://github.com/chandrapati/CSW-Secure-Firewall-Integration-Guide).

### Identity for machines that will not take an agent

Install the Windows agent on **Active Directory domain controllers** with **Report Users** enabled. That path maps IP → logged-on user for domain-joined machines, including hosts with no CSW agent of their own. Pair it with the **Identity Connector** for group catalog. Edge is not required for that design.

### In-network (Cisco portfolio — complementary)

| Point | What it does today | Relationship to CSW |
|---|---|---|
| **ACI** | EPG / contract enforcement on the leaf | CSW already renders the same intent to ACI |
| **Cisco Secure Firewall** | Segment-edge allow-list + threat services | CSW provisions dynamic objects and CVE→IPS |
| **Hypershield on Nexus Smart Switch (N9300)** | Line-rate L3/L4 zone / ring-fence in the fabric | **Separate product** with its **own on-prem controller**. Use it when the requirement is agentless coverage at the leaf. A CSW connector into that controller is **on the product roadmap** |

Live Protect is **GA on Nexus switches**. Live Protect for applications is a **Hypershield** product (beta in Cloud Control). Keep those two sentences separate.

---

## Kubernetes

| Today | Direction |
|---|---|
| Secure Workload coverage is the **DaemonSet on every node** | **Agentless Kubernetes** — Hubble / ADM / policy lifecycle, enforcement via **Cilium Network Policy** on Cilium/INK and **Kubernetes NetworkPolicy** on other CNIs, **without a host agent on the node** — is **on the product roadmap** |

This Siwapp package is **EC2**, not EKS. The AWS connector can discover EKS metadata when you enable Kubernetes on the VPC; private EKS needs a **Secure Connector** tunnel.

---

## Licensing (quoting conversion)

Confirm numbers on the **Cisco Offer Description / account-team quote**. This table is quoting conversion; it is not a public-datasheet line.

| Source | How it counts |
|---|---|
| Each **cloud VM** seen by the AWS/Azure/GCP connector | **1** workload license — same 1:1 as a software agent. Agentless AWS is an **operational** choice, not a cheaper SKU |
| Each **software agent** | **1** workload license |
| Each **Kubernetes node** (DaemonSet today) | **10** workload licenses (node, not pod) |
| Each **NetFlow / SPAN / ERSPAN / Secure Firewall NSEL connector instance** | **50** workload licenses **per connector instance** (not 50 unique IPs per license) |
| Each **F5 / NetScaler backend without an agent** | **1** workload license |
| **VDI** desktop hosts / instances | **10 = 1** workload license |
| ISE pxGrid / AnyConnect NVM **user session** | **1** **endpoint** license (`C1-TAAS-ENDPT-K9`) |

Public citations: [Platform Datasheet](https://www.cisco.com/c/en/us/products/collateral/data-center-analytics/tetration-analytics/cisco-secure-workload-dsv3a.html) (workload equivalents; cloud-connector workloads require licenses) and the [SEULA](https://www.cisco.com/c/dam/en_us/about/doing_business/legal/seula/cisco-secure-workload.pdf).

Cloud Protection Suite licenses can be **shared** across Secure Workload, Hypershield, and Isovalent. Sharing the pool is **not an entitlement to all three**.

---

## Suggested next session (this lab)

1. Confirm S3 has files: `bash scripts/verify-flow-logs.sh`.
2. Create the AWS connector: Gather Labels + Flow Log Ingestion; paste the bucket name from `terraform output -raw flow_logs_s3_bucket`.
3. Wait 10–15 minutes after new `.log.gz` objects land, then **Investigate → Traffic** filtered to `10.0.0.0/16`.
4. Confirm labels: `orchestrator_system/orch_type = AWS` and `orchestrator_Application = Siwapp` (tag keys become `orchestrator_<key>`).
5. Run Automatic Policy Discovery on the Siwapp scope. Keep enforcement off.
6. **Only if requested:** enable workspace enforcement, then enable Segmentation on the VPC. CSW replaces Security Groups; it also backs them up. Keep an independent SG export.

Do not enable Segmentation on a VPC whose workspace is still in visibility — that combination leaves the VPC allowing all traffic.

---

## Related

| Resource | Use |
|---|---|
| [`FLOW-LOGS-TROUBLESHOOTING.md`](./FLOW-LOGS-TROUBLESHOOTING.md) | S3 empty / CSW empty |
| [csw-aws-connector](https://github.com/chandrapati/csw-aws-connector) | Wizard, IAM, SG backup/restore |
| [CSW-Agent-Installation-Guide](https://github.com/chandrapati/CSW-Agent-Installation-Guide) | When you add host agents later |
| [CSW-Policy-Lifecycle](https://github.com/chandrapati/CSW-Policy-Lifecycle) | Discover → simulate → enforce |
| [Official connectors guide](https://www.cisco.com/c/en/us/td/docs/security/workload_security/secure_workload/user-guide/4_0/cisco-secure-workload-user-guide-saas-v40/m-connectors.html) | Product documentation |
