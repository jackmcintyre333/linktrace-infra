# One public subnet in one AZ, no NAT gateway (~$33/month saved). The node
# reaches the internet through its own public IPv4 and accepts no inbound
# traffic at all: shell access is SSM Session Manager, users come in through
# the outbound Cloudflare Tunnel.
resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = var.name }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = var.name }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.public_subnet_cidr
  availability_zone       = var.availability_zone
  map_public_ip_on_launch = false # the launch template asks for one explicitly

  tags = { Name = "${var.name}-public-${var.availability_zone}" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name}-public" }
}

resource "aws_route" "internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# Free: S3 traffic (backups, state) skips the public internet.
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.public.id]

  tags = { Name = "${var.name}-s3" }
}

# The default security group must not allow anything.
resource "aws_default_security_group" "default" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name}-default-locked" }
}

resource "aws_security_group" "node" {
  name        = "${var.name}-node"
  description = "LinkTrace node: no inbound, all outbound"
  vpc_id      = aws_vpc.this.id

  tags = { Name = "${var.name}-node" }
}

resource "aws_vpc_security_group_egress_rule" "node_all_ipv4" {
  security_group_id = aws_security_group.node.id
  description       = "All outbound (package repos, GHCR, GitHub, AWS APIs, Cloudflare)"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}
