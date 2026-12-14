# Contain December 2026 IIS flaws with Secure Workload

Field runbook for this Siwapp-on-AWS Cursor workspace. Not an official Cisco document and not an attestation.

Paste the prompts in **section 10** into a chat in this repo. They are written for the CSW tenant this workspace is pointed at (`csw-mcp` and/or `csw-api`). Read-only first. Do not publish policy or enable enforcement unless a later message says `approve medium` or `approve high`.

This Terraform lab is **Ubuntu + Elixir Siwapp + HAProxy + PostgreSQL**. It has no IIS. An empty IIS search against the Siwapp VPC is expected. Prompt 1 still runs the same discover-then-segment pattern on the Siwapp tiers so you can rehearse the workflow. Prompts 2 onward hunt Windows IIS / .NET on whatever cluster this workspace can see (a shared demo tenant may have Windows; this VPC will not).

Installing both Microsoft updates and rebooting is the complete fix. Segmentation reduces who can open a connection. It does not patch `System.Web.dll` or `iisutil.dll`, and it does not stop an HTTP request that still arrives through an allowed front door.

---

## 1. The two KEV flaws (plus the same-week HTTP.sys issue)

On 8–10 December 2026 Microsoft disclosed two separate, actively exploited IIS flaws. Each ships in a **different update**. Installing only the Windows cumulative update leaves NemesIIS open. Installing only the .NET Framework update leaves CVE-2026-105519 open. You need both, then a **full reboot**. Recycling app pools or restarting IIS leaves the vulnerable DLLs loaded. CISA added both to KEV (142748 on 9 Dec, due 12 Dec; 105519 on 10 Dec, due 13 Dec 2026). Those deadlines have already passed. Both KEV entries are flagged **Forensic triage required per BOD 26-04: Yes**, so federal and FCEB operators owe a triage step, not only a patch. NemesIIS is marked known to be used in ransomware campaigns.

| Flaw | CVE | Severity | Where it lives | Fixed by |
|---|---|---|---|---|
| NemesIIS — unauthenticated RCE in ASP.NET dynamic compilation | CVE-2026-142748 | CVSS 9.8 | .NET Framework 3.5, 4.6.2–4.8.1 on IIS. Default IIS with no custom app is in scope. ASP.NET Core / .NET 5+ are out of scope. | 8 Dec 2026 **.NET Framework** security update |
| IIS path-equivalence — unauthenticated bypass of Forms-auth / URL-authorization, DoS, RCE in the worst case | CVE-2026-105519 | CVSS 8.1 | `iisutil.dll` URL canonicalization after cookieless-token rewrite. Unpatched IIS on Server 2016–2025 / Win 10/11, plus IIS Express. | 10 Dec 2026 **Windows out-of-band** cumulative (KB5143578–KB5143588) |
| IIS2Bleed — HTTP.sys over-read / crash (related same week, not the uploaded guide’s KEV pair) | CVE-2026-145705 | CVSS 7.5 | HTTP.sys HTTP/2 and HTTP/3 | Included in the 8 Dec Windows CU. The 10 Dec OOB is cumulative for the Windows side and still does **not** include the .NET fix. |

IIS2Bleed is not in KEV, and Microsoft rates it Important, Exploitation Less Likely. It still matters here for one reason: CERT-EU reports that on IIS with HTTP/2 or HTTP/3 enabled the over-read can leak `web.config`, and an explicit `machineKey` in that file gives code execution as the application pool identity. Auto-generated keys are not exposed. That is a second route to the same machine-key problem the NemesIIS hunt is already chasing, so fold it into the same rotation decision.

**Windows Server 2012 / 2012 R2** have no Microsoft NemesIIS fix (ESU ended Oct 2026). Isolate or retire. CSW agents on those OS versions still enforce.

Cisco Talos is tracking NemesIIS exploitation (webshells, GodPotato, Mimikatz, coin miners, machineKey theft, ARTEX). Huntress counted 3,374+ affected servers across ~3,051 organizations by 11 Dec 2026. That count is not a CSW inventory number.

