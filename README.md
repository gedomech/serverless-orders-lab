# serverless-orders-lab

An event-driven order intake on AWS, deployed by GitHub Actions to three accounts
(dev → staging → prod) with OIDC, policy gates and security scans. Built for learning, step by step.

```
OrderPlaced ─▶ EventBridge bus ─▶ Step Functions ─▶ Lambda (validate)
                                        │──▶ DynamoDB (store)
                                        └──▶ EventBridge (OrderAccepted / OrderRejected) ─▶ audit log
```

| Folder | What | Day |
|---|---|---|
| `infra/bootstrap/` | Per account, from your laptop: state bucket, GitHub OIDC provider, `gha-plan` / `gha-deploy` roles, permissions boundary | 2 |
| `.github/workflows/whoami.yml` | Proves OIDC works in each account (and that it refuses what it should) | 2 |
| `app/`, `infra/modules/orders/`, `infra/live/` | The service and its Terraform (one root, three environments) | 3 |
| `.github/workflows/ci.yml` | PR gates: workflow lint, secrets, SAST, SCA, IaC checks, plan ×3 | 4 |
| `.github/workflows/cd.yml`, `deploy-env.yml` | Build once, attest, promote dev → staging → prod (prod needs approval) | 5 |
| `policy/` | Conftest rules on the Terraform plan, with unit tests | 6 |
| `.github/workflows/drift.yml` | Nightly drift detection | 7 |

Tool versions: `mise.toml` (laptop and CI use the same). Shortcuts: `make help`.

## Local loop (no AWS needed)

```bash
mise install
python -m pip install -r requirements-dev.txt
make test lint policy-test tf-test sec
```

## Against AWS (one account per environment)

```bash
aws sso login --sso-session lab
make bootstrap ENV=dev      # day 2, once per account
make plan ENV=dev && make apply ENV=dev && make smoke ENV=dev
```

Never commit: `*.tfstate`, `*.auto.tfvars`, `infra/bootstrap/state/`. They are git-ignored.
