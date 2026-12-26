# ---- Terraform state bucket for the workload (infra/live) ----------------------------------
# Name includes the account ID and Region, so it is globally unique without guessing.
# Locking uses S3 conditional writes (use_lockfile = true in the backend); no DynamoDB table.

resource "aws_s3_bucket" "state" {
  # checkov:skip=CKV_AWS_144: Cross-region replication is overkill for a lab state bucket
  # checkov:skip=CKV_AWS_18: Access logging would need another bucket; CloudTrail already records API calls
  # checkov:skip=CKV2_AWS_62: Event notifications are not needed for a state bucket
  # checkov:skip=CKV_AWS_145: SSE-S3 instead of a KMS key saves 1 USD/month per account in the lab
  bucket = "tfstate-${var.account_id}-${var.region}"

  # A state bucket must survive `terraform destroy` mistakes. To really delete it at teardown,
  # set this to false, apply, empty the bucket, then destroy.
  force_destroy = false

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled" # every state write is a new version: your undo button
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    object_ownership = "BucketOwnerEnforced" # ACLs off
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

# Deny any request that is not HTTPS.
data "aws_iam_policy_document" "state_bucket" {
  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.state.arn,
      "${aws_s3_bucket.state.arn}/*",
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = data.aws_iam_policy_document.state_bucket.json
}
