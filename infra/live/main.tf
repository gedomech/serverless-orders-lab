# The deployable root: ONE folder of code, THREE environments.
# What differs per environment lives in two small files:
#   envs/<env>.tfvars       -> knobs (log levels...)
#   envs/<env>.s3.tfbackend -> where the state lives (the bucket name is added on the command line)
# and the account ID comes from your AWS profile (laptop) or the AWS_ACCOUNTS variable (GitHub).
#
#   make plan ENV=dev      /  make apply ENV=dev

module "orders" {
  source = "../modules/orders"

  env                      = var.env
  app                      = var.app
  lambda_zip_path          = var.lambda_zip_path
  permissions_boundary_arn = "arn:aws:iam::${var.account_id}:policy/${var.app}-workload-boundary"
  log_level                = var.log_level
  sfn_log_level            = var.sfn_log_level
}

output "event_bus_name" { value = module.orders.event_bus_name }
output "state_machine_arn" { value = module.orders.state_machine_arn }
output "table_name" { value = module.orders.table_name }
output "function_version" { value = module.orders.function_version }
output "audit_log_group" { value = module.orders.audit_log_group }
output "failed_queue_url" { value = module.orders.failed_queue_url }
