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

# -- Access CIDR ---------------------------------------------------------------
# Set this in terraform.tfvars - Terraform will never prompt if it is set there.
#
# Controls who can reach the App LB on ports 22 (SSH), 80 (HTTP), 443 (HTTPS).
# Open ranges (0.0.0.0/0 and ::/0) are blocked by validation.
#
# To find your real outbound IP:
#   Browser : https://whatismyip.com  (most reliable - use this one)
#   Terminal: curl -s https://checkip.amazonaws.com
#
# Examples:
#   allowed_cidr = "203.0.113.45/32"   # single IP  (recommended)
#   allowed_cidr = "203.0.113.0/24"    # office subnet
#
# Default is empty - Terraform will error on plan/apply until you set it.
# Set it once in terraform.tfvars and you will never be prompted again.
variable "allowed_cidr" {
  description = "CIDR for SSH/HTTP/HTTPS access to App LB. Set in terraform.tfvars. 0.0.0.0/0 and ::/0 are blocked."
  type        = string
  default     = ""

  validation {
    condition     = var.allowed_cidr != "0.0.0.0/0" && var.allowed_cidr != "::/0"
    error_message = "allowed_cidr cannot be 0.0.0.0/0 or ::/0. Use a specific IP, e.g. 203.0.113.45/32."
  }

  validation {
    condition     = var.allowed_cidr == "" || can(cidrnetmask(var.allowed_cidr))
    error_message = "allowed_cidr must be a valid CIDR block, e.g. 203.0.113.45/32 or 203.0.113.0/24."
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