Sources: [CISA alert](https://www.cisa.gov/news-events/alerts/2026/12/10/critical-vulnerabilities-impacting-aspnet-and-net-framework-require-immediate-patching), [CISA KEV catalog](https://www.cisa.gov/known-exploited-vulnerabilities-catalog), [Microsoft security blog](https://www.microsoft.com/en-us/security/blog/2026/12/11/critical-asp-net-iis-vulnerabilities-exploitation-mitigation-microsoft-defender-guidance/), [Microsoft OOB guidance](https://www.microsoft.com/en-us/msrc/blog/2026/12/customer-guidance-for-the-out-of-band-iis-security-update-cve-2026-105519), [MSRC CVE-2026-105519](https://msrc.microsoft.com/update-guide/vulnerability/CVE-2026-105519), [Talos NemesIIS / IIS2Bleed](https://blog.talosintelligence.com/cve-2026-142748-nemesiis-exploitation/), [Talos rule pack 2026-12-09](https://snort.org/advisories/talos-rules-2026-12-09).

---

## 2. What Secure Workload changes, and what it leaves in place

Same discover-then-segment pattern as [csw-php-workloads](https://github.com/chandrapati/csw-php-workloads) and [csw-java-workloads](https://github.com/chandrapati/csw-java-workloads).

| Layer | Control | Limit |
|---|---|---|
| CSW inventory | Package + CVE filters for IIS / .NET Framework / `w3wp.exe`. One filter is the provider of one policy. Matching hosts join; patched hosts leave after the feed refreshes. | CVE DBs refresh every 24h. Empty CVE list is “not mapped today,” not “safe.” Windows role/feature package **version can be 0 or 8**. |
| CSW segmentation | Allow-list: approved edge → IIS 80/443; IIS → its DB; jump/WSUS → management. Deny everyone else. Lab catch-all Deny last. Windows enforcement is WFP or WAF, L3/L4. | An allowed front door can still deliver the exploit HTTP. CSW does not parse Unicode quotes or cookieless tokens in the path. A URL Rewrite deny rule is not a boundary for these flaws. |
| CSW forensics | RECORD CRITICAL when `w3wp.exe` starts `cmd.exe` / `powershell.exe` / `vbc.exe` / `csc.exe` / `whoami.exe` / `HOSTNAME.EXE`. Stream to Splunk over syslog or Kafka. | Not a CVE detector. Does not stop the child process. Needs Forensics on the agent config intent. |
| Secure Firewall | Talos SIDs on the remaining HTTP path. CSW 4.0 CVE→IPS can publish to FMC when the ids are in the tenant feed. | Confirm SIDs enabled on FMC. Not a host patch. **Published SIDs cover NemesIIS only — no Talos SID for CVE-2026-105519** (section 7). |
| Microsoft | Both KBs, then a full reboot. Rotate ASP.NET machine keys **after** the hunt on internet-facing IIS. | 2012 / 2012 R2: no NemesIIS KB. Rebuild if you already found a webshell. |

Do not claim Live Protect for applications, Hypershield Smart Switch, or CSW L7 URL inspection as the IIS fix.

---

## 3. Education click path (credit these people)

**Tim Roth** (YouTube: [Timothy Roth](https://www.youtube.com/@TimothyRoth)):

- [Discover and Segment PHP servers](https://youtu.be/OSnb8eNuJHE) — Scopes and inventory → package attribute → host Packages tab → Flows for exposure → global policy: allow that package to the approved environment on the app port, then deny the rest.
- [Discover and Segment Vulnerabilities](https://youtu.be/AMrtjekxHto) — Talos CVE ids → Vulnerabilities dashboard → filter populated with CVE identifiers (object group) → allow application ports → deny everywhere else → patched hosts fall out of the object.

For this event, substitute IIS / `.NET Framework` / `w3wp.exe` for PHP, and plug **CVE-2026-142748** and **CVE-2026-105519**.

**Jason Maynard**, [Canadian Bacon Workload Demo Series](https://community.cisco.com/t5/network-security/canadian-bacon-cybersecurity-series-workload-demo-series/td-p/5370451):

| This runbook’s step | Clip |
|---|---|
| Agent Package / Process / Forensics switches | [Agent Configuration Profile](https://youtu.be/4mFriUr4WHk) |
| Saved inventory searches used in policy | [Inventory Filters](https://youtu.be/fJd6V15UiZM) |
| CVE filter; patched hosts leave | [Vulnerabilities and Risk Reduction](https://youtu.be/l7LwZHXBYUA) |
| Dashboard, 24h NIST/Microsoft feed, virtual patching rules | [Vulnerabilities Dashboard](https://youtu.be/29-S5hl4g7M) |
| Can’t patch yet, still reduce risk | [Log4J Risk Reduction](https://youtu.be/FTXsWtFUJZM) |
| Jump-host only (use RDP/WinRM/IIS Manager, not SSH) | [SSH Risk Reduction](https://youtu.be/RV7To1MF6Es) |
| MITRE ATT&CK forensic events | [Forensics](https://youtu.be/ZPBcj4e6M34) |
| Malicious IPv4, exposure | [Flow Analysis](https://youtu.be/Tuw06kPjeyQ) |
| Blast radius if a host is already in | [Global Visualization](https://youtu.be/KRbnrk0ge_Q) |

---

## 4. Click-by-click in the CSW UI (lab first)

Do not enable enforce on a production workspace from this page.

### 0. Agent switches

1. **Manage > Agents > Agent Config**.
2. Open (or clone) the profile for Windows IIS hosts.
3. Enable **Package Visibility**, **Process Visibility**, and **Forensics**. Leave enforcement off on production until step 6.
4. Bind that profile with an intent to the Windows web-tier scope.
5. Wait for check-in. Confirm one known IIS host has a **Packages** tab with rows. If that tab is empty, stop.

### 1. Copy the exact package string

1. **Organize > Scopes and Inventory**. Filter `os contains windows` (or a hostname you already know runs IIS).
2. Open the workload → **Packages**. Search `IIS`, `.NET`, `ASP.NET`.
3. Copy the exact `name#version`. Treat the IIS role as **presence** (version can be wrong). `.NET Framework` is the documented package for NemesIIS.

### 2. Plug the CVE ids

1. **Investigate > Vulnerabilities**. Scope = the Windows estate. CVSS or Cisco Security Risk Score.
2. Search `CVE-2026-142748` and `CVE-2026-105519`.
3. Workloads tab and Packages tab. Download CSV for the patch list.
4. If either id is missing, keep the package filter. Feed refresh is every 24 hours from NIST, Microsoft, Oracle, and Cisco Vulnerability Management.

### 3. Create inventory filters

**Organize > Inventory Filters > Create Inventory Filter.** Leave **Restrict query to ownership scope** unchecked if IIS sits in more than one scope.

| Filter name | UI query |
|---|---|
| `IIS-NemesIIS-CVE` | `CVE = CVE-2026-142748` |
| `IIS-PathEq-CVE` | `CVE = CVE-2026-105519` |
| `IIS-DotNet-Pkg` | `Package Info = <exact .NET Framework name#version from step 1>` |
| `IIS-Role-Pkg` | `Package Info contains IIS` |
| `IIS-Web` | OR of the four above |
| `IIS-Internet-Facing` | `IIS-Web` AND your DMZ/edge label, or hosts with internet clients on 80/443 |
| `IIS-2012` | `IIS-Web AND os_version contains 2012` |
| `Approved-Edge` | WAF / reverse proxy / load balancer |
| `App-DB` | That application’s database only |
| `Admin-Jump` | Jump host only |
| `WSUS-SCCM` | Patch source |
| `AD-DCs` | Domain controllers |
| `DNS-NTP` | Resolvers and time |
| `Malicious-IPv4` | Built-in **Malicious inventories**. Do not recreate. |

`IIS-Web` member count is the list you hand to the patch team.

Inventory search on the Acme lab (22 Oct 2026) had **no package field** in OpenAPI dimensions. Create Package Info filters in the **UI**. Then use the filter ids in policy. Do not invent an OpenAPI field name for Package Info.

### 4. Exposure

**Investigate > Traffic** / Flow Search, provider = `IIS-Web`. Internet / unknown clients on TCP 80/443 = contain first. Note extra listen ports (8080, 8443, 8172, Exchange, SharePoint, WSUS, RD Web, Citrix) and where IIS talks next (SQL 1433, LDAP, SMB).

### 5–6. Lab workspace, sample policies, analyze, lab-enforce

**Defend > Segmentation**. Workspace e.g. `lab-iis-nemesiis` on a **lab** scope. Primary. Enforcement **off**. Add Absolute A1–A5, then application P1–P6 (section 5). Policy Analysis, then quick analysis 5-tuples. Two change-control approvals: **Publish**, then **Enable enforcement**. Do not bundle them. After catch-all Deny, confirm agent `last_config_fetch_at` still moves.

### 7. Forensics

Clause in section 6. RECORD, CRITICAL. Profile + intent. Forensics on in the agent config from step 0. Zero profile tiles means nobody is watched. Stream to Splunk.

### 8. Virtual-patch the HTTP you still allow

FMC: enable SIDs in section 7 on the path from Approved-Edge to IIS. If Investigate > Vulnerabilities offers virtual patching rules for these CVE ids, publish them to FMC. If the ids are not mapped yet, the SID enable is the control.

**Those SIDs cover NemesIIS (CVE-2026-142748) only.** Enabling them leaves CVE-2026-105519 without IPS coverage on the same path. For 105519, apply the WAF rules in Microsoft's OOB guidance as the temporary compensating control, and run the request-path hunt in section 9. CISA states plainly that WAF rules do not replace patching.

### 9. Hunt before you call the host clean

Two hunts, because the two CVEs leave different evidence. Host-side telemetry finds NemesIIS. It will not find CVE-2026-105519.

**NemesIIS (host side, where CSW helps).** Unexpected IIS egress. `w3wp.exe` children, especially `vbc.exe`. `App_Web_*.dll` loads. Escaped-flow report after enforce.

**CVE-2026-105519 (request path, where CSW does not reach).** This one shows up in the request, not the process tree, so send someone to the IIS, WAF, reverse-proxy and SIEM logs. Microsoft's key investigation step is cookieless `(X(` markers, traversal sequences such as `/..?` and `%2e%2e`, and `WebResource.axd` appearing with unexpected access to protected pages, IIS errors or worker crashes. CISA adds HTTPERR logs and URL paths carrying encoded quotation marks, Unicode punctuation variants, or line separators. A host can pass every CSW check on this page while this sits in the IIS logs.

Isolate and rebuild if you find a shell. Do not only patch.

### 10. Patch, reboot, confirm, lift

Both KBs, full reboot. Host PowerShell in section 8. **On internet-facing or otherwise exposed IIS, rotate ASP.NET machine keys after the hunt, then restart IIS or the host.** Patching does not evict an attacker who already took the keys, and if you found a webshell or a `w3wp` child, Talos says rebuild rather than rotate. Wait for package/CVE refresh (up to 24h). Host leaves both CVE filters. Then lift P5/P6 / catch-all in a change window. Keep A1/A2 if that is standing policy. `IIS-2012` never leaves via a KB.

---

## 5. Sample policies (not applied to a cluster)

Protocol **6** = TCP, **17** = UDP. Port is a closed range `[low, high]`. Replace 80/443/1433 with Flow Search. JSON copy: [examples/iis-sample-policies.json](examples/iis-sample-policies.json).

### Absolute (rank first)

| Rank | Name | Action | Consumer → Provider | L4 |
|---|---|---|---|---|
| A1 | `abs-deny-malicious-to-iis` | DENY | Malicious-IPv4 → IIS-Web | TCP 80, 443 |
| A2 | `abs-deny-iis-to-malicious` | DENY | IIS-Web → Malicious-IPv4 | TCP/UDP 1–65535 |
| A3 | `abs-allow-jump-mgmt-to-iis` | ALLOW | Admin-Jump → IIS-Web | TCP 3389, 5985–5986, 8172 (only ports you still need) |
| A4 | `abs-allow-wsus-to-iis` | ALLOW | WSUS-SCCM → IIS-Web | TCP 8530–8531, 445 |
| A5 | `abs-isolate-2012` | DENY | rest of scope → IIS-2012 | TCP 80, 443, 3389, 5985–5986. Keep A3/A4 above it. |

### Application (Tim Roth allow, then deny the rest)

| Rank | Name | Action | Consumer → Provider | L4 |
|---|---|---|---|---|
| P1 | `allow-edge-to-iis-http` | ALLOW | Approved-Edge → IIS-Web | TCP 80, 443 |
| P2 | `allow-iis-to-app-db` | ALLOW | IIS-Web → App-DB | TCP 1433 (or 3306 / 5432) |
| P3 | `allow-iis-to-ad` | ALLOW | IIS-Web → AD-DCs | TCP 88, 135, 389, 445, 636, 3268–3269 |
| P4 | `allow-iis-to-dns-ntp` | ALLOW | IIS-Web → DNS-NTP | UDP/TCP 53, UDP 123 |
| P5 | `deny-other-to-iis-web` | DENY | rest of scope → IIS-Web | TCP 80, 443 |
| P6 | `deny-iis-east-west` | DENY | IIS-Web → rest of scope | TCP 80, 443, 445, 1433, 3389, 5985–5986 |

P3/P4 must exist before catch-all Deny on domain-joined Windows. Catch-all Deny only in lab, after Policy Analysis is clean.

### Quick analysis 5-tuples

| Expect | Src | Dst | Port / proto | Rule |
|---|---|---|---|---|
| ALLOW | Approved-Edge IP | IIS IP | 443 / TCP | P1 |
| DENY | Random workstation | IIS IP | 443 / TCP | P5 |
| ALLOW | IIS IP | App-DB IP | 1433 / TCP | P2 |
| DENY | IIS IP | an IP in Malicious-IPv4 | 80 / TCP | A2 |

### Siwapp analog (this VPC, dry run)

Map the same ranks onto the invoice app so Prompt 1 has real consumers/providers. This is **not** an IIS policy.

| Sample name | Siwapp stand-in | IPs / ports in this package |
|---|---|---|
| Approved-Edge | `invoice-app-lb` (HAProxy) | 10.0.1.10 TCP 80, 443 |
| Web tier | `app1` `app2` `app3` | 10.0.2.30–32 TCP 8080 |
| App-DB | `invoice-db-lb` (then db1–db3) | 10.0.2.20 / .10–.12 TCP 5432 |
| Admin-Jump | SSH via app-lb | TCP 22 |
| Approved client | `invoice-client` traffic generator | 10.0.2.40 → 10.0.1.10 :80/:443 |
| Scope CIDR | VPC | 10.0.0.0/16 |

Allow: client + your laptop CIDR → app-lb 80/443; app-lb → app :8080; app → db-lb :5432; jump → SSH. Deny: other clients to 80/443/8080/5432. Catch-all Deny only after those allows exist, and only in a lab workspace. Confirm the CSW agent still checks in. Flow-log connector notes: [FLOW-LOGS-TROUBLESHOOTING.md](FLOW-LOGS-TROUBLESHOOTING.md).

---

## 6. Forensic starting clause

Confirm the field names in Forensic Config before you copy this. It was not captured from a live screenshot on 14 Dec 2026. RECORD, CRITICAL, Source: Not Login.

```text
Process Info - ParentExecPath contains w3wp.exe
AND (
  Process Info - ExecPath contains cmd.exe
  OR Process Info - ExecPath contains powershell.exe
  OR Process Info - ExecPath contains vbc.exe
  OR Process Info - ExecPath contains csc.exe
  OR Process Info - ExecPath contains whoami.exe
  OR Process Info - ExecPath contains HOSTNAME.EXE
)
AND Source - Not Login
```

Talos hunt list: unexpected `w3wp.exe` children, particularly `vbc.exe`, `cmd.exe`, `whoami.exe`, `HOSTNAME.EXE`. Microsoft Defender: `Exploit:Win32/IISMemLeak.BT` for CVE-2026-105519. Misses a payload that never leaves `w3wp.exe`. Can fire on a rare legitimate helper.

---

## 7. Talos Snort SIDs (remaining HTTP path)

**These SIDs are NemesIIS coverage.** Talos published them for CVE-2026-142748 in the 2026-12-09 rule pack, ENABLED. Read the coverage boundary before you treat this as a virtual patch for both KEV ids.

| Engine | SID | Message | CVE on the rule doc |
|---|---|---|---|
| Snort 2 | 1:67593 | SERVER-WEBAPP Microsoft IIS ASP.NET long-path directory traversal attempt | CVE-2026-142748 |
| Snort 2 | 1:67594 | SERVER-WEBAPP Microsoft IIS ASP.NET cookieless URL rewrite attempt | CVE-2026-142748 |
| Snort 2 | 1:67595 | SERVER-WEBAPP Microsoft IIS ASP.NET filename code injection attempt | CVE-2026-142748 |
| Snort 3 | 1:301786, 1:301787, 1:67593, 1:67594 | Same NemesIIS family | CVE-2026-142748 |
| Snort 3 | 1:301788 | IIS2Bleed | CVE-2026-145705 |

**No Talos SID is published for CVE-2026-105519 in the 9–10 Dec advisories.** The rule docs for [1:67593](https://snort.org/rule_docs/1-67593), [1:67594](https://snort.org/rule_docs/1-67594) and [1:67595](https://snort.org/rule_docs/1-67595) each list CVE-2026-142748 only, and the Talos coverage section groups them under NemesIIS. SID 67594 is named "cookieless URL rewrite attempt" and cookieless markers are also the 105519 request shape, so partial incidental coverage is plausible — treat that as unconfirmed until Talos says so, and do not report 105519 as virtually patched on the strength of it.

For CVE-2026-105519 the compensating control is the WAF rule set in Microsoft's OOB guidance plus the request-path hunt in section 9. Patch and reboot remain the only fix.

---

## 8. Host checks after both updates and a reboot

Example: Windows Server 2022. Swap KB/build for the OS from the Microsoft tables.

```powershell
(Get-Item "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\System.Web.dll").VersionInfo.FileVersion
# want 4.8.4813.0+ (.NET 4.8) or 4.8.9366.0+ (.NET 4.8.1)

Get-HotFix -Id KB5143584
[System.Environment]::OSVersion.Version   # 20348.6019+

(Get-CimInstance Win32_OperatingSystem).LastBootUpTime
```

Also check 32-bit `Framework\v4.0.30319` and `v2.0.50727` if those app pools exist. CISA: rotate ASP.NET machine keys on internet-facing IIS **after** the hunt, then restart. Talos: if you found a webshell or `w3wp` child, rebuild; key rotation is not enough.

---

## 9. What good looks like

| Check | Pass |
|---|---|
| `IIS-Web` member count matches the patch list | Filter is the inventory |
| Quick analysis: unapproved client → IIS:443 = DENY | Containment is the published policy |
| Quick analysis: Approved-Edge → IIS:443 = ALLOW | App still works |
| Agent `last_config_fetch_at` still moving after catch-all Deny | You did not cut CSW off |
| Forensic profile tiles > 0 and Forensics on the intent | Tripwire is watching |
| FMC SIDs 67593–67595 enabled on the remaining HTTP path | Virtual patch on the allowed front door |
| After reboot, both CVE filters empty for that host | Remediated |

---

## 10. Prompts to paste in this Siwapp Cursor workspace

Open a new agent chat **in `chandrapati/Siwapp-on-AWS`**. Paste **one prompt at a time**. Wait for the table before the next. Do not skip Prompt 0.

Rules that apply to every prompt unless a later message contains the exact phrase `approve medium <id>` or `approve high <id>`:

- Read-only. No POST/PUT/DELETE to CSW. No `publish`. No `enable_enforce`. No Terraform apply/destroy.
- Prefer `csw-mcp` tools (`list_sensors`, `find_workloads_by_package`, `get_workload_packages`, `get_workload_cves`, `search_flows`, `list_workspaces`, `quick_analysis` if present). If MCP is missing, use the `csw-api` skill HMAC client (`$HOME/.cursor/skills/csw-api/scripts/csw_api.py`).
- Never invent an OpenAPI field for `Package Info`. Per-workload packages are `GET /openapi/v1/workload/{uuid}/packages`.
- Empty IIS on this VPC is a valid result. Say so. Do not invent hosts.
- No customer names, no real secrets in git. Save JSON under `/tmp` or a gitignored folder, not in this repo.
- Credit Tim Roth for the package/CVE discover-then-segment click path. Do not attribute live tenant numbers to his videos.

### Prompt 0 — Preflight (always first)

```text
Read docs/CSW-IIS-NemesIIS-Runbook.md in this repo (sections 1–2 and 10).

Preflight the CSW connection this Siwapp workspace uses.

1. Say whether csw-mcp is connected. If not, check CSW_API_URL / CSW_API_KEY / CSW_API_SECRET (print SET/NOT SET only, never the secret).
2. list_sensors (or GET /openapi/v1/sensors). Table: hostname, IP, platform, agent_type, enable_package_visibility, enable_process_visibility, forensics if present, last check-in, enforcement_status. Count Windows vs Linux.
3. list_scopes and list_workspaces. Note which workspace is primary / enforcement_enabled.
4. Identify Siwapp lab hosts if present (invoice-app-lb 10.0.1.10, app 10.0.2.30–32, db 10.0.2.10–12, db-lb 10.0.2.20, client 10.0.2.40).
5. Do not create filters or policies.

Return: connection status, agent counts by OS, whether Package Visibility is on for Windows, whether any Siwapp IPs have agents. Stop.
```

### Prompt 1 — Dry-run the same pattern on Siwapp (this VPC)

```text
Read docs/CSW-IIS-NemesIIS-Runbook.md section 5 “Siwapp analog”.

This Terraform is Ubuntu Elixir, not IIS. Rehearse Tim Roth’s discover-then-segment on the invoice app.

READ-ONLY.

1. For each Siwapp IP (10.0.1.10, 10.0.2.30–32, 10.0.2.20, 10.0.2.10–12, 10.0.2.40) find the workload / sensor. List packages that look like haproxy, nginx, erlang, elixir, postgresql.
2. Flow Search last 24h in scope that owns 10.0.0.0/16 (or the root scope if that is all you have):
   - clients → 10.0.1.10 :80 and :443
   - 10.0.1.10 → 10.0.2.30–32 :8080
   - app → 10.0.2.20 or .10–.12 :5432
3. Propose (do not create) inventory filters and policies mapped from A1–A5 / P1–P6 onto HAProxy / app / Postgres / jump / client. Catch-all Deny only as a lab proposal.
4. If flows are empty, point at docs/FLOW-LOGS-TROUBLESHOOTING.md and scripts/verify-flow-logs.sh. Do not “fix” Terraform unless I ask.

Return tables only. Stop. Do not write to CSW.
```

### Prompt 2 — Find IIS / .NET Framework packages

```text
Read docs/CSW-IIS-NemesIIS-Runbook.md sections 2 and 4 (steps 0–1).

Find IIS / ASP.NET / .NET Framework workloads on this CSW tenant. Tim Roth package path: read exact name#version from one known host, then search the estate. Credit Tim Roth (https://youtu.be/OSnb8eNuJHE).

READ-ONLY.

1. Windows sensors with package visibility on. If none, say so and stop.
2. If csw-mcp has find_workloads_by_package, call it for likely names: IIS, “Microsoft .NET Framework”, ASP.NET. Also scan GET /workload/{uuid}/packages on Windows sensors for name contains IIS or .NET Framework. Copy the exact name#version from the first hit; do not guess.
3. Table: hostname, IP, platform, os_version, package name, version, publisher, whether Server 2012/2012 R2.
4. Flag 2012 / 2012 R2: no Microsoft NemesIIS fix; isolate or retire.

This Siwapp VPC has no IIS. Zero rows is a valid answer. Do not invent hosts. Do not create a filter. Stop.
```

### Prompt 3 — Plug the two KEV CVE ids

```text
Read docs/CSW-IIS-NemesIIS-Runbook.md section 4 step 2.

Tim Roth CVE path (https://youtu.be/AMrtjekxHto): plug CVE-2026-142748 and CVE-2026-105519. Matching hosts join a filter; patched hosts leave after the 24h feed refresh.

READ-ONLY.

1. For Windows sensors from Prompt 2 (or list_sensors if that chat is gone), GET /workload/{uuid}/vulnerabilities. Match CVE-2026-142748, CVE-2026-105519, and CVE-2026-145705 if present.
2. Table: hostname, IP, which of the three ids, CVSS if present, package name tied to the row if present.
3. If both KEV ids are absent, write: “not mapped in this tenant’s 24h feed today, not safe.” Keep the package inventory from Prompt 2.
4. Do not create inventory filters. Do not say the host is patched because the CVE is missing.

Stop.
```

### Prompt 4 — Are they internet-facing? (exposure)

```text
Read docs/CSW-IIS-NemesIIS-Runbook.md section 4 step 4.

READ-ONLY. Provider set = IIS hosts from Prompts 2–3. If that set is empty, say so and stop.

Flow Search last 7 days:
- dst_port 80 or 443 (and 8080, 8443, 8172, 3389, 5985, 5986 if you see them)
- provider = those IIS IPs
- highlight src that is not RFC1918 / not the known edge

Second query: those IIS IPs as consumer, dst_port 1433/3306/5432/445, and any dst not RFC1918 (possible C2 / Windows Update).

Return: internet-facing IIS first, extra listen ports to put in P1, DB ports for P2. Do not create policy. Stop.
```

### Prompt 5 — Propose filters and A1–P6 (still do not create)

```text
Read docs/CSW-IIS-NemesIIS-Runbook.md sections 4–5 and docs/examples/iis-sample-policies.json.

Using the live hostnames/IPs/ports from Prompts 2–4, draft:

1. UI inventory filter queries with real Package Info strings you copied (not guesses).
2. Policy table A1–A5 and P1–P6 with consumer/provider filled from this tenant. Protocol 6/17, port [low, high].
3. Quick-analysis 5-tuples with real IPs.
4. Lab workspace name suggestion (lab-iis-nemesiis). enforcement_enabled must stay false.

Do NOT POST filters, workspaces, or policies. This is a review pack for change-control. If IIS set is empty, draft against the Siwapp analog IPs and label every row “Siwapp dry-run, not IIS.” Stop.
```

### Prompt 6 — Quick analysis of the 5-tuples (read-only)

```text
Read docs/CSW-IIS-NemesIIS-Runbook.md section 5 quick-analysis table.

READ-ONLY. POST /openapi/v1/policies/{rootScopeID}/quick_analysis is a what-if. It does not publish policy.

Run the four 5-tuples from the runbook (or the real IPs from Prompt 5) against the current primary workspace. Table: expect vs actual, matching rule if any.

If enforcement_enabled is false, say: API match is not host blocking until enforce is on. Stop. No publish, no enable_enforce.
```

### Prompt 7 — Forensic / process hunt

```text
Read docs/CSW-IIS-NemesIIS-Runbook.md section 6.

READ-ONLY.

1. list_forensic_profiles if the tool exists. Note whether Forensics is on for Windows IIS sensors.
2. Process-on-flow or forensic events: w3wp.exe parent of cmd.exe, powershell.exe, vbc.exe, csc.exe, whoami.exe, HOSTNAME.EXE.
3. Propose the RECORD CRITICAL clause and the profile/intent binding. Do not create the rule.

If there are no Windows hosts, say the tripwire has nobody to watch in this tenant. Stop.
```

### Prompt 8 — Create lab filters only (wait for my approve)

```text
Read docs/CSW-IIS-NemesIIS-Runbook.md and the csw-api skill write-action gate.

I want lab inventory filters for IIS-Web / IIS-NemesIIS-CVE / IIS-PathEq-CVE (and Siwapp analog filters only if Prompt 2 returned zero IIS).

1. GET current filters. Show what already exists.
2. Render the POST bodies. Blast radius: new filters only, no policy, no enforce.
3. STOP and wait for my next message that contains exactly: approve medium <first-8-of-id>
4. After that message, create the filters. Print ids. Do not create a workspace. Do not publish. Do not enable_enforce.
```

### Prompt 9 — Create lab workspace policies, enforcement off (wait for my approve)

```text
Read docs/CSW-IIS-NemesIIS-Runbook.md section 5.

Lab workspace lab-iis-nemesiis (or lab-siwapp-analog if we are on the invoice app). Primary. enforcement_enabled = false.

1. GET applications. Do not reuse a production workspace.
2. Show POST bodies for the workspace and policies A1–A5 then P1–P6. Catch-all stays Allow until I say otherwise.
3. STOP for: approve medium <id>
4. After approval: create workspace + policies only. Print ids and enforcement_enabled=false.
5. Do not publish. Do not enable_enforce. Do not set catch-all Deny.
```

### Prompt 10 — Do not run unless I send approve high

```text
Do not enable enforcement. Do not publish. Do not set catch-all Deny.

If I paste this prompt without approve high in the same message, refuse and quote the two-approval rule: Publish and Enable enforcement are separate HIGH writes.

Only if this same message contains “approve high <workspace-id>”:
1. Confirm lab workspace, not production.
2. Confirm A1–P6 exist and Prompt 6 quick analysis matches expect.
3. Publish analyzed version only, OR enable_enforce only, whichever the approve line names. Never both in one call.
4. Re-check last_config_fetch_at on the agents. If check-in stops, disable_enforce.
```

---

## 11. CLI fallback (if MCP is down)

```bash
CSW_API="$HOME/.cursor/skills/csw-api/scripts/csw_api.py"

echo "URL: ${CSW_API_URL:-NOT SET}" && echo "KEY: ${CSW_API_KEY:+SET}" && echo "SECRET: ${CSW_API_SECRET:+SET}"

python3 "$CSW_API" GET /openapi/v1/sensors
python3 "$CSW_API" GET /openapi/v1/app_scopes
python3 "$CSW_API" GET /openapi/v1/applications

# packages / CVEs — replace UUID from sensors
python3 "$CSW_API" GET /openapi/v1/workload/{uuid}/packages
python3 "$CSW_API" GET /openapi/v1/workload/{uuid}/vulnerabilities

# Siwapp VPC inventory
python3 "$CSW_API" POST /openapi/v1/inventory/search \
  '{"filter":{"type":"subnet","field":"ip","value":"10.0.0.0/16"},"dimensions":["ip","hostname","os","enforcement_status","agent_type"],"limit":100}'
```

Flow search needs `scopeName` and Unix `t0`/`t1`. Quick analysis: protocol 6 = TCP.

VPC flow logs for this package: `bash scripts/verify-flow-logs.sh` and [FLOW-LOGS-TROUBLESHOOTING.md](FLOW-LOGS-TROUBLESHOOTING.md).

---

## 12. Limits of this note

- No live tenant was required to write this file. Prompt 0 is the first live read.
- Exact IIS `Package Info` strings come from a Packages tab, not from this page.
- Sample policies were not posted to an API.
- Do not paste exploit URL paths or decoded webshells into this repo.
- This workspace’s GitHub App token cannot create `chandrapati/csw-iis-workloads`. This file is the copy that lives in Siwapp-on-AWS.
