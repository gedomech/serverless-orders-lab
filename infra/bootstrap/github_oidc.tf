# ---- GitHub Actions -> AWS, without stored keys --------------------------------------------
# How it works, in one breath: a workflow job asks GitHub for a signed token (JWT) describing
# itself (repo, branch, environment...). AWS STS checks the signature against this OIDC provider
# and checks the token's "sub" against the role's trust policy. If both match, STS hands back
# credentials that expire in 1 hour. Nothing long-lived exists to leak.

locals {
  # Immutable format (repos created after 2026-07-15): repo:owner@123/name@456
  repo_ref   = var.github_repo_id != "" ? "${var.github_owner}@${var.github_owner_id}/${var.github_repo}@${var.github_repo_id}" : "${var.github_owner}/${var.github_repo}"
  sub_prefix = "repo:${local.repo_ref}"

  oidc_provider_arn = var.create_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : "arn:aws:iam::${var.account_id}:oidc-provider/token.actions.githubusercontent.com"

  # ARN building blocks, used to scope the deploy role to resources named orders-*
  p = "${var.app}-*"
  r = var.region
  a = var.account_id
}

resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_oidc_provider ? 1 : 0
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"] # the "aud" claim configure-aws-credentials requests
  # No thumbprint_list: AWS validates GitHub's certificate against its own trusted CAs.
}

# ============================== gha-plan (read-only) ==========================================
# Who may assume it: pull requests in YOUR repo, and pushes/schedules on main (drift check).
# Fork PRs get no OIDC token at all, so strangers can't use it.
data "aws_iam_policy_document" "plan_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values = [
        "${local.sub_prefix}:pull_request",
        "${local.sub_prefix}:ref:refs/heads/main",
      ]
    }
  }
}

