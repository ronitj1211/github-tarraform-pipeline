data "aws_region" "current" {}

# Canonical's official AMI publisher account. Hardcoded on purpose: matching by
# owner alias alone would let any account publishing a similar name win.
locals {
  canonical_owner_id = "099720109477"

  log_group_name = "/aws/ec2/${var.name}"

  ami_id = var.ami_id != "" ? var.ami_id : data.aws_ami.ubuntu[0].id

  user_data = var.user_data != "" ? var.user_data : templatefile("${path.module}/templates/user_data.sh.tftpl", {
    hostname       = var.name
    environment    = var.environment
    ubuntu_version = var.ubuntu_version
    cw_arch        = var.architecture
    log_group_name = local.log_group_name
  })

  tags = merge(var.tags, { Module = "ec2" })
}

data "aws_ami" "ubuntu" {
  count = var.ami_id == "" ? 1 : 0

  most_recent = true
  owners      = [local.canonical_owner_id]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd*/ubuntu-${var.ubuntu_codename}-${var.ubuntu_version}-${var.architecture}-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }

  filter {
    name   = "root-device-type"
    values = ["ebs"]
  }

  filter {
    name   = "state"
    values = ["available"]
  }
}

########################################
# Security group
########################################

resource "aws_security_group" "this" {
  name        = "${var.name}-ec2"
  description = "Security group for the ${var.name} EC2 instance"
  vpc_id      = var.vpc_id

  tags = merge(local.tags, { Name = "${var.name}-ec2" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "cidr" {
  for_each = {
    for idx, rule in var.ingress_rules : tostring(idx) => rule
    if rule.cidr_ipv4 != null
  }

  security_group_id = aws_security_group.this.id
  description       = each.value.description
  cidr_ipv4         = each.value.cidr_ipv4
  from_port         = each.value.from_port
  to_port           = each.value.to_port
  ip_protocol       = each.value.ip_protocol
}

resource "aws_vpc_security_group_ingress_rule" "sg" {
  for_each = {
    for idx, rule in var.ingress_rules : tostring(idx) => rule
    if rule.source_security_group_id != null
  }

  security_group_id            = aws_security_group.this.id
  description                  = each.value.description
  referenced_security_group_id = each.value.source_security_group_id
  from_port                    = each.value.from_port
  to_port                      = each.value.to_port
  ip_protocol                  = each.value.ip_protocol
}

resource "aws_vpc_security_group_egress_rule" "this" {
  for_each = toset(var.egress_cidr_blocks)

  security_group_id = aws_security_group.this.id
  description       = "Outbound to ${each.value}"
  cidr_ipv4         = each.value
  ip_protocol       = "-1"
}

########################################
# Instance profile
########################################

data "aws_iam_policy_document" "assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "this" {
  name                 = "${var.name}-ec2"
  assume_role_policy   = data.aws_iam_policy_document.assume.json
  max_session_duration = 3600

  tags = local.tags
}

# Session Manager access. This is what replaces SSH: no port 22, no key pairs,
# and every session is auditable in CloudTrail.
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.this.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "cloudwatch_agent" {
  role       = aws_iam_role.this.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

resource "aws_iam_role_policy_attachment" "additional" {
  for_each = toset(var.additional_policy_arns)

  role       = aws_iam_role.this.name
  policy_arn = each.value
}

resource "aws_iam_instance_profile" "this" {
  name = "${var.name}-ec2"
  role = aws_iam_role.this.name

  tags = local.tags
}

########################################
# Logs
########################################

resource "aws_cloudwatch_log_group" "this" {
  name              = local.log_group_name
  retention_in_days = var.log_retention_days
  kms_key_id        = var.log_kms_key_arn != "" ? var.log_kms_key_arn : null

  tags = local.tags
}

########################################
# Instance
########################################

resource "aws_instance" "this" {
  ami                         = local.ami_id
  instance_type               = var.instance_type
  subnet_id                   = var.subnet_id
  vpc_security_group_ids      = [aws_security_group.this.id]
  iam_instance_profile        = aws_iam_instance_profile.this.name
  key_name                    = var.key_name != "" ? var.key_name : null
  associate_public_ip_address = var.associate_public_ip
  monitoring                  = var.enable_detailed_monitoring
  ebs_optimized               = true
  disable_api_termination     = var.enable_termination_protection

  user_data = local.user_data

  # A cloud-init edit alone must not destroy a running instance. Roll the change
  # out by tainting the instance deliberately, or move to an ASG + launch template.
  user_data_replace_on_change = false

  # IMDSv2 only - blocks the SSRF-to-credential-theft path that IMDSv1 allows.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "enabled"
  }

  root_block_device {
    volume_size           = var.root_volume_size
    volume_type           = var.root_volume_type
    iops                  = var.root_volume_type == "gp3" ? var.root_volume_iops : null
    throughput            = var.root_volume_type == "gp3" ? var.root_volume_throughput : null
    encrypted             = true
    kms_key_id            = var.kms_key_arn != "" ? var.kms_key_arn : null
    delete_on_termination = true

    tags = merge(local.tags, { Name = "${var.name}-root" })
  }

  tags = merge(local.tags, { Name = var.name })

  lifecycle {
    # A newer Ubuntu AMI appearing upstream must not silently replace the
    # instance on an unrelated apply. Bump ami_id explicitly to rebuild.
    ignore_changes = [ami]
  }
}

resource "aws_eip" "this" {
  count = var.associate_public_ip ? 1 : 0

  instance = aws_instance.this.id
  domain   = "vpc"

  tags = merge(local.tags, { Name = "${var.name}-eip" })
}

########################################
# Alarms
########################################

resource "aws_cloudwatch_metric_alarm" "status_check" {
  alarm_name          = "${var.name}-status-check-failed"
  alarm_description   = "EC2 or hypervisor status check failing for ${var.name}"
  namespace           = "AWS/EC2"
  metric_name         = "StatusCheckFailed"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "breaching"

  dimensions = { InstanceId = aws_instance.this.id }

  alarm_actions = var.alarm_actions
  ok_actions    = var.alarm_actions

  tags = local.tags
}

resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  alarm_name          = "${var.name}-cpu-high"
  alarm_description   = "CPU above ${var.cpu_alarm_threshold}% for 15 minutes on ${var.name}"
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 3
  threshold           = var.cpu_alarm_threshold
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"

  dimensions = { InstanceId = aws_instance.this.id }

  alarm_actions = var.alarm_actions
  ok_actions    = var.alarm_actions

  tags = local.tags
}
