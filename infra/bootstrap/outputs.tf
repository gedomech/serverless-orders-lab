output "state_bucket" {
  description = "Goes into the workload backend (the Makefile and workflows compute the same name)."
  value       = aws_s3_bucket.state.bucket
}

output "plan_role_arn" {
  value = aws_iam_role.plan.arn
}

output "deploy_role_arn" {
  value = aws_iam_role.deploy.arn
}

output "permissions_boundary_arn" {
  value = aws_iam_policy.workload_boundary.arn
}

output "expected_subjects" {
  description = "Compare these with the 'sub' your whoami workflow prints. They must match exactly (case too)."
  value = {
    plan   = ["${local.sub_prefix}:pull_request", "${local.sub_prefix}:ref:refs/heads/main"]
    deploy = "${local.sub_prefix}:environment:${var.env}"
  }
}
