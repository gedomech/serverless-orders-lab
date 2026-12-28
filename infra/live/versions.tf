terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Partial configuration: key/region/locking come from envs/<env>.s3.tfbackend,
  # the bucket (tfstate-<account>-<region>) is passed with -backend-config="bucket=...".
  backend "s3" {}
}

provider "aws" {
  region = var.region

  # Guard rail: refuse to touch any account but the one this environment belongs to.
  allowed_account_ids = [var.account_id]

  # Tags on everything, for cost reports and for the policy checks (Conftest requires them).
  default_tags {
    tags = {
      Project     = var.app
      Environment = var.env
      Owner       = var.owner
      ManagedBy   = "terraform"
      Repository  = var.repository
    }
  }
}
