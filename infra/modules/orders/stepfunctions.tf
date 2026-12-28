# ---- Step Functions state machine ------------------------------------------------------------
# STANDARD type: exactly-once steps, 90 days of visible history, priced per state transition
# (4,000 free per month). Perfect for learning: you can click through every execution.

resource "aws_cloudwatch_log_group" "sfn" {
  # checkov:skip=CKV_AWS_158: Log encryption with a CMK costs 1 USD/key/month; logs are encrypted by default
  # checkov:skip=CKV_AWS_338: 14-day retention is enough for a lab
  name              = "/aws/vendedlogs/states/${local.name}-intake" # vendedlogs prefix avoids resource-policy size limits
  retention_in_days = var.log_retention_days
}

resource "aws_sfn_state_machine" "intake" {
  # checkov:skip=CKV_AWS_285: Logging IS on; Checkov also wants execution data logged, which we refuse in prod on purpose
  name     = "${local.name}-intake"
  type     = "STANDARD"
  role_arn = aws_iam_role.sfn.arn

  definition = templatefile("${path.module}/statemachine.asl.json", {
    validate_alias_arn = aws_lambda_alias.live.arn
    table_name         = aws_dynamodb_table.orders.name
    bus_name           = aws_cloudwatch_event_bus.orders.name
    event_source       = var.event_source
  })

  logging_configuration {
    log_destination = "${aws_cloudwatch_log_group.sfn.arn}:*"
    level           = var.sfn_log_level
    # Execution data = the order payloads. Useful in dev, a data-exposure risk in prod logs.
    include_execution_data = !local.is_prod
  }

  tracing_configuration {
    enabled = true
  }

  # Make sure the role's permissions exist before Step Functions checks them at creation time
  depends_on = [aws_iam_role_policy.sfn]
}
