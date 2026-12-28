# ---- Roles for the three services, each with only what it needs ---------------------------
# Every role carries the bootstrap's permissions boundary; the deploy role can't create one without it.

locals {
  lambda_trust = data.aws_iam_policy_document.trust["lambda"].json
}

data "aws_iam_policy_document" "trust" {
  for_each = toset(["lambda", "states", "events"])
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["${each.key}.amazonaws.com"]
    }
    # Confused-deputy protection: only THIS account may make the service assume the role
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

# Lambda: write its own logs and traces. Nothing else.
resource "aws_iam_role" "validate" {
  name                 = "${local.name}-validate-fn"
  assume_role_policy   = local.lambda_trust
  permissions_boundary = var.permissions_boundary_arn
}

data "aws_iam_policy_document" "validate" {
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.validate.arn}:*"]
  }
  statement {
    actions   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
    resources = ["*"] # X-Ray has no resource-level permissions
  }
}

resource "aws_iam_role_policy" "validate" {
  name   = "runtime"
  role   = aws_iam_role.validate.id
  policy = data.aws_iam_policy_document.validate.json
}

# Step Functions: call the Lambda alias, write one table, publish on one bus, log, trace.
resource "aws_iam_role" "sfn" {
  name                 = "${local.name}-sfn"
  assume_role_policy   = data.aws_iam_policy_document.trust["states"].json
  permissions_boundary = var.permissions_boundary_arn
}

data "aws_iam_policy_document" "sfn" {
  statement {
    actions   = ["lambda:InvokeFunction"]
    resources = [aws_lambda_alias.live.arn]
  }
  statement {
    actions   = ["dynamodb:PutItem"]
    resources = [aws_dynamodb_table.orders.arn]
  }
  statement {
    actions   = ["events:PutEvents"]
    resources = [aws_cloudwatch_event_bus.orders.arn]
  }
  statement {
    # Step Functions log delivery uses these account-level APIs (no resource scoping available)
    actions = [
      "logs:CreateLogDelivery", "logs:GetLogDelivery", "logs:UpdateLogDelivery",
      "logs:DeleteLogDelivery", "logs:ListLogDeliveries", "logs:PutResourcePolicy",
      "logs:DescribeResourcePolicies", "logs:DescribeLogGroups",
    ]
    resources = ["*"]
  }
  statement {
    actions   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords", "xray:GetSamplingRules", "xray:GetSamplingTargets"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "sfn" {
  name   = "workflow"
  role   = aws_iam_role.sfn.id
  policy = data.aws_iam_policy_document.sfn.json
}

# EventBridge: start executions of this one state machine.
resource "aws_iam_role" "events" {
  name                 = "${local.name}-events-to-sfn"
  assume_role_policy   = data.aws_iam_policy_document.trust["events"].json
  permissions_boundary = var.permissions_boundary_arn
}

data "aws_iam_policy_document" "events" {
  statement {
    actions   = ["states:StartExecution"]
    resources = [aws_sfn_state_machine.intake.arn]
  }
}

resource "aws_iam_role_policy" "events" {
  name   = "start-workflow"
  role   = aws_iam_role.events.id
  policy = data.aws_iam_policy_document.events.json
}
