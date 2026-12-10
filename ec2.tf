###############################################################################
# ec2.tf - All 8 EC2 Instances
#
# Tier 1 - DB Nodes (private subnet):   invoice-db1, invoice-db2, invoice-db3
# Tier 2 - DB Load Balancer (private):  invoice-db-lb
# Tier 3 - App Nodes (private subnet):  invoice-app1, invoice-app2, invoice-app3
# Tier 4 - App Load Balancer (public):  invoice-app-lb
###############################################################################

# -- Elastic IP for App LB (stable public endpoint) ---------------------------
resource "aws_eip" "app_lb" {
  domain   = "vpc"
  instance = aws_instance.app_lb.id
  tags     = merge(local.common_tags, { Name = "siwapp-app-lb-eip" })
}

###############################################################################
# TIER 1 - PostgreSQL DB Nodes
###############################################################################

# -- DB1 - Primary -------------------------------------------------------------
resource "aws_instance" "db1" {
  ami                    = data.aws_ami.ubuntu2404.id
  instance_type          = var.db_instance_type
  subnet_id              = aws_subnet.private.id
  private_ip             = local.db1_ip
  key_name               = aws_key_pair.siwapp.key_name
  vpc_security_group_ids = [aws_security_group.db_node.id]

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_size_gb
    delete_on_termination = true
    encrypted             = true
  }

  user_data = base64gzip(templatefile("${path.module}/templates/userdata-db1.sh.tpl", {
    script_content = file("${path.module}/scripts/invoice-db1.sh")
    hostname       = local.db1_hostname
    my_ip          = local.db1_ip
    db_lb_ip       = local.db_lb_ip
  }))


  # Wait for NAT Gateway + route table to be fully active before booting.
  # Without this, user_data apt-get runs before NAT is routing, causing
  # "connection timed out" errors on us-east-1.ec2.archive.ubuntu.com.
  depends_on = [
    aws_nat_gateway.nat,
    aws_route_table_association.private,
  ]

  tags = merge(local.common_tags, local.csw_label_tags, {
    Name     = local.db1_hostname
    Hostname = local.db1_hostname
    Role     = "db-primary"
    Tier     = "Database"
  })
}

# -- DB2 - Replica 2 -----------------------------------------------------------
resource "aws_instance" "db2" {
  ami                    = data.aws_ami.ubuntu2404.id
  instance_type          = var.db_instance_type
  subnet_id              = aws_subnet.private.id
  private_ip             = local.db2_ip
  key_name               = aws_key_pair.siwapp.key_name
  vpc_security_group_ids = [aws_security_group.db_node.id]

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_size_gb
    delete_on_termination = true
    encrypted             = true
  }

  user_data = base64gzip(templatefile("${path.module}/templates/userdata-db-replica.sh.tpl", {
    script_content = file("${path.module}/scripts/invoice-db2.sh")
    hostname       = local.db2_hostname
    my_ip          = local.db2_ip
    db1_ip         = local.db1_ip
  }))


  # Wait for NAT Gateway + route table to be fully active before booting.
  # Without this, user_data apt-get runs before NAT is routing, causing
  # "connection timed out" errors on us-east-1.ec2.archive.ubuntu.com.
  depends_on = [
    aws_nat_gateway.nat,
    aws_route_table_association.private,
  ]

  tags = merge(local.common_tags, local.csw_label_tags, {
    Name     = local.db2_hostname
    Hostname = local.db2_hostname
    Role     = "db-replica"
    Tier     = "Database"
  })
}

# -- DB3 - Replica 3 -----------------------------------------------------------
resource "aws_instance" "db3" {
  ami                    = data.aws_ami.ubuntu2404.id
  instance_type          = var.db_instance_type
  subnet_id              = aws_subnet.private.id
  private_ip             = local.db3_ip
  key_name               = aws_key_pair.siwapp.key_name
  vpc_security_group_ids = [aws_security_group.db_node.id]

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_size_gb
    delete_on_termination = true
    encrypted             = true
  }

  user_data = base64gzip(templatefile("${path.module}/templates/userdata-db-replica.sh.tpl", {
    script_content = file("${path.module}/scripts/invoice-db3.sh")
    hostname       = local.db3_hostname
    my_ip          = local.db3_ip
    db1_ip         = local.db1_ip
  }))


  # Wait for NAT Gateway + route table to be fully active before booting.
  # Without this, user_data apt-get runs before NAT is routing, causing
  # "connection timed out" errors on us-east-1.ec2.archive.ubuntu.com.
  depends_on = [
    aws_nat_gateway.nat,
    aws_route_table_association.private,
  ]

  tags = merge(local.common_tags, local.csw_label_tags, {
    Name     = local.db3_hostname
    Hostname = local.db3_hostname
    Role     = "db-replica"
    Tier     = "Database"
  })
}

