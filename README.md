[README.md](https://github.com/user-attachments/files/36138448/README.md)
# Azure Network Security Monitoring with Terraform

I built a two-tier Azure network in Terraform, split the web tier from the app tier with two layers of network security groups (NSGs), and turned on VNet flow logs to record every connection. Traffic Analytics enriches those logs and sends them to Log Analytics, where my KQL queries pick out internet scanning, SSH brute-force attempts, and traffic between tiers.

**Stack:** Terraform (azurerm) · Azure Virtual Network, NSGs, Ubuntu VMs · Network Watcher VNet flow logs · Traffic Analytics · Log Analytics · KQL · cloud-init

## In plain English

If your organization runs a server on the internet, you should be able to answer two questions: who is trying to get in, and did you let them? This lab builds a small website setup in Azure, locks it down, and keeps a record of each connection attempt so a query can answer both. Terraform describes the whole environment as code. One command builds it, and another deletes it so it stops costing money.

A small nonprofit or business with one web server and no security staff can reuse the same pattern: a public web server, a private back end, firewall rules on both, and a log that shows when someone starts probing.

## What this project demonstrates

| Area | What I built |
|---|---|
| Network segmentation | Separate web and app subnets. The app VM has no public IP and accepts connections only through the web tier. |
| Defense in depth | NSGs on each subnet and on each VM's network interface (NIC). Inbound traffic has to pass both layers. |
| Secure defaults | Key-only SSH (password login disabled), SSH limited to one admin source range, and input validation that rejects `0.0.0.0/0` and `*` |
| Detection and monitoring | VNet flow logs, Traffic Analytics, and KQL queries mapped to MITRE ATT&CK |
| Infrastructure as code | Every resource defined in Terraform and reviewed through `terraform plan` before each apply |
| Secrets hygiene | State, variable, and plan files kept out of Git. I removed a saved plan file from the commit history before the first push. |
| Cost control | Storage lifecycle policy on raw logs, and I destroy the lab between sessions |

## Architecture

```mermaid
flowchart LR
    internet(["Internet"])
    admin(["Admin IP<br/>(admin_source_cidr)"])

    subgraph rg["rg-nsglab (eastus2)"]
        subgraph vnet["vnet-nsglab 10.10.0.0/16"]
            subgraph web["snet-web 10.10.2.0/24 + subnet NSG"]
                vmweb["Web VM (nginx)<br/>NIC NSG + public IP"]
            end
            subgraph app["snet-app 10.10.3.0/24 + subnet NSG"]
                vmapp["App VM (Python HTTP server)<br/>NIC NSG, no public IP"]
            end
        end
        flowlog["VNet flow log<br/>(Network Watcher)"]
        sa[("Storage account<br/>raw flow logs")]
        ta["Traffic Analytics"]
        law[("Log Analytics<br/>NTANetAnalytics table")]
    end

    internet -->|"web traffic and scans"| vmweb
    admin -->|"SSH 22"| vmweb
    vmweb -->|"SSH jump, app traffic"| vmapp
    vmweb -. flows .-> flowlog
    vmapp -. flows .-> flowlog
    flowlog --> sa --> ta --> law
```

| Component | Name | Details |
|---|---|---|
| Region | `eastus2` | |
| Resource group | `rg-nsglab` | |
| Virtual network | `vnet-nsglab` | `10.10.0.0/16` |
| Web subnet | `snet-web` | `10.10.2.0/24`, nginx VM with a public IP |
| App subnet | `snet-app` | `10.10.3.0/24`, Python HTTP server VM, private only |
| Virtual machines | 2 × Ubuntu | `Standard_D2als_v7`, configured at first boot by cloud-init |
| Flow logging | VNet flow log | Raw logs go to a storage account. Traffic Analytics enriches them and writes to Log Analytics. |

## Security design

**Two NSG layers.** Azure checks inbound traffic against the subnet NSG first and the NIC NSG second, and a packet has to pass both. I put an NSG on each subnet and on each VM's NIC, so one overly broad rule in a single layer can't expose a tier on its own. The subnet NSGs also deny traffic between the tiers except for the paths the app needs.

**Jump host pattern.** The app VM has no public IP. To manage it, you SSH to the web VM and hop to the app VM over the private network. A later phase replaces this with Azure Bastion and just-in-time access.

**Locked-down SSH.** Both VMs set `disable_password_authentication = true`, so only SSH keys work. The `admin_source_cidr` variable holds the one range allowed to reach port 22, and a validation block rejects `0.0.0.0/0` and `*` so nobody can open SSH to the whole internet by accident.

**No secrets in the repo.** The subscription ID and admin IP live in `terraform.tfvars`. Git ignores that file along with state files, saved plans, and the `.terraform/` provider cache. I keep `.terraform.lock.hcl` committed so each `terraform init` installs the same provider versions.

## Monitoring pipeline

1. **Capture.** A VNet flow log records each flow in the network: source, destination, port, protocol, and whether the NSGs allowed or denied it. Microsoft is retiring NSG flow logs in favor of VNet flow logs, so this lab uses the newer type.
2. **Store.** The raw logs land in a storage account in the same region. A lifecycle management policy expires old log blobs so storage doesn't grow without limit.
3. **Enrich.** Traffic Analytics reads the raw logs on a 10 or 60 minute interval. It adds country, flow type (internal, external public, known malicious), and the NSG rule behind each decision, then writes the results to the `NTANetAnalytics` table in Log Analytics.
4. **Query.** KQL queries in Log Analytics turn those records into answers.

## Detection queries (KQL)

These queries run against `NTANetAnalytics`, the table Traffic Analytics fills for VNet flow logs. Queries written for NSG flow logs use the older `AzureNetworkAnalytics_CL` table and return nothing here.

| Query | What it finds | MITRE ATT&CK |
|---|---|---|
| 1. Internet sources | Public IPs reaching the VMs, the ports they tried, and any flagged as malicious | T1595 Active Scanning |
| 2. SSH from the internet | Allowed and denied SSH per hour, with the NSG rule that decided each | T1110 Brute Force |
| 3. NSG rule hits | Rules that carry the most traffic, and rules that never fire | Rule tuning |
| 4. Traffic between tiers | Flows between the web and app subnets by port | T1021.004 Remote Services: SSH, T1046 Network Service Discovery |

**Check that data is arriving**

```kusto
NTANetAnalytics
| where TimeGenerated > ago(2h)
| summarize Records = count() by SubType
```

**1. Internet sources**

```kusto
// Public IPs that reached the VNet, how many flows each started, and the ports they tried
NTANetAnalytics
| where SubType == "FlowLog" and TimeGenerated > ago(24h)
| where FlowType in ("ExternalPublic", "MaliciousFlow")
| mv-expand Entry = split(SrcPublicIps, " ")
| extend Fields = split(Entry, "|")
| extend SourceIp = tostring(Fields[0]), FlowsStarted = toint(Fields[1])
| where isnotempty(SourceIp)
| summarize Flows = sum(FlowsStarted), DeniedRecords = countif(DeniedInFlows > 0), PortsTried = make_set(DestPort, 25)
    by SourceIp, Country, FlowType
| order by Flows desc
```

**2. SSH from the internet**

```kusto
// Allowed SSH should only come through the admin rule. Anything else needs a look.
NTANetAnalytics
| where SubType == "FlowLog" and TimeGenerated > ago(24h)
| where DestPort == 22 and FlowType in ("ExternalPublic", "MaliciousFlow")
| summarize Allowed = sum(AllowedInFlows), Denied = sum(DeniedInFlows)
    by bin(FlowStartTime, 1h), AclGroup, AclRule
| order by FlowStartTime asc
```

**3. NSG rule hits**

```kusto
// Rules that never show up here are candidates for removal
NTANetAnalytics
| where SubType == "FlowLog" and TimeGenerated > ago(7d)
| summarize Allowed = sum(AllowedInFlows + AllowedOutFlows), Denied = sum(DeniedInFlows + DeniedOutFlows)
    by AclGroup, AclRule
| order by Denied desc
```

**4. Traffic between tiers**

```kusto
// Flows between snet-web and snet-app. Ports outside the expected paths point to lateral movement or a bad rule.
NTANetAnalytics
| where SubType == "FlowLog" and TimeGenerated > ago(7d)
| where FlowType == "IntraVNet" and SrcSubnet != DestSubnet
| summarize Allowed = sum(AllowedInFlows + AllowedOutFlows), Denied = sum(DeniedInFlows + DeniedOutFlows)
    by SrcSubnet, DestSubnet, DestPort, L4Protocol
| order by Denied desc
```

<!-- Add screenshots of query results to a docs/ folder and link them here. -->

## Deploy it yourself

**You need:** an Azure subscription, Terraform, the Azure CLI, and an ed25519 SSH key pair (`ssh-keygen -t ed25519`).

1. Sign in and confirm the account and subscription before you run anything:

   ```bash
   az login
   az account show --query "{user:user.name, subscription:name}" -o table
   ```

2. Create `terraform.tfvars` in the project folder. Git ignores this file.

   ```hcl
   subscription_id   = "<your-subscription-id>"
   admin_source_cidr = "<your-public-ip>/32"
   ```

   Check `variables.tf` for any other variable without a default.

3. Initialize, check, plan, and apply:

   ```bash
   terraform init
   terraform validate
   terraform plan -out=tfplan
   terraform apply tfplan
   ```

   Read the plan before you apply it. Count the resources it will add and check the ports and sources on every NSG rule. `terraform validate` only checks syntax and types, and it passed a real bug in this project (see below).

4. Wait for data. Traffic Analytics runs on an interval, so the first records take a while to appear. Then open the Log Analytics workspace, go to **Logs**, and run the queries above.

## Cost and cleanup

The VMs, public IP, Log Analytics ingestion, and Traffic Analytics processing all bill while the lab runs. When you finish a session:

```bash
terraform destroy
```

Destroying the lab also removes the public IP, so the web VM stops drawing internet scans while nobody is watching.

## Problems I hit and how I fixed them

**1. `terraform validate` passed a wildcard SSH port.** While reading the plan, I found an SSH rule open on every destination port. The config was valid HCL and valid Azure, so `validate` raised nothing. I limited the rule to port 22, and I now read every NSG rule in the plan before I apply.

**2. Missing subnet NSG associations.** The plan showed fewer resources to add than I expected. The gap turned out to be the associations that attach the NSGs to their subnets. Comparing the plan's resource count to what I expected is now part of every review.

**3. Endless drift on the storage account.** After I enabled flow logs, Azure added its own rule to the storage account's lifecycle policy, and every plan tried to remove it. I added a scoped `ignore_changes = [rule]` with a comment explaining why, so the next person knows the ignore is deliberate.

**4. A region move failed partway.** NSG rules reference their parent NSG by name, so a partial apply in the new region broke. A full `terraform destroy` followed by a clean `apply` fixed it.

**5. Blocked VM sizes.** `Standard_B1s`, `D2s_v3`, and `D2as_v5` were all restricted for my subscription in the region. I filtered `az vm list-skus` on restrictions to find an available size and settled on `Standard_D2als_v7`.

**6. Portal sign-in errors.** `AADSTS50020`, `AADSTS50058`, and `PassthroughTokenValidationFailed` all came from signing in with a second account instead of the one that owns the subscription. I now run `az account show` to confirm my identity before I troubleshoot access.

**7. An orphaned resource.** A leftover `random_string` resource had nothing referencing it. Neither `validate` nor `plan` flagged it. I caught it in code review and removed it.

**8. A saved plan file in the Git history.** Before the first push to GitHub, `git log -- tfplan` showed the plan file in two older commits. A saved plan carries state values, which can include storage account and workspace keys. I rewrote the history with `git filter-branch` to remove it before anything left my machine, and widened `.gitignore` to cover `*.tfplan`, `*.tfstate*`, and `*.tfvars`.

## Roadmap

- **Phase 2:** remote state backend, then refactor the configuration into modules
- **Later phases:** Azure Bastion and just-in-time VM access to replace public SSH, and Application Gateway with WAF in front of the web tier
- **Phase 5:** hub-and-spoke network with VNet peering

## Repository layout

| File | Contents |
|---|---|
| `providers.tf` | Terraform and azurerm provider settings |
| `variables.tf` | Inputs, defaults, and validation rules |
| `network.tf` | Virtual network and subnets |
| `nsg.tf` | Subnet and NIC NSGs, their rules, and associations |
| `vms.tf` | Web and app VMs and their NICs |
| `monitoring.tf` | Network Watcher, storage account with lifecycle policy, Log Analytics workspace, VNet flow log with Traffic Analytics |
| `outputs.tf` | Values printed after apply |
| `cloud-init-web.yaml` | Installs nginx on the web VM |
| `cloud-init-app.yaml` | Starts a Python HTTP server on the app VM |
| `.terraform.lock.hcl` | Pinned provider versions and checksums |

## About me

I'm Killian Ondomat. I work on an enterprise identity and access help desk, and before that I spent three and a half years in identity administration. I'm finishing an AAS in Cybersecurity at Montgomery College, and I founded and lead The Afro Cybersecurity Society there. I build labs like this one to move into cloud security and SOC work, and I write the documentation so someone without a cloud background can rebuild the lab and follow each decision.

Open to cloud security, SOC, and IAM roles in the Washington, DC area.


