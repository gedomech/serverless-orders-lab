variable "env" {
  type = string
}

variable "account_id" {
  description = "Set by the Makefile (from your profile) or the workflow (from vars.AWS_ACCOUNTS) as TF_VAR_account_id."
  type        = string
}

variable "region" {
  type    = string
  default = "ca-central-1"
}

variable "app" {
  type    = string
  default = "orders"
}

variable "owner" {
  type    = string
  default = "guillermo"
}

variable "repository" {
  description = "owner/repo, for the Repository tag. The workflows pass github.repository."
  type        = string
  default     = "local"
}

variable "lambda_zip_path" {
  description = "Relative to this folder, so a saved plan works in another CI job with the same checkout layout."
  type        = string
  default     = "../../dist/validate_order.zip"
}

variable "log_level" {
  type    = string
  default = "INFO"
}

variable "sfn_log_level" {
  type    = string
  default = "ERROR"
}
