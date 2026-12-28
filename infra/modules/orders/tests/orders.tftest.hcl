# `terraform test` with a MOCK AWS provider: no account, no credentials, runs in seconds.
# It checks the module's own logic (names, prod-only safety settings), not AWS itself.
#
#   make tf-test        (builds the zip, then: terraform -chdir=infra/modules/orders test)

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
}

variables {
  permissions_boundary_arn = "arn:aws:iam::111111111111:policy/orders-workload-boundary"
  # lambda_zip_path comes from the command line (-var), see the Makefile
}

run "dev_defaults" {
  command = plan

  variables {
    env           = "dev"
    sfn_log_level = "ALL"
  }

  assert {
    condition     = aws_sfn_state_machine.intake.name == "orders-dev-intake"
    error_message = "Names must follow <app>-<env>-<thing>: the deploy role only manages orders-*"
  }
  assert {
    condition     = aws_sfn_state_machine.intake.logging_configuration[0].include_execution_data == true
    error_message = "Dev should log execution data (useful for learning)"
  }
  assert {
    condition     = aws_dynamodb_table.orders.deletion_protection_enabled == false
    error_message = "Dev tables stay deletable so teardown is easy"
  }
  assert {
    condition     = aws_iam_role.sfn.permissions_boundary == var.permissions_boundary_arn
    error_message = "Every role must carry the permissions boundary"
  }
}

run "prod_is_safer" {
  command = plan

  variables {
    env = "prod"
  }

  assert {
    condition     = aws_sfn_state_machine.intake.logging_configuration[0].include_execution_data == false
    error_message = "Prod must not write order payloads to logs"
  }
  assert {
    condition     = aws_dynamodb_table.orders.deletion_protection_enabled == true
    error_message = "Prod table must have deletion protection"
  }
  assert {
    condition     = aws_lambda_function.validate.tracing_config[0].mode == "Active"
    error_message = "Tracing must be on"
  }
}

run "rejects_unknown_env" {
  command = plan

  variables {
    env = "qa"
  }

  expect_failures = [var.env]
}
