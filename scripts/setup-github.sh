#!/usr/bin/env bash
# Configure the GitHub side of the lab with the API instead of 30 clicks. Safe to re-run.
#
#   bash scripts/setup-github.sh base   <owner>/<repo> <dev-account> <staging-account> <prod-account>   # day 2
#   bash scripts/setup-github.sh checks <owner>/<repo> [extra check names...]                         # day 4, 8, 9
#     day 8: ... checks <repo> Snyk SonarQube     day 9: ... checks <repo> Snyk SonarQube "Protected paths"
#
# base:   repo variable AWS_ACCOUNTS, environments dev/staging/prod (main only; prod needs you),
#         read-only default token, SHA pinning required, secret scanning + push protection,
#         Dependabot alerts and security updates, and the "main" ruleset (PRs only, no force-push).
# checks: adds the CI jobs as required status checks to the "main" ruleset.
set -euo pipefail
cmd=${1:?base|checks}; REPO=${2:?owner/repo}
say() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }

ruleset_id() { gh api "repos/$REPO/rulesets" --jq '.[] | select(.name=="main") | .id'; }

if [ "$cmd" = base ]; then
  DEV=${3:?dev account}; STG=${4:?staging account}; PRD=${5:?prod account}
  ME_ID=$(gh api user --jq .id)

  say "Repository variable AWS_ACCOUNTS (not a secret: account IDs identify, they don't authenticate)"
  gh variable set AWS_ACCOUNTS --repo "$REPO" \
    --body "{\"dev\":\"$DEV\",\"staging\":\"$STG\",\"prod\":\"$PRD\"}"

  say "Environments: only main may deploy; prod waits for your approval"
  for env in dev staging prod; do
    if [ "$env" = prod ]; then
      reviewers="[{\"type\":\"User\",\"id\":$ME_ID}]"
    else
      reviewers="[]"
    fi
    gh api -X PUT "repos/$REPO/environments/$env" --input - >/dev/null <<JSON
{"wait_timer": 0, "prevent_self_review": false, "reviewers": $reviewers,
 "deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
JSON
    if ! gh api "repos/$REPO/environments/$env/deployment-branch-policies" --jq '.branch_policies[].name' | grep -qx main; then
      gh api -X POST "repos/$REPO/environments/$env/deployment-branch-policies" -f name=main -f type=branch >/dev/null
    fi
    echo "  $env ok"
  done

  say "Actions: read-only GITHUB_TOKEN by default, workflows can't approve PRs, actions must be SHA-pinned"
  gh api -X PUT "repos/$REPO/actions/permissions/workflow" \
    -f default_workflow_permissions=read -F can_approve_pull_request_reviews=false
  gh api -X PUT "repos/$REPO/actions/permissions" -F enabled=true -f allowed_actions=all -F sha_pinning_required=true \
    || echo "  (set 'Require actions to be pinned to a full-length commit SHA' in Settings > Actions > General)"

  say "Secret scanning + push protection, Dependabot alerts + security updates"
  gh api -X PATCH "repos/$REPO" --input - >/dev/null <<'JSON'
{"security_and_analysis": {"secret_scanning": {"status": "enabled"},
                           "secret_scanning_push_protection": {"status": "enabled"}}}
JSON
  gh api -X PUT "repos/$REPO/vulnerability-alerts"
  gh api -X PUT "repos/$REPO/automated-security-fixes"

  say "Ruleset 'main': changes only through pull requests, no force-push, no deletion"
  id=$(ruleset_id)
  if [ -n "$id" ]; then
    gh api -X PUT "repos/$REPO/rulesets/$id" --input .github/rulesets/main.json >/dev/null
  else
    gh api -X POST "repos/$REPO/rulesets" --input .github/rulesets/main.json >/dev/null
  fi
  echo "Done. Next: Settings > Code security > CodeQL analysis > Set up > Default."

elif [ "$cmd" = checks ]; then
  say "Adding the CI jobs as required status checks"
  id=$(ruleset_id); [ -n "$id" ] || { echo "run 'base' first"; exit 1; }
  extra=$(printf '%s\n' "${@:3}" | jq -R 'select(length>0) | {context: .}' | jq -s .)
  jq --slurpfile checks .github/rulesets/required-checks.json --argjson extra "$extra" \
    '.rules = ([.rules[] | select(.type != "required_status_checks")]
               + [$checks[0] | .parameters.required_status_checks += $extra])' \
    .github/rulesets/main.json | gh api -X PUT "repos/$REPO/rulesets/$id" --input - >/dev/null
  gh api "repos/$REPO/rulesets/$id" --jq '.rules[].type'
else
  echo "usage: $0 base|checks ..."; exit 1
fi
