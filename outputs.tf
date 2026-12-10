###############################################################################
# outputs.tf - Key Outputs After Apply
###############################################################################

# -- Access Points -------------------------------------------------------------
output "siwapp_url_http" {
  description = "Siwapp HTTP URL (open in browser)"
  value       = "http://${aws_eip.app_lb.public_ip}"
}

output "siwapp_url_https" {
  description = "Siwapp HTTPS URL (self-signed cert - accept browser warning)"
  value       = "https://${aws_eip.app_lb.public_ip}"
}

output "app_lb_public_ip" {
  description = "Elastic IP of the App Load Balancer"
  value       = aws_eip.app_lb.public_ip
}

output "detected_ipv4" {
  description = "Auto-detected public IPv4 (null if auto_detect_ip = false)"
  value       = local.detected_ipv4
}

output "detected_ipv6" {
  description = "Auto-detected public IPv6 (null if auto_detect_ipv6 = false)"
  value       = local.detected_ipv6
}

output "effective_cidrs" {
  description = "All CIDRs used in security group ingress rules (auto-detected + manual)"
  value       = local.effective_cidrs
}

# -- SSH Commands --------------------------------------------------------------
output "ssh_app_lb" {
  description = "SSH into App Load Balancer"
  value       = "ssh -i ${var.key_pair_name}.pem ubuntu@${aws_eip.app_lb.public_ip}"
}

output "ssh_db1_via_app_lb" {
  description = "SSH into DB1 (via App LB as bastion)"
  value       = "ssh -i ${var.key_pair_name}.pem -J ubuntu@${aws_eip.app_lb.public_ip} ubuntu@${local.db1_ip}"
}

output "ssh_app1_via_app_lb" {
  description = "SSH into App1 (via App LB as bastion)"
  value       = "ssh -i ${var.key_pair_name}.pem -J ubuntu@${aws_eip.app_lb.public_ip} ubuntu@${local.app1_ip}"
}

# -- Install Log Monitoring ----------------------------------------------------
output "monitor_install_logs" {
  description = "Command to tail the install log on any node"
  value       = "tail -f /var/log/siwapp-install.log"
}

# -- Private IPs ---------------------------------------------------------------
output "instance_private_ips" {
  description = "Private IPs of all instances"
  value = {
    db1    = aws_instance.db1.private_ip
    db2    = aws_instance.db2.private_ip
    db3    = aws_instance.db3.private_ip
    db_lb  = aws_instance.db_lb.private_ip
    app1   = aws_instance.app1.private_ip
    app2   = aws_instance.app2.private_ip
    app3   = aws_instance.app3.private_ip
    app_lb = aws_instance.app_lb.private_ip
    client = aws_instance.client.private_ip
  }
}

# -- Traffic Generator ---------------------------------------------------------
output "ssh_client_via_app_lb" {
  description = "SSH into traffic generator client (via App LB as bastion)"
  value       = "ssh -i ${var.key_pair_name}.pem -J ubuntu@${aws_eip.app_lb.public_ip} ubuntu@${local.client_ip}"
}

output "monitor_traffic_log" {
  description = "Command to tail the traffic generator log on the client VM"
  value       = "tail -f /var/log/login_probe.log"
}

# -- Key Pair ------------------------------------------------------------------
output "key_pair_file" {
  description = "Path to the generated PEM private key"
  value       = "${path.module}/${var.key_pair_name}.pem"
}

# -- VPC (CSW AWS connector) ---------------------------------------------------
output "vpc_id" {
  description = "VPC ID to select in the CSW AWS connector wizard"
  value       = aws_vpc.siwapp.id
}

output "vpc_cidr" {
  description = "VPC CIDR to filter in CSW Investigate → Traffic"
  value       = aws_vpc.siwapp.cidr_block
}

output "csw_connector_checklist" {
  description = "Values to paste into the CSW AWS connector (agentless path)"
  value       = <<-EOT
    CSW UI: Manage → Workloads → Connectors → AWS
    Start with: Gather Labels + Flow Log Ingestion (leave Segmentation off)
    Region:     ${var.aws_region}
    VPC ID:     ${aws_vpc.siwapp.id}
    VPC CIDR:   ${aws_vpc.siwapp.cidr_block}
    S3 bucket:  ${aws_s3_bucket.flow_logs.id}
    Guide:      docs/NON-AGENT-OPTIONS.md
  EOT
}

# -- VPC Flow Logs -------------------------------------------------------------
output "flow_logs_s3_bucket" {
  description = "S3 bucket name for VPC flow logs"
  value       = aws_s3_bucket.flow_logs.id
}

output "flow_logs_s3_arn" {
  description = "S3 bucket ARN for VPC flow logs"
  value       = aws_s3_bucket.flow_logs.arn
}

output "flow_logs_view_command" {
  description = "CLI command to list recent VPC flow log files in S3"
  value       = "aws s3 ls s3://${aws_s3_bucket.flow_logs.id}/vpc-flow-logs/ --recursive --human-readable | tail -20"
}

output "flow_logs_s3_prefix" {
  description = "S3 key prefix where AWS delivers flow log objects"
  value       = "vpc-flow-logs/AWSLogs/${data.aws_caller_identity.current.account_id}/vpcflowlogs/${data.aws_region.current.name}/"
}

output "csw_flow_log_bucket_name" {
  description = "S3 bucket name to enter in CSW AWS connector Flow Log Ingestion for this VPC"
  value       = aws_s3_bucket.flow_logs.id
}

output "verify_flow_logs_command" {
  description = "Run local diagnostic for S3 delivery and CSW-ready log format"
  value       = "bash scripts/verify-flow-logs.sh"
}

# -- Monitor Commands (for manual health checks) --------------------------------
output "monitor_commands" {
  description = "Commands to manually check each node after deployment"
  value       = <<-EOT
    # Check install logs on any node:
    ssh -i ${var.key_pair_name}.pem -o IdentitiesOnly=yes ubuntu@${aws_eip.app_lb.public_ip}
    ssh -i ~/.ssh/${var.key_pair_name}.pem -o IdentitiesOnly=yes ubuntu@10.0.2.10   # db1
    sudo tail -f /var/log/siwapp-install.log

    # Quick status check per node:
    sudo systemctl status postgresql  # on db nodes
    sudo systemctl status haproxy     # on db_lb and app_lb
    nc -z localhost 5432 && echo "DB port OK"
    nc -z localhost 8080 && echo "App port OK"

    # Test frontend from laptop:
    curl -I http://${aws_eip.app_lb.public_ip}
  EOT
}
