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
# Locals - Fixed Private IPs & Derived Values
###############################################################################
locals {
  # allowed_cidr must be set in terraform.tfvars.
  # Default is "" which causes a clear error below rather than a silent prompt.
  # Set it once in terraform.tfvars and never be prompted again.
  my_ip = var.allowed_cidr != "" ? var.allowed_cidr : (
    # This will produce a meaningful plan error if allowed_cidr is not set
    replace("ERROR: Set allowed_cidr in terraform.tfvars e.g. allowed_cidr = \"1.2.3.4/32\"", " ", " ")
  )

  # -- Private IPs (fixed assignments within the private subnet) --------------
  db1_ip    = "10.0.2.10"   # PostgreSQL primary
  db2_ip    = "10.0.2.11"   # PostgreSQL replica 2
  db3_ip    = "10.0.2.12"   # PostgreSQL replica 3
  db_lb_ip  = "10.0.2.20"   # HAProxy - DB load balancer
  app1_ip   = "10.0.2.30"   # Siwapp app node 1
  app2_ip   = "10.0.2.31"   # Siwapp app node 2
  app3_ip   = "10.0.2.32"   # Siwapp app node 3
  app_lb_ip  = "10.0.1.10"   # HAProxy - App load balancer (PUBLIC subnet)
  client_ip  = "10.0.2.40"   # Traffic generator client (private subnet)

  app_lb_fqdn = "invoice.siwapp.local"

  # Common tags applied to every resource
  common_tags = merge(var.extra_tags, {
    Project     = "siwapp"
    Environment = var.environment
    ManagedBy   = "terraform"
  })
}
