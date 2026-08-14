data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition

  # One long-lived branch per environment: dev → dev, staging → staging,
  # prod → main. This map is the single source of truth for that mapping on the
  # AWS side; the workflows carry the same mapping on the GitHub side.
  environment_branches = {
    for env in var.environments : env => lookup(var.environment_branches, env, env)
  }

  # Two roles per environment, split by what they are allowed to do:
  #
  #   plan  - assumable from any PR, and from the environment branches so the
  #           scheduled drift check can run. Read-only on infrastructure, so a
  #           workflow edit in an untrusted PR cannot change anything.
  #   apply - assumable only by a job that declares `environment: <env>` AND was
  #           triggered on that environment's branch. GitHub puts the environment
  #           claim in the token only after the environment's approval rules pass,
  #           so AWS itself enforces the prod gate.
  plan_subjects = {
    for env in var.environments : env => concat(
      ["repo:${var.github_repository}:pull_request"],
      [for branch in values(local.environment_branches) : "repo:${var.github_repository}:ref:refs/heads/${branch}"],
    )
  }

  apply_subjects = {
    for env in var.environments : env => [
      "repo:${var.github_repository}:environment:${env}",
    ]
  }

  apply_refs = {
    for env in var.environments : env => ["refs/heads/${local.environment_branches[env]}"]
  }
}

########################################
# State encryption key
########################################

module "state_kms" {
  source = "../modules/kms"

  name        = "${var.project}-terraform-state"
  description = "Encrypts Terraform state objects and the lock table"

  service_principals = [
    "s3.amazonaws.com",
    "dynamodb.amazonaws.com",
  ]

  deletion_window_in_days = 30
  enable_key_rotation     = true

  tags = { Component = "terraform-state" }
}

########################################
# State bucket
########################################

resource "aws_s3_bucket" "state" {
  bucket = var.state_bucket_name

  tags = { Name = var.state_bucket_name }

  # State is the record of everything that exists. Deleting it is never routine.
  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = module.state_kms.key_arn
    }

    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "expire-noncurrent-state-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_retention_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

