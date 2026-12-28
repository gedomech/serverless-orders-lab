# Organization rules, checked against the Terraform PLAN (terraform show -json tfplan).
# Why on the plan and not the .tf source? The plan has the real values: tags after default_tags,
# the environment, computed names. Checkov already covers generic best practices on the source;
# these are OUR rules, the ones no built-in scanner knows.
#
#   conftest test infra/live/plan.json --policy policy     (CI runs this for every environment)
#   conftest verify --policy policy                         (unit tests in plan_test.rego)
#
# deny = blocks the pipeline. warn = shown, does not block (new rules start as warn).
package main

import rego.v1

# Resources being created or updated (deletes and no-ops are not checked)
changes contains rc if {
	some rc in input.resource_changes
	some action in rc.change.actions
	action in {"create", "update"}
}

env := input.variables.env.value

# ---- 1. Required tags on everything that supports tags -------------------------------------
required_tags := {"Project", "Environment", "Owner", "ManagedBy"}

deny contains msg if {
	some rc in changes
	tags := object.get(rc.change.after, "tags_all", null)
	tags != null # the resource type supports tags
	missing := required_tags - {k | some k, _ in tags}
	count(missing) > 0
	msg := sprintf("%s: missing required tags %v", [rc.address, missing])
}

# ---- 2. Lambda: approved runtimes, tracing on ----------------------------------------------
allowed_runtimes := {"python3.14", "python3.13"}

deny contains msg if {
	some rc in changes
	rc.type == "aws_lambda_function"
	not rc.change.after.runtime in allowed_runtimes
	msg := sprintf("%s: runtime %q is not approved (allowed: %v)", [rc.address, rc.change.after.runtime, allowed_runtimes])
}

deny contains msg if {
	some rc in changes
	rc.type == "aws_lambda_function"
	not rc.change.after.tracing_config[0].mode == "Active"
	msg := sprintf("%s: X-Ray tracing must be Active", [rc.address])
}

# ---- 3. Every IAM role carries the permissions boundary ------------------------------------
deny contains msg if {
	some rc in changes
	rc.type == "aws_iam_role"
	not endswith(object.get(rc.change.after, "permissions_boundary", ""), "-workload-boundary")
	msg := sprintf("%s: IAM roles must use the workload permissions boundary", [rc.address])
}

# ---- 4. No wildcard admin in inline policies ------------------------------------------------
deny contains msg if {
	some rc in changes
	rc.type == "aws_iam_role_policy"
	is_string(rc.change.after.policy)
	some stmt in statements(json.unmarshal(rc.change.after.policy))
	stmt.Effect == "Allow"
	some action in as_array(stmt.Action)
	action in {"*", "iam:*", "sts:*"}
	msg := sprintf("%s: Allow on %q is not permitted", [rc.address, action])
}

# The policy text is often unknown at plan time (it references ARNs of resources not created yet).
# Then nobody can check it here: say so instead of silently passing. The boundary still caps it.
warn contains msg if {
	some rc in changes
	rc.type == "aws_iam_role_policy"
	rc.change.after_unknown.policy == true
	msg := sprintf("%s: policy text unknown until apply; checked by the permissions boundary instead", [rc.address])
}

# ---- 5. Step Functions: logging and tracing; no payloads in prod logs ----------------------
deny contains msg if {
	some rc in changes
	rc.type == "aws_sfn_state_machine"
	rc.change.after.logging_configuration[0].level == "OFF"
	msg := sprintf("%s: execution logging must not be OFF", [rc.address])
}

deny contains msg if {
	some rc in changes
	rc.type == "aws_sfn_state_machine"
	env == "prod"
	rc.change.after.logging_configuration[0].include_execution_data == true
	msg := sprintf("%s: prod must not log execution data (order payloads)", [rc.address])
}

deny contains msg if {
	some rc in changes
	rc.type == "aws_sfn_state_machine"
	not rc.change.after.tracing_configuration[0].enabled == true
	msg := sprintf("%s: X-Ray tracing must be enabled", [rc.address])
}

# ---- 6. DynamoDB: recoverable; undeletable in prod -----------------------------------------
deny contains msg if {
	some rc in changes
	rc.type == "aws_dynamodb_table"
	not rc.change.after.point_in_time_recovery[0].enabled == true
	msg := sprintf("%s: point-in-time recovery must be enabled", [rc.address])
}

deny contains msg if {
	some rc in changes
	rc.type == "aws_dynamodb_table"
	env == "prod"
	not rc.change.after.deletion_protection_enabled == true
	msg := sprintf("%s: prod tables need deletion protection", [rc.address])
}

# ---- 7. Nothing destroys data in prod without a human noticing -----------------------------
warn contains msg if {
	env == "prod"
	some rc in input.resource_changes
	"delete" in rc.change.actions
	rc.type in {"aws_dynamodb_table", "aws_sqs_queue", "aws_cloudwatch_log_group"}
	msg := sprintf("%s: will be DELETED in prod (data loss). Is that intended?", [rc.address])
}

# ---- helpers ---------------------------------------------------------------------------------
statements(doc) := doc.Statement if is_array(doc.Statement)

statements(doc) := [doc.Statement] if is_object(doc.Statement)

as_array(x) := x if is_array(x)

as_array(x) := [x] if is_string(x)
