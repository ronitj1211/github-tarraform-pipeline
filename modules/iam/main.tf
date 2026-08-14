data "aws_iam_policy_document" "assume_role" {
  statement {
    sid     = "GitHubActionsWebIdentity"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [var.oidc_provider_arn]
    }

    # Audience must be AWS STS - without this the role would accept tokens
    # GitHub minted for some other service.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    # Subject pins which repository, branch or environment may assume the role.
    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = var.allowed_subjects
    }

    # Second, independent pin on the branch. With one environment per branch this
    # is what stops a job that legitimately reached `environment: prod` from
    # having been triggered by a push to some other branch.
    dynamic "condition" {
      for_each = length(var.allowed_refs) > 0 ? [1] : []

      content {
        test     = "StringLike"
        variable = "token.actions.githubusercontent.com:ref"
        values   = var.allowed_refs
      }
    }
  }
}

resource "aws_iam_role" "this" {
  name                 = var.name
  description          = "Assumed by GitHub Actions via OIDC to run Terraform"
  assume_role_policy   = data.aws_iam_policy_document.assume_role.json
  max_session_duration = var.max_session_duration
  permissions_boundary = var.permissions_boundary_arn != "" ? var.permissions_boundary_arn : null

  tags = merge(var.tags, { Name = var.name })
}

# Remote state access: list the bucket, read/write only this environment's keys,
# and take the DynamoDB lock.
data "aws_iam_policy_document" "state" {
  statement {
    sid       = "ListStateBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket", "s3:GetBucketVersioning"]
    resources = [var.state_bucket_arn]
  }

  statement {
    sid    = "ReadWriteStateObjects"
    effect = "Allow"

    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:GetObjectVersion",
    ]

    resources = [for prefix in var.state_key_prefixes : "${var.state_bucket_arn}/${prefix}"]
  }

  statement {
    sid    = "StateLock"
    effect = "Allow"

    actions = [
      "dynamodb:GetItem",
      "dynamodb:PutItem",
      "dynamodb:DeleteItem",
      "dynamodb:DescribeTable",
    ]

    resources = [var.lock_table_arn]
  }

  dynamic "statement" {
    for_each = var.state_kms_key_arn != "" ? [1] : []

    content {
      sid    = "StateEncryption"
      effect = "Allow"

      actions = [
        "kms:Encrypt",
        "kms:Decrypt",
        "kms:ReEncrypt*",
        "kms:GenerateDataKey*",
        "kms:DescribeKey",
      ]

      resources = [var.state_kms_key_arn]
    }
  }
}

resource "aws_iam_role_policy" "state" {
  name   = "terraform-remote-state"
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.state.json
}

resource "aws_iam_role_policy_attachment" "managed" {
  for_each = toset(var.managed_policy_arns)

  role       = aws_iam_role.this.name
  policy_arn = each.value
}

resource "aws_iam_role_policy" "inline" {
  for_each = var.inline_policies

  name   = each.key
  role   = aws_iam_role.this.id
  policy = each.value
}