resource "aws_iam_role" "plan" {
  name                 = "gha-plan"
  description          = "GitHub Actions: terraform plan and drift checks (read-only)"
  assume_role_policy   = data.aws_iam_policy_document.plan_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "plan_readonly" {
  role       = aws_iam_role.plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

# Plan also takes the state lock: it writes and deletes <key>.tflock next to the state file.
data "aws_iam_policy_document" "plan_state" {
  statement {
    sid       = "StateRead"
    actions   = ["s3:ListBucket", "s3:GetObject"]
    resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
  }
  statement {
    sid       = "StateLockOnly"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/*.tflock"]
  }
}

resource "aws_iam_role_policy" "plan_state" {
  name   = "terraform-state-lock"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.plan_state.json
}

# ============================== gha-deploy (scoped write) =====================================
# Who may assume it: ONLY a job that runs in the GitHub Environment with this account's name.
# GitHub enforces the Environment's rules first (main branch only, required reviewer for prod),
# so "the token says environment:prod" implies "a human approved it".
data "aws_iam_policy_document" "deploy_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["${local.sub_prefix}:environment:${var.env}"]
    }
  }
}

resource "aws_iam_role" "deploy" {
  name                 = "gha-deploy"
  description          = "GitHub Actions: terraform apply for ${var.app} in ${var.env}"
  assume_role_policy   = data.aws_iam_policy_document.deploy_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "deploy_readonly" {
  role       = aws_iam_role.deploy.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess" # Terraform refresh reads a lot; reads are harmless here
}

# Write access ONLY to resources whose names start with "orders-".
# If an apply fails with AccessDenied, read the action in the error and add exactly that:
# that's least privilege, learned one error at a time.
data "aws_iam_policy_document" "deploy" {
  statement {
    sid       = "StateReadWrite"
    actions   = ["s3:ListBucket", "s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
  }

  statement {
    sid     = "AppServices"
    actions = ["lambda:*", "states:*", "events:*", "dynamodb:*", "sqs:*"]
    resources = [
      "arn:aws:lambda:${local.r}:${local.a}:function:${local.p}",
      "arn:aws:states:${local.r}:${local.a}:stateMachine:${local.p}",
      "arn:aws:states:${local.r}:${local.a}:execution:${local.p}",
      "arn:aws:events:${local.r}:${local.a}:event-bus/${local.p}",
      "arn:aws:events:${local.r}:${local.a}:rule/${local.p}",
      "arn:aws:dynamodb:${local.r}:${local.a}:table/${local.p}",
      "arn:aws:sqs:${local.r}:${local.a}:${local.p}",
    ]
  }

  statement {
    sid     = "LogGroups"
    actions = ["logs:*"]
    resources = [
      "arn:aws:logs:${local.r}:${local.a}:log-group:/aws/lambda/${local.p}",
      "arn:aws:logs:${local.r}:${local.a}:log-group:/aws/vendedlogs/states/${local.p}",
      "arn:aws:logs:${local.r}:${local.a}:log-group:/aws/events/${local.p}",
    ]
  }

  statement {
    sid = "ActionsWithoutResourceScope"
    actions = [
      "states:ValidateStateMachineDefinition",
      "logs:DescribeLogGroups",
      "logs:PutResourcePolicy", "logs:DeleteResourcePolicy", "logs:DescribeResourcePolicies",
      "logs:CreateLogDelivery", "logs:GetLogDelivery", "logs:UpdateLogDelivery",
      "logs:DeleteLogDelivery", "logs:ListLogDeliveries",
    ]
    resources = ["*"]
  }

  # Roles for the app (Lambda, Step Functions, EventBridge) may be created ONLY with the
  # boundary attached. Even if someone writes "Action": "*" in an app role, the boundary caps it.
  statement {
    sid = "AppRolesMustHaveBoundary"
    actions = [
      "iam:CreateRole", "iam:PutRolePolicy", "iam:DeleteRolePolicy",
      "iam:AttachRolePolicy", "iam:DetachRolePolicy", "iam:PutRolePermissionsBoundary",
    ]
    resources = ["arn:aws:iam::${local.a}:role/${local.p}"]
    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.workload_boundary.arn]
    }
  }

  statement {
    sid = "AppRolesHousekeeping"
    actions = [
      "iam:GetRole", "iam:GetRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole", "iam:UpdateRole", "iam:UpdateAssumeRolePolicy",
      "iam:TagRole", "iam:UntagRole", "iam:DeleteRole",
    ]
    resources = ["arn:aws:iam::${local.a}:role/${local.p}"]
  }

  statement {
    sid       = "PassAppRolesToAppServicesOnly"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::${local.a}:role/${local.p}"]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["lambda.amazonaws.com", "states.amazonaws.com", "events.amazonaws.com"]
    }
  }

  statement {
    sid       = "NeverRemoveTheBoundary"
    effect    = "Deny"
    actions   = ["iam:DeleteRolePermissionsBoundary"]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "deploy" {
  name        = "gha-deploy-${var.app}"
  description = "Scoped write access for the ${var.app} pipeline"
  policy      = data.aws_iam_policy_document.deploy.json
}

resource "aws_iam_role_policy_attachment" "deploy" {
  role       = aws_iam_role.deploy.name
  policy_arn = aws_iam_policy.deploy.arn
}

# ============================== permissions boundary ==========================================
# The ceiling for every role the pipeline creates. A role's effective permissions are the
# INTERSECTION of its own policies and this boundary.
data "aws_iam_policy_document" "workload_boundary" {
  statement {
    sid     = "OwnLogGroups"
    actions = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
    resources = [
      "arn:aws:logs:${local.r}:${local.a}:log-group:/aws/lambda/${local.p}",
      "arn:aws:logs:${local.r}:${local.a}:log-group:/aws/vendedlogs/states/${local.p}",
    ]
  }
  statement {
    sid = "AccountLevelOnly" # these APIs have no resource-level permissions in IAM
    actions = [
      "logs:CreateLogDelivery", "logs:GetLogDelivery", "logs:UpdateLogDelivery",
      "logs:DeleteLogDelivery", "logs:ListLogDeliveries", "logs:PutResourcePolicy",
      "logs:DescribeResourcePolicies", "logs:DescribeLogGroups",
      "xray:PutTraceSegments", "xray:PutTelemetryRecords", "xray:GetSamplingRules", "xray:GetSamplingTargets",
    ]
    resources = ["*"]
  }
  statement {
    sid = "AppDataPlane"
    actions = [
      "lambda:InvokeFunction",
      "states:StartExecution",
      "events:PutEvents",
      "sqs:SendMessage",
      "dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:UpdateItem", "dynamodb:DeleteItem", "dynamodb:Query",
    ]
    resources = [
      "arn:aws:lambda:${local.r}:${local.a}:function:${local.p}",
      "arn:aws:states:${local.r}:${local.a}:stateMachine:${local.p}",
      "arn:aws:events:${local.r}:${local.a}:event-bus/${local.p}",
      "arn:aws:sqs:${local.r}:${local.a}:${local.p}",
      "arn:aws:dynamodb:${local.r}:${local.a}:table/${local.p}",
    ]
  }
}

resource "aws_iam_policy" "workload_boundary" {
  name        = "${var.app}-workload-boundary"
  description = "Permissions boundary for roles created by the ${var.app} pipeline"
  policy      = data.aws_iam_policy_document.workload_boundary.json
}
