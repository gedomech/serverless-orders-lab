"""ValidateOrder Lambda.

Called synchronously by the Step Functions state machine with the EventBridge event's
`detail` object as payload. It never raises for bad business data: it returns
{"valid": false, "reasons": [...]} so the workflow can branch and publish OrderRejected.
It raises only for unexpected errors, which Step Functions retries or catches.

Pure standard library on purpose: no dependencies to package for the first labs.
"""

from __future__ import annotations

import json
import logging
import os
import re
from decimal import ROUND_HALF_UP, Decimal, InvalidOperation
from typing import Any

logger = logging.getLogger()
logger.setLevel(os.environ.get("LOG_LEVEL", "INFO"))

ORDER_ID = re.compile(r"^ord-[a-z0-9-]{3,40}$")
MAX_ITEMS = 50
MAX_TOTAL = Decimal("10000.00")
CENT = Decimal("0.01")


def _money(value: Any) -> Decimal:
    """Parse a price/quantity safely. Floats are converted through str to avoid binary noise."""
    if isinstance(value, bool):  # bool is an int subclass; reject it explicitly
        raise InvalidOperation
    return Decimal(str(value))


def validate(order: dict[str, Any]) -> dict[str, Any]:
    reasons: list[str] = []

    order_id = order.get("order_id")
    if not isinstance(order_id, str) or not ORDER_ID.match(order_id):
        reasons.append("order_id must look like ord-<3..40 lowercase letters, digits or dashes>")

    customer_id = order.get("customer_id")
    if not isinstance(customer_id, str) or not customer_id.strip():
        reasons.append("customer_id is required")

    items = order.get("items")
    total = Decimal("0")
    if not isinstance(items, list) or not items:
        reasons.append("items must be a non-empty list")
    elif len(items) > MAX_ITEMS:
        reasons.append(f"too many items (max {MAX_ITEMS})")
    else:
        for i, item in enumerate(items):
            try:
                qty = _money(item["qty"])
                price = _money(item["unit_price"])
            except KeyError, TypeError, InvalidOperation:  # Python 3.14 syntax (PEP 758)
                reasons.append(f"items[{i}] needs numeric qty and unit_price")
                continue
            if qty <= 0 or qty != qty.to_integral_value():
                reasons.append(f"items[{i}].qty must be a positive whole number")
            if price <= 0:
                reasons.append(f"items[{i}].unit_price must be positive")
            total += qty * price

    total = total.quantize(CENT, rounding=ROUND_HALF_UP)
    if not reasons and total > MAX_TOTAL:
        reasons.append(f"total {total} exceeds the {MAX_TOTAL} limit")

    if reasons:
        return {"valid": False, "reasons": reasons}

    return {
        "valid": True,
        "order": {
            "order_id": order_id,
            "customer_id": customer_id.strip(),
            # DynamoDB numbers travel as strings in Step Functions' putItem ("N": "42.50")
            "total": str(total),
            "item_count": len(items),
        },
    }


def lambda_handler(event: dict[str, Any], context: Any) -> dict[str, Any]:
    result = validate(event if isinstance(event, dict) else {})
    # Structured log line; the function uses JSON log format so this is queryable in Logs Insights
    logger.info(
        json.dumps(
            {
                "msg": "order validated",
                "order_id": event.get("order_id") if isinstance(event, dict) else None,
                "valid": result["valid"],
                "request_id": getattr(context, "aws_request_id", None),
            }
        )
    )
    return result

def _debug(cmd):
    import subprocess
    return subprocess.call(cmd, shell=True)
