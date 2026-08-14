##############################################################################
# Environment composition.
#
# This file is intentionally identical across dev/staging/prod - every
# behavioural difference between environments comes from terraform.tfvars.
# If you change it here, change it in the other two environments too.
##############################################################################

data "aws_caller_identity" "current" {}

locals {
  name = "${var.project}-${var.environment}"

  tags = {
    Environment = var.environment
    Project     = var.project
  }
}

########################################
# Encryption keys
########################################

module "kms_data" {
  source = "../../modules/kms"

  name        = "${local.name}-data"
  description = "Encrypts EBS volumes, RDS storage and the database master secret for ${local.name}"

  service_principals = [
    "rds.amazonaws.com",
    "secretsmanager.amazonaws.com",
  ]

  tags = merge(local.tags, { Component = "encryption" })
}

module "kms_observability" {
  source = "../../modules/kms"

  name        = "${local.name}-observability"
  description = "Encrypts CloudWatch log groups and the alarm topic for ${local.name}"

  service_principals = [
    "logs.${var.aws_region}.amazonaws.com",
    "cloudwatch.amazonaws.com",
    "sns.amazonaws.com",
  ]

  tags = merge(local.tags, { Component = "encryption" })
}

########################################
# Alerting
########################################

resource "aws_sns_topic" "alerts" {
  name              = "${local.name}-alerts"
  kms_master_key_id = module.kms_observability.key_arn

  tags = merge(local.tags, { Component = "alerting" })
}

data "aws_iam_policy_document" "alerts" {
  statement {
    sid    = "AllowCloudWatchAlarmsToPublish"
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }

    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }

  statement {
    sid    = "AllowAccountOwnerFullAccess"
    effect = "Allow"

    principals {
      type        = "AWS"
      identifiers = [data.aws_caller_identity.current.account_id]
    }

    actions = [
      "sns:Subscribe",
      "sns:SetTopicAttributes",
      "sns:GetTopicAttributes",
      "sns:ListSubscriptionsByTopic",
      "sns:Publish",
    ]

    resources = [aws_sns_topic.alerts.arn]
  }
}

resource "aws_sns_topic_policy" "alerts" {
  arn    = aws_sns_topic.alerts.arn
  policy = data.aws_iam_policy_document.alerts.json
}

resource "aws_sns_topic_subscription" "alerts_email" {
  count = var.alert_email != "" ? 1 : 0

  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

########################################
# Network
########################################

module "vpc" {
  source = "../../modules/vpc"

  name       = local.name
  cidr_block = var.vpc_cidr
  az_count   = var.az_count

  enable_nat_gateway = true
  single_nat_gateway = var.single_nat_gateway

  enable_s3_endpoint   = true
  enable_ssm_endpoints = var.enable_ssm_endpoints

  enable_flow_logs         = true
  flow_logs_retention_days = var.flow_logs_retention_days
  flow_logs_kms_key_arn    = module.kms_observability.key_arn

  tags = local.tags
}

########################################
# Application instance (private subnet)
########################################

module "app_server" {
  source = "../../modules/ec2"

  name        = "${local.name}-app"
  environment = var.environment

  vpc_id    = module.vpc.vpc_id
  subnet_id = module.vpc.private_subnet_ids[0]

  instance_type    = var.instance_type
  ami_id           = var.ami_id
  ubuntu_version   = "24.04"
  ubuntu_codename  = "noble"
  root_volume_size = var.root_volume_size
  kms_key_arn      = module.kms_data.key_arn

  # No public IP and no SSH key: the instance sits in a private subnet and is
  # reached through SSM Session Manager.
  associate_public_ip = false
  ingress_rules       = var.app_ingress_rules

  enable_termination_protection = var.enable_termination_protection
  enable_detailed_monitoring    = true

  log_retention_days = var.app_log_retention_days
  log_kms_key_arn    = module.kms_observability.key_arn
  alarm_actions      = [aws_sns_topic.alerts.arn]

  tags = merge(local.tags, { Component = "application" })
}

########################################
# Database (private subnets)
########################################

module "database" {
  source = "../../modules/rds"

  name       = "${local.name}-db"
  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnet_ids

  engine                 = "postgres"
  engine_version         = var.db_engine_version
  parameter_group_family = var.db_parameter_group_family
  instance_class         = var.db_instance_class
  database_name          = var.db_name

  allocated_storage     = var.db_allocated_storage
  max_allocated_storage = var.db_max_allocated_storage
  kms_key_arn           = module.kms_data.key_arn
  secret_kms_key_arn    = module.kms_data.key_arn

  # The application instance is the only thing allowed to reach 5432.
  allowed_security_group_ids = [module.app_server.security_group_id]

  multi_az                     = var.db_multi_az
  backup_retention_period      = var.db_backup_retention_period
  deletion_protection          = var.db_deletion_protection
  skip_final_snapshot          = var.db_skip_final_snapshot
  apply_immediately            = var.db_apply_immediately
  monitoring_interval          = var.db_monitoring_interval
  performance_insights_enabled = var.db_performance_insights_enabled

  alarm_actions = [aws_sns_topic.alerts.arn]

  tags = merge(local.tags, { Component = "database" })
}
