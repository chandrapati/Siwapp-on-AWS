###############################################################################
# main.tf - Provider, Data Sources & Locals
###############################################################################

terraform {
  required_version = ">= 1.3.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    http = {
      source  = "hashicorp/http"
      version = "~> 3.0"
    }
    external = {
      source  = "hashicorp/external"
      version = "~> 2.3"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.0"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# -- Latest Ubuntu 24.04 LTS AMI (Canonical) ---------------------------------
data "aws_ami" "ubuntu2404" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

###############################################################################
# Auto-detect public IPv4 and IPv6 (fetched at plan/apply time)
#
# IPv4: hard fetch via data.http - your machine almost certainly has v4.
# IPv6: graceful fetch via data.external - returns empty string on v4-only
#       networks so terraform plan never breaks just because v6 wasn't
#       reachable from this host today.
###############################################################################
data "http" "my_ipv4" {
  count = var.auto_detect_ip ? 1 : 0
  url   = "https://checkip.amazonaws.com"
}

data "external" "my_ipv6" {
  count = var.auto_detect_ipv6 ? 1 : 0
  program = ["bash", "-c", <<-EOT
    IPV6=$(curl -s --max-time 5 -6 https://api6.ipify.org 2>/dev/null || true)
    if [[ "$IPV6" == *:* ]]; then
      printf '{"ipv6":"%s"}\n' "$IPV6"
    else
      printf '{"ipv6":""}\n'
    fi
  EOT
  ]
}

###############################################################################
# Locals - Fixed Private IPs & Derived Values
###############################################################################
locals {
  detected_ipv4 = var.auto_detect_ip ? "${trimspace(data.http.my_ipv4[0].response_body)}/32" : null
  detected_ipv6 = (
    var.auto_detect_ipv6 && data.external.my_ipv6[0].result.ipv6 != ""
    ? "${data.external.my_ipv6[0].result.ipv6}/128"
    : null
  )
  effective_cidrs = distinct(compact(concat(
    var.auto_detect_ip ? [local.detected_ipv4] : [],
    local.detected_ipv6 != null ? [local.detected_ipv6] : [],
    var.allowed_cidrs
  )))

  # Split into IPv4 and IPv6 for security group rules
  my_cidrs_v4 = [for cidr in local.effective_cidrs : cidr if can(regex("^\\d+\\.\\d+\\.\\d+\\.\\d+/", cidr))]
  my_cidrs_v6 = [for cidr in local.effective_cidrs : cidr if !can(regex("^\\d+\\.\\d+\\.\\d+\\.\\d+/", cidr))]

  # -- Private IPs (fixed assignments within the private subnet) --------------
  db1_ip    = "10.0.2.10" # PostgreSQL primary
  db2_ip    = "10.0.2.11" # PostgreSQL replica 2
  db3_ip    = "10.0.2.12" # PostgreSQL replica 3
  db_lb_ip  = "10.0.2.20" # HAProxy - DB load balancer
  app1_ip   = "10.0.2.30" # Siwapp app node 1
  app2_ip   = "10.0.2.31" # Siwapp app node 2
  app3_ip   = "10.0.2.32" # Siwapp app node 3
  app_lb_ip = "10.0.1.10" # HAProxy - App load balancer (PUBLIC subnet)
  client_ip = "10.0.2.40" # Traffic generator client (private subnet)

  app_lb_fqdn = "invoice.siwapp.local"

  # -- Hostnames (single source of truth) -------------------------------------
  # Used for both the AWS `Name`/`Hostname` tags and the OS hostname injected
  # into each instance's user-data. Keep these in sync with the script files
  # under ./scripts and the role assignments in ec2.tf.
  db1_hostname    = "invoice-db1"
  db2_hostname    = "invoice-db2"
  db3_hostname    = "invoice-db3"
  db_lb_hostname  = "invoice-db-lb"
  app1_hostname   = "invoice-app1"
  app2_hostname   = "invoice-app2"
  app3_hostname   = "invoice-app3"
  app_lb_hostname = "invoice-app-lb"
  client_hostname = "invoice-client"

  # CSW AWS connector — required VPC flow log fields (plain-text, S3).
  # Ref: CSW AWS Connector Guide §3.2 / configure flow logs CLI example.
  csw_vpc_flow_log_format = "$${version} $${srcaddr} $${dstaddr} $${srcport} $${dstport} $${protocol} $${packets} $${bytes} $${start} $${end} $${action} $${tcp-flags} $${interface-id} $${log-status} $${flow-direction} $${pkt-srcaddr} $${pkt-dstaddr}"

  # Common tags applied to every resource
  common_tags = merge(var.extra_tags, {
    Project     = "siwapp"
    Environment = var.environment
    ManagedBy   = "terraform"
  })

  # CSW AWS connector (agentless) — EC2 instance tags become orchestrator_* labels.
  # Application / App / Tier are the keys ADM and scopes use without a host agent.
  csw_label_tags = {
    Application = "Siwapp"
    App         = "Invoice"
  }
}
