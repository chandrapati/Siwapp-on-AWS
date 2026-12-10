###############################################################################
# vpc.tf - VPC, Subnets, Internet Gateway, NAT Gateway, Route Tables
# IPv6 is explicitly disabled - NAT Gateway is IPv4 only.
###############################################################################

# -- VPC -----------------------------------------------------------------------
resource "aws_vpc" "siwapp" {
  cidr_block                       = var.vpc_cidr
  enable_dns_support               = true
  enable_dns_hostnames             = true
  assign_generated_ipv6_cidr_block = false # disable IPv6 on VPC

  tags = merge(local.common_tags, local.csw_label_tags, { Name = "siwapp-vpc" })
}

# -- Internet Gateway ----------------------------------------------------------
resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.siwapp.id
  tags   = merge(local.common_tags, { Name = "siwapp-igw" })
}

# -- Public Subnet (App LB) ----------------------------------------------------
resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.siwapp.id
  cidr_block              = var.public_subnet_cidr
  availability_zone       = var.availability_zone
  map_public_ip_on_launch = true
  ipv6_native             = false # IPv4 only

  tags = merge(local.common_tags, { Name = "siwapp-public-subnet" })
}

# -- Private Subnet (App nodes, DB LB, DB nodes) -------------------------------
resource "aws_subnet" "private" {
  vpc_id            = aws_vpc.siwapp.id
  cidr_block        = var.private_subnet_cidr
  availability_zone = var.availability_zone
  ipv6_native       = false # IPv4 only

  tags = merge(local.common_tags, { Name = "siwapp-private-subnet" })
}

# -- Elastic IP for NAT Gateway ------------------------------------------------
resource "aws_eip" "nat" {
  domain = "vpc"
  tags   = merge(local.common_tags, { Name = "siwapp-nat-eip" })
}

# -- NAT Gateway (private subnet outbound internet for apt/git/etc.) -----------
resource "aws_nat_gateway" "nat" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public.id

  tags = merge(local.common_tags, { Name = "siwapp-nat-gw" })

  depends_on = [aws_internet_gateway.igw]
}

# -- Public Route Table --------------------------------------------------------
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.siwapp.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = merge(local.common_tags, { Name = "siwapp-public-rt" })
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# -- Private Route Table -------------------------------------------------------
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.siwapp.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.nat.id
  }

  tags = merge(local.common_tags, { Name = "siwapp-private-rt" })
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}
