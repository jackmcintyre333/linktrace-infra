data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
}

# Latest Amazon Linux 2023 for Graviton. A new AMI shows up as a launch
# template change in the next plan; applying it rolls the node (patching).
data "aws_ssm_parameter" "al2023_arm64" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

############################################################################
# Node IAM role (pods use it too, through IMDS with hop limit 2)
############################################################################
data "aws_iam_policy_document" "node_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "node" {
  name                 = "${var.name}-node"
  assume_role_policy   = data.aws_iam_policy_document.node_trust.json
  permissions_boundary = var.permissions_boundary_arn
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.node.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "cloudwatch_agent" {
  role       = aws_iam_role.node.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/CloudWatchAgentServerPolicy"
}

data "aws_iam_policy_document" "node" {
  statement {
    sid       = "ReadOwnParameters"
    effect    = "Allow"
    actions   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"]
    resources = ["arn:${local.partition}:ssm:${var.region}:${local.account_id}:parameter${var.ssm_prefix}/*"]
  }

  statement {
    sid       = "DecryptViaSsm"
    effect    = "Allow"
    actions   = ["kms:Decrypt"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["ssm.${var.region}.amazonaws.com"]
    }
  }

  statement {
    sid       = "DescribeVolumes"
    effect    = "Allow"
    actions   = ["ec2:DescribeVolumes"]
    resources = ["*"]
  }

  statement {
    sid       = "AttachDataVolume"
    effect    = "Allow"
    actions   = ["ec2:AttachVolume"]
    resources = ["arn:${local.partition}:ec2:${var.region}:${local.account_id}:volume/*"]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Name"
      values   = ["${var.name}-data"]
    }
  }

  statement {
    sid       = "AttachToNode"
    effect    = "Allow"
    actions   = ["ec2:AttachVolume"]
    resources = ["arn:${local.partition}:ec2:${var.region}:${local.account_id}:instance/*"]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Name"
      values   = ["${var.name}-node"]
    }
  }

  statement {
    sid       = "BackupBucketList"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [var.backup_bucket_arn]
  }

  statement {
    sid       = "BackupBucketObjects"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${var.backup_bucket_arn}/*"]
  }

  statement {
    sid    = "ShipLogs"
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogStreams",
    ]
    resources = [
      "arn:${local.partition}:logs:${var.region}:${local.account_id}:log-group:${var.log_group_prefix}/*",
      "arn:${local.partition}:logs:${var.region}:${local.account_id}:log-group:${var.log_group_prefix}/*:log-stream:*",
    ]
  }
}

resource "aws_iam_role_policy" "node" {
  name   = "${var.name}-node"
  role   = aws_iam_role.node.id
  policy = data.aws_iam_policy_document.node.json
}

resource "aws_iam_instance_profile" "node" {
  name = "${var.name}-node"
  role = aws_iam_role.node.name
}

############################################################################
# Launch template + one-instance ASG
############################################################################
resource "aws_launch_template" "node" {
  name                   = "${var.name}-node"
  description            = "LinkTrace k3s node (AL2023 arm64)"
  image_id               = data.aws_ssm_parameter.al2023_arm64.insecure_value
  instance_type          = var.instance_type
  update_default_version = true

  iam_instance_profile {
    arn = aws_iam_instance_profile.node.arn
  }

  network_interfaces {
    associate_public_ip_address = true # no NAT: the node needs its own IPv4 for egress
    delete_on_termination       = true
    security_groups             = [var.security_group_id]
  }

  # T4g defaults to "unlimited", which can bill CPU-credit surplus. "standard"
  # throttles instead: never a surprise charge.
  credit_specification {
    cpu_credits = "standard"
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 2          # pods (ESO, Fluent Bit, backups) use the node role; app pods are blocked by the gitops no-instance-metadata NetworkPolicy
    instance_metadata_tags      = "disabled"
  }

  block_device_mappings {
    device_name = "/dev/xvda"

    ebs {
      volume_size           = var.root_volume_size_gb
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  monitoring {
    enabled = false # basic (free) 5-minute metrics
  }

  user_data = base64encode(templatefile("${path.module}/user_data.sh.tftpl", {
    region         = var.region
    data_volume_id = var.data_volume_id
    infra_repo     = var.infra_repo_url
    ssm_prefix     = var.ssm_prefix
  }))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${var.name}-node" }
  }

  tag_specifications {
    resource_type = "volume"
    tags          = { Name = "${var.name}-node-root" }
  }

  tags = { Name = "${var.name}-node" }
}

resource "aws_autoscaling_group" "node" {
  name                      = "${var.name}-node"
  min_size                  = 0
  max_size                  = var.max_nodes
  desired_capacity          = 1
  vpc_zone_identifier       = [var.subnet_id]
  health_check_type         = "EC2"
  health_check_grace_period = 300
  default_cooldown          = 60

  launch_template {
    id      = aws_launch_template.node.id
    version = aws_launch_template.node.latest_version
  }

  # A changed launch template (new AMI, user-data, size) replaces the node.
  # The data volume and Argo CD make that a 3-5 minute blip, not a migration.
  instance_refresh {
    strategy = "Rolling"

    preferences {
      min_healthy_percentage = 0
    }
  }

  tag {
    key                 = "Name"
    value               = "${var.name}-node"
    propagate_at_launch = true
  }

  lifecycle {
    # The overnight schedule owns desired capacity.
    ignore_changes = [desired_capacity]
  }
}

############################################################################
# Overnight scale-to-zero (Q32)
############################################################################
resource "aws_autoscaling_schedule" "scale_down" {
  count = var.schedule_enabled ? 1 : 0

  scheduled_action_name  = "scale-down"
  autoscaling_group_name = aws_autoscaling_group.node.name
  min_size               = 0
  max_size               = var.max_nodes
  desired_capacity       = 0
  recurrence             = var.schedule_down_cron
  time_zone              = var.schedule_time_zone
}

resource "aws_autoscaling_schedule" "scale_up" {
  count = var.schedule_enabled ? 1 : 0

  scheduled_action_name  = "scale-up"
  autoscaling_group_name = aws_autoscaling_group.node.name
  min_size               = 0
  max_size               = var.max_nodes
  desired_capacity       = 1
  recurrence             = var.schedule_up_cron
  time_zone              = var.schedule_time_zone
}
