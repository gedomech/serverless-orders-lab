# The "orders" service, event-driven, no VPC and no NAT gateway:
#
#   you / a producer --OrderPlaced--> [EventBridge bus orders-<env>]
#        --rule intake--> [Step Functions orders-<env>-intake]
#              1. ValidateOrder   (Lambda, via its "live" alias)
#              2. SaveOrder       (DynamoDB putItem, direct service integration, no Lambda)
#              3. PublishAccepted (EventBridge putEvents, direct integration)  or  PublishRejected
#        --rule audit--> [CloudWatch log group /aws/events/orders-<env>-audit]   (see the outcomes)
#   [default bus] Step Functions "execution FAILED/TIMED_OUT/ABORTED" --> [SQS orders-<env>-failed]
#
# Every name starts with "<app>-<env>", which is what the bootstrap's deploy role may touch.

data "aws_caller_identity" "current" {}

locals {
  name    = "${var.app}-${var.env}"
  is_prod = var.env == "prod"
}

# ---- Data: one table, key = order id -------------------------------------------------------
resource "aws_dynamodb_table" "orders" {
  # checkov:skip=CKV_AWS_119: AWS-owned key instead of a customer-managed KMS key (1 USD/key/month) in the lab
  name         = local.name
  billing_mode = "PAY_PER_REQUEST" # no capacity planning; pennies at lab volume
  hash_key     = "pk"

  attribute {
    name = "pk"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled = true # with no kms_key_arn: AWS-managed key aws/dynamodb (no monthly key fee)
  }

  deletion_protection_enabled = local.is_prod
}

# ---- Queues: where failures land so nothing is lost silently ------------------------------
resource "aws_sqs_queue" "intake_dlq" {
  name                      = "${local.name}-intake-dlq" # events EventBridge could not deliver
  message_retention_seconds = 1209600                    # 14 days, the maximum
  sqs_managed_sse_enabled   = true
}

resource "aws_sqs_queue" "failed_executions" {
  name                      = "${local.name}-failed" # state machine runs that ended badly
  message_retention_seconds = 1209600
  sqs_managed_sse_enabled   = true
}
