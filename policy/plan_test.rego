# Unit tests for plan.rego:  conftest verify --policy policy
# Each test builds a tiny fake plan with only the fields the rule reads.
package main

import rego.v1

tags := {"Project": "orders", "Environment": "dev", "Owner": "g", "ManagedBy": "terraform"}

plan(env, rcs) := {"variables": {"env": {"value": env}}, "resource_changes": rcs}

rc(type, after) := {
	"address": sprintf("module.orders.%s.this", [type]),
	"type": type,
	"change": {"actions": ["create"], "after": object.union({"tags_all": tags}, after), "after_unknown": {}},
}

good_lambda := rc("aws_lambda_function", {"runtime": "python3.14", "tracing_config": [{"mode": "Active"}]})

good_sfn(include) := rc("aws_sfn_state_machine", {
	"logging_configuration": [{"level": "ERROR", "include_execution_data": include}],
	"tracing_configuration": [{"enabled": true}],
})

test_good_plan_passes if {
	count(deny) == 0 with input as plan("prod", [good_lambda, good_sfn(false)])
}

test_missing_tag_denied if {
	bad := {"address": "aws_sqs_queue.q", "type": "aws_sqs_queue", "change": {"actions": ["create"], "after": {"tags_all": {"Project": "orders"}}}}
	some msg in deny with input as plan("dev", [bad])
	contains(msg, "missing required tags")
}

test_old_runtime_denied if {
	bad := rc("aws_lambda_function", {"runtime": "python3.11", "tracing_config": [{"mode": "Active"}]})
	some msg in deny with input as plan("dev", [bad])
	contains(msg, "not approved")
}

test_tracing_off_denied if {
	bad := rc("aws_lambda_function", {"runtime": "python3.14", "tracing_config": [{"mode": "PassThrough"}]})
	some msg in deny with input as plan("dev", [bad])
	contains(msg, "tracing")
}

test_role_without_boundary_denied if {
	bad := rc("aws_iam_role", {})
	some msg in deny with input as plan("dev", [bad])
	contains(msg, "boundary")
}

test_role_with_boundary_allowed if {
	ok := rc("aws_iam_role", {"permissions_boundary": "arn:aws:iam::1:policy/orders-workload-boundary"})
	count(deny) == 0 with input as plan("dev", [ok])
}

test_wildcard_action_denied if {
	pol := json.marshal({"Statement": [{"Effect": "Allow", "Action": "*", "Resource": "*"}]})
	bad := rc("aws_iam_role_policy", {"policy": pol})
	some msg in deny with input as plan("dev", [bad])
	contains(msg, "not permitted")
}

test_unknown_policy_warns if {
	unknown := object.union(rc("aws_iam_role_policy", {}), {"change": {"actions": ["create"], "after": {}, "after_unknown": {"policy": true}}})
	count(warn) == 1 with input as plan("dev", [unknown])
}

test_prod_execution_data_denied if {
	some msg in deny with input as plan("prod", [good_sfn(true)])
	contains(msg, "execution data")
}

test_dev_execution_data_allowed if {
	count(deny) == 0 with input as plan("dev", [good_sfn(true)])
}

test_prod_table_needs_deletion_protection if {
	bad := rc("aws_dynamodb_table", {"point_in_time_recovery": [{"enabled": true}], "deletion_protection_enabled": false})
	some msg in deny with input as plan("prod", [bad])
	contains(msg, "deletion protection")
}

test_prod_table_delete_warns if {
	gone := {"address": "module.orders.aws_dynamodb_table.orders", "type": "aws_dynamodb_table", "change": {"actions": ["delete"], "after": null}}
	count(warn) == 1 with input as plan("prod", [gone])
}
