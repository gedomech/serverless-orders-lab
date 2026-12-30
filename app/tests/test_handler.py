from validate_order.handler import lambda_handler, validate

GOOD = {
    "order_id": "ord-1001",
    "customer_id": "cust-42",
    "items": [
        {"sku": "BOOK-1", "qty": 2, "unit_price": "19.99"},
        {"sku": "PEN-7", "qty": 1, "unit_price": 2.5},
    ],
}


def test_valid_order_computes_total_as_string():
    result = validate(GOOD)
    assert result["valid"] is True
    assert result["order"]["total"] == "42.48"
    assert result["order"]["item_count"] == 2


def test_missing_fields_are_reported_not_raised():
    result = validate({})
    assert result["valid"] is False
    assert len(result["reasons"]) == 3


def test_bad_order_id():
    result = validate({**GOOD, "order_id": "1001"})
    assert result["valid"] is False
    assert "order_id" in result["reasons"][0]


def test_fractional_or_negative_quantity_rejected():
    order = {**GOOD, "items": [{"qty": 1.5, "unit_price": 1}, {"qty": -1, "unit_price": 1}]}
    result = validate(order)
    assert result["valid"] is False
    assert len(result["reasons"]) == 2


def test_boolean_is_not_a_number():
    result = validate({**GOOD, "items": [{"qty": True, "unit_price": 1}]})
    assert result["valid"] is False


def test_total_limit():
    order = {**GOOD, "items": [{"qty": 2, "unit_price": "11000"}]}
    result = validate(order)
    assert result["valid"] is False
    assert "exceeds" in result["reasons"][0]


def test_handler_tolerates_non_dict_event():
    assert lambda_handler("not a dict", None)["valid"] is False
