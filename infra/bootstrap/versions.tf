# BOOTSTRAP: run once per environment account FROM YOUR LAPTOP, with your Identity Center profile.
# It creates what the pipeline needs before the pipeline can run (chicken and egg):
#   - the S3 bucket that will hold the workload's Terraform state
#   - the GitHub OIDC identity provider (lets GitHub Actions log in without stored keys)
#   - two roles GitHub Actions can assume: gha-plan (read-only) and gha-deploy (scoped write)
#   - a permissions boundary that caps every role the pipeline creates
#
#   make bootstrap ENV=dev        (see the Makefile; = terraform init + apply with the right flags)
#
# Its own state stays LOCAL (state/<env>.tfstate, git-ignored). Back that folder up.
terraform {
  required_version = ">= 1.10" # 1.10+ for S3 native state locking used by the workload

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Local state, one file per environment: terraform init -backend-config="path=state/dev.tfstate"
  backend "local" {}
}

provider "aws" {
  region = var.region

  # Refuse to run if your profile points at a different account than the one you named.
  # This one line prevents "I bootstrapped prod with the dev profile" accidents.
  allowed_account_ids = [var.account_id]

  default_tags {
    tags = {
      Project     = var.app
      Environment = var.env
      Owner       = var.owner
      ManagedBy   = "terraform-bootstrap"
    }
  }
}
