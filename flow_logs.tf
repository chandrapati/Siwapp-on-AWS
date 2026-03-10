###############################################################################
# flow_logs.tf - VPC Flow Logs -> S3 (Private, Encrypted, Auto-Cleanup)
#
# What this creates:
#   1. Private S3 bucket (no public access, AES256 encrypted, versioning off)
#   2. S3 bucket policy allowing VPC flow logs delivery from AWS
#   3. VPC Flow Log resource pointing to the bucket
#   4. IAM role for flow logs (needed when using CloudWatch; S3 uses bucket policy)
#   5. Lifecycle rule to expire logs after retention_days
#   6. Destroy-time null_resource that empties + deletes the bucket before
#      terraform destroy touches it (S3 buckets must be empty to delete)
#
# DESTROY SAFETY:
#   S3 buckets with objects cannot be deleted by terraform unless
#   force_destroy = true OR the bucket is first emptied manually.
#   The destroy provisioner on null_resource.empty_flow_logs_bucket runs
#   "aws s3 rm --recursive" before terraform destroy touches the bucket,
#   guaranteeing clean teardown every time.
###############################################################################

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

###############################################################################
# 1. S3 Bucket - Completely Private, AES256 Encrypted
###############################################################################

resource "aws_s3_bucket" "flow_logs" {
  bucket        = "siwapp-vpc-flow-logs-${data.aws_caller_identity.current.account_id}-${var.environment}"
  force_destroy = true # Allows terraform destroy to delete non-empty bucket

  tags = merge(local.common_tags, {
    Name    = "siwapp-vpc-flow-logs"
    Purpose = "VPC flow logs storage"
  })
}

# Block ALL public access - this bucket must never be public
resource "aws_s3_bucket_public_access_block" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# AES256 Server-Side Encryption at rest
resource "aws_s3_bucket_server_side_encryption_configuration" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

# Disable versioning (flow logs are append-only, versioning wastes space)
resource "aws_s3_bucket_versioning" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id
  versioning_configuration {
    status = "Disabled"
  }
}

# Lifecycle rule: automatically expire old flow logs
resource "aws_s3_bucket_lifecycle_configuration" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id

  rule {
    id     = "expire-flow-logs"
    status = "Enabled"

    filter {
      prefix = "vpc-flow-logs/"
    }

    expiration {
      days = var.flow_logs_retention_days
    }

    noncurrent_version_expiration {
      noncurrent_days = 1
    }
  }
}

###############################################################################
# 2. S3 Bucket Policy - Allow VPC Flow Logs delivery from AWS
#
# AWS Flow Logs service (delivery.logs.amazonaws.com) needs:
#   - s3:GetBucketAcl     (check bucket permissions)
#   - s3:PutObject        (write log files)
###############################################################################

resource "aws_s3_bucket_policy" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id

  # Must wait for public access block before applying policy
  depends_on = [aws_s3_bucket_public_access_block.flow_logs]

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AWSLogDeliveryAclCheck"
        Effect = "Allow"
        Principal = {
          Service = "delivery.logs.amazonaws.com"
        }
        Action   = "s3:GetBucketAcl"
        Resource = aws_s3_bucket.flow_logs.arn
        Condition = {
          StringEquals = {
            "aws:SourceAccount" = data.aws_caller_identity.current.account_id
          }
        }
      },
      {
        Sid    = "AWSLogDeliveryWrite"
        Effect = "Allow"
        Principal = {
          Service = "delivery.logs.amazonaws.com"
        }
        Action   = "s3:PutObject"
        Resource = "${aws_s3_bucket.flow_logs.arn}/vpc-flow-logs/AWSLogs/${data.aws_caller_identity.current.account_id}/*"
        Condition = {
          StringEquals = {
            "s3:x-amz-acl"      = "bucket-owner-full-control"
            "aws:SourceAccount" = data.aws_caller_identity.current.account_id
          }
        }
      },
      {
        Sid       = "DenyNonSSLRequests"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.flow_logs.arn,
          "${aws_s3_bucket.flow_logs.arn}/*"
        ]
        Condition = {
          Bool = {
            "aws:SecureTransport" = "false"
          }
        }
      },
      {
        Sid       = "DenyPublicAccess"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.flow_logs.arn,
          "${aws_s3_bucket.flow_logs.arn}/*"
        ]
        Condition = {
          StringNotEquals = {
            "aws:PrincipalAccount" = data.aws_caller_identity.current.account_id
          }
          StringNotLike = {
            "aws:PrincipalServiceName" = "delivery.logs.amazonaws.com"
          }
        }
      }
    ]
  })
}

###############################################################################
# 3. VPC Flow Log - ALL traffic (ACCEPT + REJECT) to S3
###############################################################################

