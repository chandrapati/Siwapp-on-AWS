###############################################################################
# key_pair.tf - Auto-Generate RSA Key Pair & Register with AWS
###############################################################################

# -- Generate 4096-bit RSA private key -----------------------------------------
resource "tls_private_key" "siwapp" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

# -- Register public key with AWS ----------------------------------------------
resource "aws_key_pair" "siwapp" {
  key_name   = var.key_pair_name
  public_key = tls_private_key.siwapp.public_key_openssh

  tags = merge(local.common_tags, { Name = var.key_pair_name })
}

# -- Save private key locally (chmod 600 automatically) ------------------------
resource "local_sensitive_file" "private_key_pem" {
  content         = tls_private_key.siwapp.private_key_pem
  filename        = "${path.module}/${var.key_pair_name}.pem"
  file_permission = "0600"
}
