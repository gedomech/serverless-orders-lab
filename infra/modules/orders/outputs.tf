output "event_bus_name" {
  value = aws_cloudwatch_event_bus.orders.name
}

output "state_machine_arn" {
  value = aws_sfn_state_machine.intake.arn
}

output "table_name" {
  value = aws_dynamodb_table.orders.name
}

output "function_name" {
  value = aws_lambda_function.validate.function_name
}

output "function_version" {
  description = "Version the live alias points at (changes on every code deploy)."
  value       = aws_lambda_alias.live.function_version
}

output "audit_log_group" {
  value = aws_cloudwatch_log_group.audit.name
}

output "failed_queue_url" {
  value = aws_sqs_queue.failed_executions.url
}
