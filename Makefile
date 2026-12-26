# Laptop shortcuts. Each target prints the real commands it runs, so you learn them too.
# Usage: make <target> ENV=dev|staging|prod     (default ENV=dev)
#
# Needs: `aws sso login --sso-session lab` first, and profiles lab-dev / lab-staging / lab-prod.

ENV     ?= dev
REGION  ?= ca-central-1
PROFILE ?= lab-$(ENV)
export AWS_PROFILE := $(PROFILE)

# Account of the profile you are using (asked once per make run)
ACCOUNT = $(shell aws sts get-caller-identity --query Account --output text)
BUCKET  = tfstate-$(ACCOUNT)-$(REGION)
LIVE    = infra/live
BOOT    = infra/bootstrap

.PHONY: help test lint sec tf-test build bootstrap init plan apply smoke outputs policy-test fmt destroy zap clean

help:
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-12s %s\n", $$1, $$2}'

## ---- no AWS needed ----
test: ## Unit tests with coverage
	python -m pytest --cov=validate_order --cov-report=term-missing

fmt: ## Format Python and Terraform
	ruff format .
	terraform fmt -recursive infra

lint: ## Same lint gates as CI
	ruff check .
	ruff format --check .
	terraform fmt -check -recursive infra
	tflint --init --config "$(CURDIR)/.tflint.hcl"
	tflint --recursive --config "$(CURDIR)/.tflint.hcl"
	actionlint
	zizmor .github/workflows

sec: ## Same security gates as CI (secrets, dependencies, IaC)
	gitleaks git --redact --verbose .
	osv-scanner scan source -r .
	checkov -d infra --config-file .checkov.yaml

policy-test: ## Unit tests for the Conftest policies
	conftest verify --policy policy

tf-test: build ## Terraform module tests with a mocked AWS provider (no account needed)
	terraform -chdir=infra/modules/orders init -backend=false -input=false >/dev/null
	terraform -chdir=infra/modules/orders test -var="lambda_zip_path=$(CURDIR)/dist/validate_order.zip"

build: ## Build the Lambda zip (reproducible)
	python scripts/build_lambda.py

## ---- AWS: one account per ENV ----
bootstrap: ## Day 2: state bucket + OIDC + roles in ENV's account (local state)
	mkdir -p $(BOOT)/state
	cd $(BOOT) && terraform init -reconfigure -backend-config="path=state/$(ENV).tfstate"
	cd $(BOOT) && terraform apply -var="env=$(ENV)" -var="account_id=$(ACCOUNT)"

init: build
	cd $(LIVE) && terraform init -reconfigure \
	  -backend-config=envs/$(ENV).s3.tfbackend -backend-config="bucket=$(BUCKET)"

plan: init ## Plan the app in ENV
	cd $(LIVE) && terraform plan -var-file=envs/$(ENV).tfvars -var="account_id=$(ACCOUNT)" -out=tfplan
	cd $(LIVE) && terraform show -json tfplan > plan.json
	conftest test $(LIVE)/plan.json --policy policy

apply: ## Apply the plan made by `make plan` (exactly that plan, nothing newer)
	cd $(LIVE) && terraform apply tfplan

outputs:
	cd $(LIVE) && terraform output

smoke: ## Send one good and one bad order, check the outcome
	bash scripts/smoke_test.sh $(ENV)

destroy: init ## Day 7 teardown of the app in ENV (prod: turn off table deletion protection first)
	cd $(LIVE) && terraform destroy -var-file=envs/$(ENV).tfvars -var="account_id=$(ACCOUNT)"

zap: ## Day 8: DAST against a deployed API: make zap URL=https://... (CONTAINER=podman on Fedora)
	bash scripts/zap_scan.sh $(URL)

clean:
	rm -rf dist zap-out $(LIVE)/tfplan $(LIVE)/plan.json .pytest_cache .coverage coverage.xml
