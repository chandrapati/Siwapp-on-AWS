###############################################################################
# security_groups.tf - Security Groups
#
# Tier layout:
#   [Internet] -> App LB (80/443/22) -> App Nodes (8080/8443/22)
#                                    -> DB LB (5432) -> DB Nodes (5432/22)
###############################################################################

# -- App Load Balancer SG ------------------------------------------------------
resource "aws_security_group" "app_lb" {
  name        = "siwapp-app-lb-sg"
  description = "App Load Balancer - accepts HTTP/HTTPS/SSH from allowed CIDR and client VM"
  vpc_id      = aws_vpc.siwapp.id

  ingress {
    description      = "HTTP from allowed CIDRs"
    from_port        = 80
    to_port          = 80
    protocol         = "tcp"
    cidr_blocks      = local.my_cidrs_v4
    ipv6_cidr_blocks = local.my_cidrs_v6
  }

  ingress {
    description      = "HTTPS from allowed CIDRs"
    from_port        = 443
    to_port          = 443
    protocol         = "tcp"
    cidr_blocks      = local.my_cidrs_v4
    ipv6_cidr_blocks = local.my_cidrs_v6
  }

  ingress {
    description      = "SSH from allowed CIDRs"
    from_port        = 22
    to_port          = 22
    protocol         = "tcp"
    cidr_blocks      = local.my_cidrs_v4
    ipv6_cidr_blocks = local.my_cidrs_v6
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.common_tags, { Name = "siwapp-app-lb-sg" })

  lifecycle {
    precondition {
      condition     = length(local.effective_cidrs) > 0
      error_message = "No CIDRs available. Set auto_detect_ip = true or provide at least one entry in allowed_cidrs."
    }
  }
}

# -- App Node SG ---------------------------------------------------------------
resource "aws_security_group" "app_node" {
  name        = "siwapp-app-node-sg"
  description = "App Nodes - accepts traffic from App LB + SSH from home and App LB"
  vpc_id      = aws_vpc.siwapp.id

  ingress {
    description     = "HTTP from App LB"
    from_port       = 8080
    to_port         = 8080
    protocol        = "tcp"
    security_groups = [aws_security_group.app_lb.id]
  }

  ingress {
    description     = "HTTPS from App LB"
    from_port       = 8443
    to_port         = 8443
    protocol        = "tcp"
    security_groups = [aws_security_group.app_lb.id]
  }

  ingress {
    description      = "SSH from home"
    from_port        = 22
    to_port          = 22
    protocol         = "tcp"
    cidr_blocks      = local.my_cidrs_v4
    ipv6_cidr_blocks = local.my_cidrs_v6
  }

  ingress {
    description     = "SSH from App LB jump host"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.app_lb.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.common_tags, { Name = "siwapp-app-node-sg" })
}

# -- DB Load Balancer SG -------------------------------------------------------
resource "aws_security_group" "db_lb" {
  name        = "siwapp-db-lb-sg"
  description = "DB Load Balancer - accepts PostgreSQL from App nodes + SSH from home and App LB"
  vpc_id      = aws_vpc.siwapp.id

  ingress {
    description     = "PostgreSQL from App nodes"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.app_node.id]
  }

  ingress {
    description      = "SSH from home"
    from_port        = 22
    to_port          = 22
    protocol         = "tcp"
    cidr_blocks      = local.my_cidrs_v4
    ipv6_cidr_blocks = local.my_cidrs_v6
  }

  ingress {
    description     = "SSH from App LB jump host"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.app_lb.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.common_tags, { Name = "siwapp-db-lb-sg" })
}

# -- DB Node SG ----------------------------------------------------------------
resource "aws_security_group" "db_node" {
  name        = "siwapp-db-node-sg"
  description = "DB Nodes - PostgreSQL from DB LB + replication + SSH from home and App LB"
  vpc_id      = aws_vpc.siwapp.id

  ingress {
    description     = "PostgreSQL from DB LB"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.db_lb.id]
  }

  ingress {
    description = "PostgreSQL replication between DB nodes"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = [var.private_subnet_cidr]
  }

  ingress {
    description      = "SSH from home"
    from_port        = 22
    to_port          = 22
    protocol         = "tcp"
    cidr_blocks      = local.my_cidrs_v4
    ipv6_cidr_blocks = local.my_cidrs_v6
  }

  ingress {
    description     = "SSH from App LB jump host"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.app_lb.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.common_tags, { Name = "siwapp-db-node-sg" })
}

# -- Traffic Generator Client SG -----------------------------------------------
resource "aws_security_group" "client" {
  name        = "siwapp-client-sg"
  description = "Traffic generator client - outbound to App LB + SSH from home and App LB"
  vpc_id      = aws_vpc.siwapp.id

  ingress {
    description      = "SSH from home"
    from_port        = 22
    to_port          = 22
    protocol         = "tcp"
    cidr_blocks      = local.my_cidrs_v4
    ipv6_cidr_blocks = local.my_cidrs_v6
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.common_tags, { Name = "siwapp-client-sg" })
}

# -- Cross-SG rules (added after both SGs exist to avoid cycle) ---------------

# Allow client VM to reach App LB on HTTP
resource "aws_security_group_rule" "app_lb_http_from_client" {
  type                     = "ingress"
  description              = "HTTP from traffic generator client"
  from_port                = 80
  to_port                  = 80
  protocol                 = "tcp"
  security_group_id        = aws_security_group.app_lb.id
  source_security_group_id = aws_security_group.client.id
}

# Allow client VM to reach App LB on HTTPS
resource "aws_security_group_rule" "app_lb_https_from_client" {
  type                     = "ingress"
  description              = "HTTPS from traffic generator client"
  from_port                = 443
  to_port                  = 443
  protocol                 = "tcp"
  security_group_id        = aws_security_group.app_lb.id
  source_security_group_id = aws_security_group.client.id
}

# Allow App LB jump host to SSH into client VM
resource "aws_security_group_rule" "client_ssh_from_app_lb" {
  type                     = "ingress"
  description              = "SSH from App LB jump host"
  from_port                = 22
  to_port                  = 22
  protocol                 = "tcp"
  security_group_id        = aws_security_group.client.id
  source_security_group_id = aws_security_group.app_lb.id
}
