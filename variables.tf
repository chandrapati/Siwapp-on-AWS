###############################################################################
# variables.tf - Input Variables
###############################################################################

variable "aws_region" {
  description = "AWS region to deploy resources"
  type        = string
  default     = "us-east-1"
}

variable "environment" {
  description = "Environment label (e.g. dev, staging, prod)"
  type        = string
  default     = "dev"
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnet_cidr" {
  description = "CIDR for the public subnet (App LB)"
  type        = string
  default     = "10.0.1.0/24"
}

variable "private_subnet_cidr" {
  description = "CIDR for the private subnet (App nodes, DB LB, DB nodes)"
  type        = string
  default     = "10.0.2.0/24"
}

variable "availability_zone" {
  description = "Availability zone to place all instances"
  type        = string
  default     = "us-east-1a"
}

# -- Instance Types ------------------------------------------------------------
# NOTE: App nodes run Elixir compilation which requires ~2 GB RAM.
#       t3.micro (1 GB) may OOM during the build. See README for details.
variable "app_instance_type" {
  description = "EC2 instance type for App nodes"
  type        = string
  default     = "t3.medium"
}

variable "db_instance_type" {
  description = "EC2 instance type for DB nodes"
  type        = string
  default     = "t3.micro"
}

variable "lb_instance_type" {
  description = "EC2 instance type for LB nodes"
  type        = string
  default     = "t3.micro"
}

variable "client_instance_type" {
  description = "EC2 instance type for traffic generator client"
  type        = string
  default     = "t3.micro"
}

variable "traffic_cron_schedule" {
  description = "Cron schedule for the traffic generator on invoice-client (5 fields). Default runs every minute. Each tick probes HTTP + HTTPS."
  type        = string
  default     = "* * * * *"

  validation {
    condition     = length(split(" ", trimspace(var.traffic_cron_schedule))) == 5
    error_message = "traffic_cron_schedule must be a 5-field cron expression, e.g. \"* * * * *\" (every minute) or \"0 * * * *\" (hourly)."
  }
}

# -- Root Volume ---------------------------------------------------------------
variable "root_volume_size_gb" {
  description = "Root EBS volume size in GB for all instances"
  type        = number
  default     = 20
}

# -- Key Pair ------------------------------------------------------------------
variable "key_pair_name" {
  description = "Name of the AWS key pair to create"
  type        = string
  default     = "siwapp-key"
}

# -- Auto-detect IP ------------------------------------------------------------
variable "auto_detect_ip" {
  description = "Auto-detect your public IPv4 at plan/apply time via checkip.amazonaws.com. Eliminates manual IP updates."
  type        = bool
  default     = true
}

variable "auto_detect_ipv6" {
  description = "Auto-detect your public IPv6 at plan/apply time via api6.ipify.org. Enable only on networks with IPv6 connectivity."
  type        = bool
  default     = false
}

# -- Access CIDRs (IPv4 and/or IPv6) -------------------------------------------
# Extra CIDRs to allow in security groups, in addition to auto-detected IPs.
# When auto_detect_ip = true (default), your IPv4 is added automatically.
# When auto_detect_ipv6 = true, your IPv6 is also added automatically.
#
# Examples:
#   allowed_cidrs = []                                                        # auto-detect only
#   allowed_cidrs = ["198.51.100.45/32"]                                     # auto-detect + colleague's IP
#   allowed_cidrs = ["203.0.113.45/32", "2601:646:abcd::1/128"]              # specific CIDRs (no auto-detect)
variable "allowed_cidrs" {
  description = "Extra CIDRs (IPv4/IPv6) for SSH/HTTP/HTTPS access. Combined with auto-detected IP when auto_detect_ip = true."
  type        = list(string)
  default     = []

  validation {
    condition     = !contains(var.allowed_cidrs, "0.0.0.0/0") && !contains(var.allowed_cidrs, "::/0")
    error_message = "allowed_cidrs cannot contain 0.0.0.0/0 or ::/0. Use specific IPs."
  }

  validation {
    condition     = alltrue([for cidr in var.allowed_cidrs : can(cidrhost(cidr, 0))])
    error_message = "Each entry in allowed_cidrs must be a valid CIDR block, e.g. \"203.0.113.45/32\" or \"2601:646:abcd::1/128\"."
  }
}

# -- Extra Tags ----------------------------------------------------------------
variable "extra_tags" {
  description = "Additional tags to apply to all resources"
  type        = map(string)
  default     = {}
}

# -- VPC Flow Logs -------------------------------------------------------------
variable "enable_flow_logs" {
  description = "Enable VPC flow logs to S3"
  type        = bool
  default     = true
}

variable "flow_logs_retention_days" {
  description = "Days to retain VPC flow logs in S3 before auto-expiry"
  type        = number
  default     = 30
}
