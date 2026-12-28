#!/usr/bin/env bash
# Smoke test: proves the whole chain EventBridge -> Step Functions -> Lambda -> DynamoDB -> EventBridge
# works in one environment. Used by you (make smoke ENV=dev) and by the CD pipeline after each apply.
#
#   bash scripts/smoke_test.sh dev
#
# Needs AWS credentials for that environment's account (profile or OIDC role).
set -euo pipefail

ENV=${1:?usage: smoke_test.sh <env>}
APP=${APP:-orders}
NAME="$APP-$ENV"
BUS="$NAME"
TABLE="$NAME"
REGION=${AWS_REGION:-${AWS_DEFAULT_REGION:-ca-central-1}}

run_id="$(date +%s)-$RANDOM"
good_id="ord-smoke-$run_id"
bad_id="ord-smoke-bad-$run_id"

put_order() {  # $1 = detail JSON
  local entry
  entry=$(jq -cn --arg bus "$BUS" --arg detail "$1" \
    '[{EventBusName: $bus, Source: "lab.orders", DetailType: "OrderPlaced", Detail: $detail}]')
  local failed
  failed=$(aws events put-events --region "$REGION" --entries "$entry" --query FailedEntryCount --output text)
  [ "$failed" = "0" ] || { echo "put-events failed"; exit 1; }
}

echo "1/3 sending a valid order ($good_id) and an invalid one ($bad_id) to bus $BUS"
put_order "$(jq -cn --arg id "$good_id" '{order_id: $id, customer_id: "cust-smoke", items: [{sku: "BOOK-1", qty: 2, unit_price: "19.99"}]}')"
put_order "$(jq -cn --arg id "$bad_id" '{order_id: $id, customer_id: "", items: []}')"

echo "2/3 waiting for the valid order to reach DynamoDB table $TABLE"
for i in $(seq 1 30); do
  item=$(aws dynamodb get-item --region "$REGION" --table-name "$TABLE" \
    --key "{\"pk\": {\"S\": \"$good_id\"}}" --output json 2>/dev/null || true)
  total=$(printf '%s' "$item" | jq -r '.Item.total.N // empty' 2>/dev/null || true)
  if [ -n "$total" ]; then
    echo "    stored, total = $total"
    [ "$total" = "39.98" ] || { echo "FAIL: expected total 39.98"; exit 1; }
    execution=$(printf '%s' "$item" | jq -r '.Item.execution.S')
    break
  fi
  [ "$i" = 30 ] && { echo "FAIL: order not stored after 60 s. Open the state machine $NAME-intake in the console."; exit 1; }
  sleep 2
done

echo "3/3 checking the workflow run that stored it, and that the invalid order was not stored"
for i in $(seq 1 15); do
  status=$(aws stepfunctions describe-execution --region "$REGION" --execution-arn "$execution" --query status --output text)
  [ "$status" != "RUNNING" ] && break
  sleep 2
done
echo "    execution status = $status"
[ "$status" = "SUCCEEDED" ] || { echo "FAIL: execution $execution ended $status"; exit 1; }
sleep 5  # give the invalid order's (fast) execution time to finish

# The invalid order must NOT be stored (it was published as OrderRejected instead)
bad=$(aws dynamodb get-item --region "$REGION" --table-name "$TABLE" \
  --key "{\"pk\": {\"S\": \"$bad_id\"}}" --query 'Item.pk.S' --output text 2>/dev/null || true)
if [ -n "$bad" ] && [ "$bad" != "None" ]; then echo "FAIL: invalid order was stored"; exit 1; fi

echo "SMOKE TEST PASSED for $ENV"