###############################################################################
# TIER 2 - DB Load Balancer (HAProxy)
###############################################################################

resource "aws_instance" "db_lb" {
  ami                    = data.aws_ami.ubuntu2404.id
  instance_type          = var.lb_instance_type
  subnet_id              = aws_subnet.private.id
  private_ip             = local.db_lb_ip
  key_name               = aws_key_pair.siwapp.key_name
  vpc_security_group_ids = [aws_security_group.db_lb.id]

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_size_gb
    delete_on_termination = true
    encrypted             = true
  }

  user_data = base64gzip(templatefile("${path.module}/templates/userdata-db-lb.sh.tpl", {
    script_content = file("${path.module}/scripts/invoice-db-lb.sh")
    hostname       = local.db_lb_hostname
    my_ip          = local.db_lb_ip
    db1_ip         = local.db1_ip
    db2_ip         = local.db2_ip
    db3_ip         = local.db3_ip
  }))


  # Wait for NAT Gateway + route table to be fully active before booting.
  depends_on = [
    aws_nat_gateway.nat,
    aws_route_table_association.private,
  ]

  tags = merge(local.common_tags, local.csw_label_tags, {
    Name     = local.db_lb_hostname
    Hostname = local.db_lb_hostname
    Role     = "db-loadbalancer"
    Tier     = "LoadBalancer"
  })
}

###############################################################################
# TIER 3 - Siwapp Application Nodes
###############################################################################

# -- App1 ----------------------------------------------------------------------
resource "aws_instance" "app1" {
  ami                    = data.aws_ami.ubuntu2404.id
  instance_type          = var.app_instance_type
  subnet_id              = aws_subnet.private.id
  private_ip             = local.app1_ip
  key_name               = aws_key_pair.siwapp.key_name
  vpc_security_group_ids = [aws_security_group.app_node.id]

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_size_gb
    delete_on_termination = true
    encrypted             = true
  }

  user_data = base64gzip(templatefile("${path.module}/templates/userdata-app-node.sh.tpl", {
    script_content = file("${path.module}/scripts/invoice-app1.sh")
    hostname       = local.app1_hostname
    my_ip          = local.app1_ip
    db_lb_ip       = local.db_lb_ip
  }))


  # Wait for NAT Gateway + route table to be fully active before booting.
  # Without this, user_data apt-get runs before NAT is routing, causing
  # "connection timed out" errors on us-east-1.ec2.archive.ubuntu.com.
  depends_on = [
    aws_nat_gateway.nat,
    aws_route_table_association.private,
  ]

  tags = merge(local.common_tags, local.csw_label_tags, {
    Name     = local.app1_hostname
    Hostname = local.app1_hostname
    Role     = "app-node"
    Tier     = "Application"
  })
}

# -- App2 ----------------------------------------------------------------------
resource "aws_instance" "app2" {
  ami                    = data.aws_ami.ubuntu2404.id
  instance_type          = var.app_instance_type
  subnet_id              = aws_subnet.private.id
  private_ip             = local.app2_ip
  key_name               = aws_key_pair.siwapp.key_name
  vpc_security_group_ids = [aws_security_group.app_node.id]

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_size_gb
    delete_on_termination = true
    encrypted             = true
  }

  user_data = base64gzip(templatefile("${path.module}/templates/userdata-app-node.sh.tpl", {
    script_content = file("${path.module}/scripts/invoice-app2.sh")
    hostname       = local.app2_hostname
    my_ip          = local.app2_ip
    db_lb_ip       = local.db_lb_ip
  }))


  # Wait for NAT Gateway + route table to be fully active before booting.
  # Without this, user_data apt-get runs before NAT is routing, causing
  # "connection timed out" errors on us-east-1.ec2.archive.ubuntu.com.
  depends_on = [
    aws_nat_gateway.nat,
    aws_route_table_association.private,
  ]

  tags = merge(local.common_tags, local.csw_label_tags, {
    Name     = local.app2_hostname
    Hostname = local.app2_hostname
    Role     = "app-node"
    Tier     = "Application"
  })
}

