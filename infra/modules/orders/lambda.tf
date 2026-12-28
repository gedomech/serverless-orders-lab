# ---- ValidateOrder Lambda --------------------------------------------------------------------

resource "aws_cloudwatch_log_group" "validate" {
  # checkov:skip=CKV_AWS_158: Log encryption with a CMK costs 1 USD/key/month; logs are encrypted by default
  # checkov:skip=CKV_AWS_338: 14-day retention is enough for a lab (1 year is the production norm)
  name              = "/aws/lambda/${local.name}-validate"
  retention_in_days = var.log_retention_days
}

resource "aws_lambda_function" "validate" {
  # checkov:skip=CKV_AWS_117: No VPC on purpose: no NAT gateway, and the function only talks to AWS APIs
  # checkov:skip=CKV_AWS_116: Invoked synchronously by Step Functions; Retry/Catch in the workflow replace a DLQ
  # checkov:skip=CKV_AWS_115: New accounts can have a concurrency quota of 10, too low to reserve any
  # checkov:skip=CKV_AWS_272: Code signing (AWS Signer) is the optional day-7 stretch
  # checkov:skip=CKV_AWS_173: No secrets in environment variables, so the default encryption is fine
  function_name = "${local.name}-validate"
  description   = "Validates OrderPlaced events for the ${var.env} order workflow"
  role          = aws_iam_role.validate.arn

  runtime       = "python3.14"
  architectures = ["arm64"] # Graviton: about 20% cheaper per GB-second than x86_64
  handler       = "handler.lambda_handler"
  memory_size   = 128
  timeout       = 10

  filename         = var.lambda_zip_path
  source_code_hash = filebase64sha256(var.lambda_zip_path) # new hash = new code = new version

  publish = true # every code change becomes an immutable, numbered version

  environment {
    variables = {
      LOG_LEVEL = var.log_level
    }
  }

  tracing_config {
    mode = "Active" # X-Ray traces across EventBridge -> Step Functions -> Lambda
  }

  logging_config {
    log_format = "JSON"
    log_group  = aws_cloudwatch_log_group.validate.name
  }
}

# The workflow calls the alias, never $LATEST. Rolling back = pointing "live" at an older version.
resource "aws_lambda_alias" "live" {
  name             = "live"
  function_name    = aws_lambda_function.validate.function_name
  function_version = aws_lambda_function.validate.version
}