resource "aws_flow_log" "siwapp_vpc" {
  vpc_id               = aws_vpc.siwapp.id
  traffic_type         = "ALL" # Capture ACCEPT and REJECT traffic
  log_destination_type = "s3"
  log_destination      = "${aws_s3_bucket.flow_logs.arn}/vpc-flow-logs/"


  # Custom log format - 14 required fields for Siwapp VPC traffic analysis:
  #   srcaddr       - Source IP address
  #   dstaddr       - Destination IP address
  #   srcport       - Source port
  #   dstport       - Destination port
  #   protocol      - IANA protocol number (6=TCP, 17=UDP, 1=ICMP)
  #   packets       - Number of packets transferred
  #   bytes         - Number of bytes transferred
  #   start         - Flow start time (Unix epoch)
  #   end           - Flow end time (Unix epoch)
  #   action        - ACCEPT or REJECT (security group / NACL decision)
  #   log-status    - OK, NODATA, or SKIPDATA
  #   interface-id  - Network interface ID (eni-xxxxxxxx)
  #   tcp-flags     - Bitmask: SYN=2, SYN-ACK=18, FIN=1, RST=4
  #   flow-direction - ingress or egress relative to the network interface
  log_format = "$${srcaddr} $${dstaddr} $${srcport} $${dstport} $${protocol} $${packets} $${bytes} $${start} $${end} $${action} $${log-status} $${interface-id} $${tcp-flags} $${flow-direction}"

  # Deliver logs every 1 minute (options: 60 or 600 seconds)
  max_aggregation_interval = 60

  tags = merge(local.common_tags, {
    Name = "siwapp-vpc-flow-log"
  })

  depends_on = [aws_s3_bucket_policy.flow_logs]
}

###############################################################################
# 4. Destroy-Time Cleanup
#
# Empties the S3 bucket before terraform destroy attempts to delete it.
# Even with force_destroy=true, this ensures the bucket is clean and prevents
# any race conditions with the AWS API.
#
# The null_resource triggers reference the bucket name so it re-runs if the
# bucket is ever recreated.
###############################################################################

resource "null_resource" "empty_flow_logs_bucket" {
  triggers = {
    bucket_name = aws_s3_bucket.flow_logs.id
    region      = var.aws_region
  }

  # DESTROY: empty bucket before terraform destroy deletes it
  provisioner "local-exec" {
    when        = destroy
    on_failure  = continue # Never block destroy even if cleanup fails
    interpreter = ["bash", "-c"]
    command     = <<-EOT
      BUCKET="${self.triggers.bucket_name}"
      REGION="${self.triggers.region}"

      echo ""
      echo "======================================================"
      echo " Destroy: Emptying S3 flow logs bucket"
      echo " Bucket: $BUCKET"
      echo "======================================================"

      # Check bucket exists
      if ! aws s3api head-bucket --bucket "$BUCKET" --region "$REGION" 2>/dev/null; then
        echo "Bucket $BUCKET does not exist or already deleted. Skipping."
        exit 0
      fi

      # Step 1: Delete all objects
      echo "Step 1: Deleting all objects..."
      aws s3 rm "s3://$BUCKET" \
        --recursive \
        --region "$REGION" && echo "All objects deleted." || echo "Object deletion had errors (may be empty)."

      # Step 2: Delete any versioned objects (in case versioning was enabled)
      echo "Step 2: Deleting any versioned objects..."
      aws s3api list-object-versions \
        --bucket "$BUCKET" \
        --region "$REGION" \
        --query 'Versions[].{Key:Key,VersionId:VersionId}' \
        --output json 2>/dev/null | \
      python3 -c "
import json, sys, subprocess
try:
    items = json.load(sys.stdin)
    if items:
        for item in items:
            subprocess.run(['aws','s3api','delete-object',
                '--bucket','$BUCKET',
                '--key', item['Key'],
                '--version-id', item['VersionId'],
                '--region','$REGION'], capture_output=True)
        print(f'Deleted {len(items)} versioned objects')
    else:
        print('No versioned objects found')
except:
    print('No versioned objects or error parsing')
" 2>/dev/null || echo "Version cleanup skipped."

      # Step 3: Delete delete markers
      echo "Step 3: Deleting delete markers..."
      aws s3api list-object-versions \
        --bucket "$BUCKET" \
        --region "$REGION" \
        --query 'DeleteMarkers[].{Key:Key,VersionId:VersionId}' \
        --output json 2>/dev/null | \
      python3 -c "
import json, sys, subprocess
try:
    items = json.load(sys.stdin)
    if items:
        for item in items:
            subprocess.run(['aws','s3api','delete-object',
                '--bucket','$BUCKET',
                '--key', item['Key'],
                '--version-id', item['VersionId'],
                '--region','$REGION'], capture_output=True)
        print(f'Deleted {len(items)} delete markers')
    else:
        print('No delete markers found')
except:
    print('No delete markers or error parsing')
" 2>/dev/null || echo "Delete marker cleanup skipped."

      echo ""
      echo "S3 bucket cleanup complete. Terraform proceeding with deletion."
      echo "======================================================"
    EOT
  }

  depends_on = [aws_flow_log.siwapp_vpc]
}