# -- App3 ----------------------------------------------------------------------
resource "aws_instance" "app3" {
  ami                    = data.aws_ami.ubuntu2404.id
  instance_type          = var.app_instance_type
  subnet_id              = aws_subnet.private.id
  private_ip             = local.app3_ip
  key_name               = aws_key_pair.siwapp.key_name
  vpc_security_group_ids = [aws_security_group.app_node.id]

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_size_gb
    delete_on_termination = true
    encrypted             = true
  }

  user_data = base64gzip(templatefile("${path.module}/templates/userdata-app-node.sh.tpl", {
    script_content = file("${path.module}/scripts/invoice-app3.sh")
    hostname       = local.app3_hostname
    my_ip          = local.app3_ip
    db_lb_ip       = local.db_lb_ip
  }))


  # Wait for NAT Gateway + route table to be fully active before booting.
  # Without this, user_data apt-get runs before NAT is routing, causing
  # "connection timed out" errors on us-east-1.ec2.archive.ubuntu.com.
  depends_on = [
    aws_nat_gateway.nat,
    aws_route_table_association.private,
  ]

  tags = merge(local.common_tags, local.csw_label_tags, {
    Name     = local.app3_hostname
    Hostname = local.app3_hostname
    Role     = "app-node"
    Tier     = "Application"
  })
}

###############################################################################
# TIER 4 - App Load Balancer (HAProxy, PUBLIC subnet)
###############################################################################

resource "aws_instance" "app_lb" {
  ami                    = data.aws_ami.ubuntu2404.id
  instance_type          = var.lb_instance_type
  subnet_id              = aws_subnet.public.id
  private_ip             = local.app_lb_ip
  key_name               = aws_key_pair.siwapp.key_name
  vpc_security_group_ids = [aws_security_group.app_lb.id]

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_size_gb
    delete_on_termination = true
    encrypted             = true
  }

  # Note: app_lb_public_ip is set to the private IP as a placeholder during
  # first boot; the EIP is associated after instance creation.
  # The SSL SAN will reflect the EIP in the output - re-run install if needed.
  user_data = base64gzip(templatefile("${path.module}/templates/userdata-app-lb.sh.tpl", {
    script_content   = file("${path.module}/scripts/invoice-app-lb.sh")
    hostname         = local.app_lb_hostname
    app_lb_public_ip = local.app_lb_ip # EIP assigned post-boot; see README
    app_lb_fqdn      = local.app_lb_fqdn
    app1_ip          = local.app1_ip
    app2_ip          = local.app2_ip
    app3_ip          = local.app3_ip
  }))

  tags = merge(local.common_tags, local.csw_label_tags, {
    Name     = local.app_lb_hostname
    Hostname = local.app_lb_hostname
    Role     = "app-loadbalancer"
    Tier     = "LoadBalancer"
  })
}

###############################################################################
# TIER 5 - Traffic Generator Client (private subnet)
###############################################################################

resource "aws_instance" "client" {
  ami                    = data.aws_ami.ubuntu2404.id
  instance_type          = var.client_instance_type
  subnet_id              = aws_subnet.private.id
  private_ip             = local.client_ip
  key_name               = aws_key_pair.siwapp.key_name
  vpc_security_group_ids = [aws_security_group.client.id]

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_size_gb
    delete_on_termination = true
    encrypted             = true
  }

  user_data = base64gzip(templatefile("${path.module}/templates/userdata-client.sh.tpl", {
    script_content        = file("${path.module}/scripts/invoice-client.sh")
    traffic_gen_content   = file("${path.module}/scripts/siwapp_client_generate_traffic.sh")
    hostname              = local.client_hostname
    my_ip                 = local.client_ip
    app_lb_eip            = aws_eip.app_lb.public_ip
    app_lb_private_ip     = local.app_lb_ip
    traffic_cron_schedule = var.traffic_cron_schedule
  }))

  # Wait for EIP, NAT Gateway + route table to be fully active before booting.
  depends_on = [
    aws_eip.app_lb,
    aws_nat_gateway.nat,
    aws_route_table_association.private,
  ]

  tags = merge(local.common_tags, local.csw_label_tags, {
    Name     = local.client_hostname
    Hostname = local.client_hostname
    Role     = "traffic-generator"
    Tier     = "Client"
  })
}
