# TFLint: catches what `terraform validate` can't (invalid instance types, deprecated syntax,
# unused declarations). The AWS ruleset knows real AWS values.
config {
  call_module_type = "local" # also lint ../modules/orders through infra/live
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
