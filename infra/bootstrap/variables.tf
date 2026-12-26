variable "env" {
  description = "Environment this account hosts: dev, staging or prod."
  type        = string
  validation {
    condition     = contains(["dev", "staging", "prod"], var.env)
    error_message = "env must be dev, staging or prod."
  }
}

variable "account_id" {
  description = "The AWS account ID for this environment (12 digits). Passed by the Makefile from your profile."
  type        = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be 12 digits."
  }
}

variable "region" {
  type    = string
  default = "ca-central-1"
}

variable "app" {
  description = "Short app name; prefixes every resource the pipeline may manage (orders-*)."
  type        = string
  default     = "orders"
}

variable "owner" {
  description = "Value of the Owner tag."
  type        = string
  default     = "lab-owner"
}

# ---- GitHub identity -------------------------------------------------------------------------
# Repositories created after 2026-07-15 get an IMMUTABLE subject claim in their OIDC token:
#   repo:<owner>@<owner_id>/<repo>@<repo_id>:environment:prod
# The numeric IDs mean a deleted-and-recreated repo with the same name can't reuse your roles.
# Find them with:  gh api repos/<owner>/<repo> --jq '{repo_id: .id, owner_id: .owner.id}'

variable "github_owner" {
  description = "GitHub user or org that owns the lab repo."
  type        = string
}

variable "github_repo" {
  description = "Repository name, e.g. serverless-orders-lab."
  type        = string
}

variable "github_owner_id" {
  description = "Numeric owner ID (immutable subject format). Leave empty only for repos created before 2026-07-15."
  type        = string
  default     = ""
}

variable "github_repo_id" {
  description = "Numeric repository ID (immutable subject format)."
  type        = string
  default     = ""
}

variable "create_oidc_provider" {
  description = "Set false if this account already has the token.actions.githubusercontent.com provider (one per account)."
  type        = bool
  default     = true
}