data "aws_iam_policy_document" "state_bucket" {
  statement {
    sid    = "DenyInsecureTransport"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    actions = ["s3:*"]

    resources = [
      aws_s3_bucket.state.arn,
      "${aws_s3_bucket.state.arn}/*",
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }

  statement {
    sid    = "DenyUnencryptedObjectUploads"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.state.arn}/*"]

    condition {
      test     = "StringNotEquals"
      variable = "s3:x-amz-server-side-encryption"
      values   = ["aws:kms"]
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = data.aws_iam_policy_document.state_bucket.json

  depends_on = [aws_s3_bucket_public_access_block.state]
}

########################################
# Lock table
########################################

resource "aws_dynamodb_table" "lock" {
  name         = var.lock_table_name
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "LockID"

  attribute {
    name = "LockID"
    type = "S"
  }

  server_side_encryption {
    enabled     = true
    kms_key_arn = module.state_kms.key_arn
  }

  point_in_time_recovery {
    enabled = true
  }

  tags = { Name = var.lock_table_name }

  lifecycle {
    prevent_destroy = true
  }
}

########################################
# GitHub OIDC provider
########################################

resource "aws_iam_openid_connect_provider" "github" {
  count = var.create_oidc_provider ? 1 : 0

  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = var.github_oidc_thumbprints

  tags = { Name = "github-actions" }
}

data "aws_iam_openid_connect_provider" "github" {
  count = var.create_oidc_provider ? 0 : 1

  url = "https://token.actions.githubusercontent.com"
}

locals {
  oidc_provider_arn = var.create_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : data.aws_iam_openid_connect_provider.github[0].arn
}

########################################
# Provisioning permissions
########################################

data "aws_iam_policy_document" "terraform_provisioning" {
  statement {
    sid    = "NetworkAndCompute"
    effect = "Allow"

    actions = [
      "ec2:*",
      "elasticloadbalancing:*",
      "autoscaling:*",
    ]

    resources = ["*"]
  }

  statement {
    sid    = "Database"
    effect = "Allow"

    actions = [
      "rds:*",
      "secretsmanager:DescribeSecret",
      "secretsmanager:GetSecretValue",
      "secretsmanager:ListSecrets",
      "secretsmanager:TagResource",
    ]

    resources = ["*"]
  }

  statement {
    sid    = "ObservabilityAndKeys"
    effect = "Allow"

    actions = [
      "cloudwatch:*",
      "logs:*",
      "sns:*",
      "kms:CreateKey",
      "kms:CreateAlias",
      "kms:DeleteAlias",
      "kms:Describe*",
      "kms:Get*",
      "kms:List*",
      "kms:Put*",
      "kms:TagResource",
      "kms:UntagResource",
      "kms:ScheduleKeyDeletion",
      "kms:CancelKeyDeletion",
      "kms:EnableKeyRotation",
      "kms:CreateGrant",
      "ssm:GetParameter",
      "ssm:GetParameters",
      "ssm:DescribeParameters",
    ]

    resources = ["*"]
  }

  # Terraform must manage service roles (instance profiles, RDS monitoring,
  # flow logs) - but only roles, never users or long-lived credentials.
  statement {
    sid    = "ServiceRoles"
    effect = "Allow"

    actions = [
      "iam:CreateRole",
      "iam:DeleteRole",
      "iam:GetRole",
      "iam:ListRoles",
      "iam:UpdateRole",
      "iam:UpdateAssumeRolePolicy",
      "iam:PassRole",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:GetRolePolicy",
      "iam:ListRolePolicies",
      "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole",
      "iam:CreateInstanceProfile",
      "iam:DeleteInstanceProfile",
      "iam:GetInstanceProfile",
      "iam:AddRoleToInstanceProfile",
      "iam:RemoveRoleFromInstanceProfile",
      "iam:CreateServiceLinkedRole",
      "iam:CreatePolicy",
      "iam:DeletePolicy",
      "iam:GetPolicy",
      "iam:GetPolicyVersion",
      "iam:ListPolicyVersions",
      "iam:CreatePolicyVersion",
      "iam:DeletePolicyVersion",
    ]

    resources = ["*"]
  }

  # Guardrails. Even with the broad grants above, the pipeline cannot mint users
  # or access keys, touch the OIDC trust chain, or edit its own roles - so a
  # compromised workflow cannot escalate beyond what it already has.
  statement {
    sid    = "DenyPrivilegeEscalation"
    effect = "Deny"

    actions = [
      "iam:CreateUser",
      "iam:CreateAccessKey",
      "iam:CreateLoginProfile",
      "iam:UpdateLoginProfile",
      "iam:AttachUserPolicy",
      "iam:PutUserPolicy",
      "iam:CreateSAMLProvider",
      "iam:UpdateSAMLProvider",
      "iam:CreateOpenIDConnectProvider",
      "iam:UpdateOpenIDConnectProviderThumbprint",
      "iam:DeleteOpenIDConnectProvider",
      "organizations:*",
      "account:*",
    ]

    resources = ["*"]
  }

  statement {
    sid    = "DenySelfModification"
    effect = "Deny"

    actions = [
      "iam:*Role*",
      "iam:*Policy*",
    ]

    resources = [
      "arn:${local.partition}:iam::${local.account_id}:role/${var.project}-gha-terraform-*",
    ]
  }

  statement {
    sid    = "ProtectStateBackend"
    effect = "Deny"

    actions = [
      "s3:DeleteBucket",
      "s3:PutBucketPolicy",
      "s3:PutBucketVersioning",
      "dynamodb:DeleteTable",
    ]

    resources = [
      aws_s3_bucket.state.arn,
      aws_dynamodb_table.lock.arn,
    ]
  }
}

resource "aws_iam_policy" "terraform_provisioning" {
  name        = "${var.project}-terraform-provisioning"
  description = "Permissions the Terraform pipeline needs, minus the paths that would let it escalate"
  policy      = data.aws_iam_policy_document.terraform_provisioning.json
}

########################################
# One CI role per environment
########################################

# Read-only role used by terraform-plan.yml on pull requests.
module "github_actions_plan_role" {
  source   = "../modules/iam"
  for_each = toset(var.environments)

  name              = "${var.project}-gha-terraform-${each.key}-plan"
  oidc_provider_arn = local.oidc_provider_arn
  allowed_subjects  = local.plan_subjects[each.key]

  # Plan still reads state and takes the DynamoDB lock, so it needs write access
  # to this environment's state prefix - but nothing beyond ReadOnlyAccess on the
  # infrastructure itself.
  state_bucket_arn   = aws_s3_bucket.state.arn
  state_key_prefixes = ["${each.key}/*"]
  lock_table_arn     = aws_dynamodb_table.lock.arn
  state_kms_key_arn  = module.state_kms.key_arn

  managed_policy_arns = ["arn:${local.partition}:iam::aws:policy/ReadOnlyAccess"]

  max_session_duration = 3600

  tags = {
    Environment = each.key
    Capability  = "plan"
  }
}

# Write role used by terraform-apply.yml, gated by the GitHub Environment.
module "github_actions_apply_role" {
  source   = "../modules/iam"
  for_each = toset(var.environments)

  name              = "${var.project}-gha-terraform-${each.key}-apply"
  oidc_provider_arn = local.oidc_provider_arn
  allowed_subjects  = local.apply_subjects[each.key]
  allowed_refs      = local.apply_refs[each.key]

  state_bucket_arn   = aws_s3_bucket.state.arn
  state_key_prefixes = ["${each.key}/*"]
  lock_table_arn     = aws_dynamodb_table.lock.arn
  state_kms_key_arn  = module.state_kms.key_arn

  managed_policy_arns = [aws_iam_policy.terraform_provisioning.arn]

  permissions_boundary_arn = each.key == "prod" ? var.prod_permissions_boundary_arn : ""
  max_session_duration     = 3600

  tags = {
    Environment = each.key
    Capability  = "apply"
  }
}
