# ---- EventBridge -----------------------------------------------------------------------------
# A custom bus keeps the app's events separate from the AWS service events on the default bus.

resource "aws_cloudwatch_event_bus" "orders" {
  name = local.name
}

# 1. Intake: OrderPlaced -> start the state machine.
resource "aws_cloudwatch_event_rule" "intake" {
  name           = "${local.name}-intake"
  description    = "Start the order workflow for each OrderPlaced event"
  event_bus_name = aws_cloudwatch_event_bus.orders.name
  event_pattern = jsonencode({
    source        = [var.event_source]
    "detail-type" = ["OrderPlaced"]
  })
}

resource "aws_cloudwatch_event_target" "intake" {
  rule           = aws_cloudwatch_event_rule.intake.name
  event_bus_name = aws_cloudwatch_event_bus.orders.name
  target_id      = "start-workflow"
  arn            = aws_sfn_state_machine.intake.arn
  role_arn       = aws_iam_role.events.arn

  retry_policy {
    maximum_event_age_in_seconds = 3600 # keep retrying for 1 hour...
    maximum_retry_attempts       = 10
  }
  dead_letter_config {
    arn = aws_sqs_queue.intake_dlq.arn # ...then park the event here instead of dropping it
  }
}

# 2. Audit: everything the workflow announces -> a log group you can tail.
resource "aws_cloudwatch_log_group" "audit" {
  # checkov:skip=CKV_AWS_158: Log encryption with a CMK costs 1 USD/key/month; logs are encrypted by default
  # checkov:skip=CKV_AWS_338: 14-day retention is enough for a lab
  name              = "/aws/events/${local.name}-audit" # EventBridge log targets must live under /aws/events/
  retention_in_days = var.log_retention_days
}

resource "aws_cloudwatch_event_rule" "audit" {
  name           = "${local.name}-audit"
  description    = "Copy OrderAccepted / OrderRejected to CloudWatch Logs"
  event_bus_name = aws_cloudwatch_event_bus.orders.name
  event_pattern = jsonencode({
    source = ["${var.event_source}.workflow"]
  })
}

resource "aws_cloudwatch_event_target" "audit" {
  rule           = aws_cloudwatch_event_rule.audit.name
  event_bus_name = aws_cloudwatch_event_bus.orders.name
  target_id      = "audit-log"
  arn            = aws_cloudwatch_log_group.audit.arn
}

# EventBridge writes to Logs through a resource policy on the log group(s), not a role.
data "aws_iam_policy_document" "audit_logs" {
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.audit.arn}:*"]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com", "delivery.logs.amazonaws.com"]
    }
    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [aws_cloudwatch_event_rule.audit.arn]
    }
  }
}

resource "aws_cloudwatch_log_resource_policy" "audit" {
  policy_name     = "${local.name}-audit-events"
  policy_document = data.aws_iam_policy_document.audit_logs.json
}

# 3. Operations: AWS itself emits "Step Functions Execution Status Change" on the DEFAULT bus.
#    Catch the bad endings of OUR state machine and queue them for a human.
resource "aws_cloudwatch_event_rule" "sfn_failed" {
  name        = "${local.name}-sfn-failed"
  description = "Failed, timed-out or aborted executions of ${aws_sfn_state_machine.intake.name}"
  event_pattern = jsonencode({
    source        = ["aws.states"]
    "detail-type" = ["Step Functions Execution Status Change"]
    detail = {
      status          = ["FAILED", "TIMED_OUT", "ABORTED"]
      stateMachineArn = [aws_sfn_state_machine.intake.arn]
    }
  })
}

resource "aws_cloudwatch_event_target" "sfn_failed" {
  rule      = aws_cloudwatch_event_rule.sfn_failed.name
  target_id = "failed-queue"
  arn       = aws_sqs_queue.failed_executions.arn
}

# SQS queues accept messages from EventBridge through queue policies (again: resource policies).
data "aws_iam_policy_document" "queues" {
  for_each = {
    intake_dlq = { queue = aws_sqs_queue.intake_dlq.arn, rule = aws_cloudwatch_event_rule.intake.arn }
    failed     = { queue = aws_sqs_queue.failed_executions.arn, rule = aws_cloudwatch_event_rule.sfn_failed.arn }
  }
  statement {
    actions   = ["sqs:SendMessage"]
    resources = [each.value.queue]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [each.value.rule]
    }
  }
}

resource "aws_sqs_queue_policy" "intake_dlq" {
  queue_url = aws_sqs_queue.intake_dlq.id
  policy    = data.aws_iam_policy_document.queues["intake_dlq"].json
}

resource "aws_sqs_queue_policy" "failed" {
  queue_url = aws_sqs_queue.failed_executions.id
  policy    = data.aws_iam_policy_document.queues["failed"].json
}
