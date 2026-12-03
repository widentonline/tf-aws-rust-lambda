# ---------------------------------------------------------------------------
# Rust on AWS Lambda: function, encryption key and log group.
#
# The function is an OS-only runtime ("provided.*"), which is what a compiled
# Rust binary needs: the archive carries one executable named by var.handler and
# Lambda runs it directly, so there is no bootstrap shell script in the package.
# ---------------------------------------------------------------------------

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
  region     = data.aws_region.current.region

  log_group_name     = "/aws/lambda/${var.name}"
  api_log_group_name = "/aws/apigateway/${var.name}"

  # Both maps land on the function as environment variables. The split exists so
  # that values in secret_environment stay out of plan output and state diffs.
  all_environment = merge(var.environment, var.secret_environment)
  has_environment = length(local.all_environment) > 0

  kms_key_arn = var.kms.create ? aws_kms_key.this[0].arn : var.kms.key_arn

  api_enabled   = var.api != null
  api_is_http   = local.api_enabled && var.api.type == "http"
  api_is_rest   = local.api_enabled && var.api.type == "rest"
  waf_enabled   = local.api_enabled && var.api.waf
  api_stage     = local.api_enabled ? coalesce(var.api.stage_name, local.api_is_http ? "$default" : "live") : null
  api_domain    = local.api_enabled ? var.api.domain : null
  custom_domain = local.api_domain != null

  tags = var.tags
}

# ---------------------------------------------------------------------------
# Customer-managed key, used for the function's environment variables and for
# the log groups. Rotation is on; AWS rotates the backing key once a year.
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "kms" {
  # checkov:skip=CKV_AWS_109: this is a KMS key policy, not an identity policy. Resource = "*" inside a key policy means "this key", and the account-root statement is the pattern AWS requires for the key to stay manageable.
  # checkov:skip=CKV_AWS_111: see above. The wildcard cannot reach any resource other than this key.
  # checkov:skip=CKV_AWS_356: see above.
  count = var.kms.create ? 1 : 0

  # The account root statement is what lets IAM policies in this account grant
  # use of the key at all. Without it the key is unmanageable.
  statement {
    sid       = "EnableIAMUserPermissions"
    effect    = "Allow"
    actions   = ["kms:*"]
    resources = ["*"]

    principals {
      type        = "AWS"
      identifiers = ["arn:${local.partition}:iam::${local.account_id}:root"]
    }
  }

  # CloudWatch Logs encrypts log data with the key on the way in and decrypts it
  # on read. The encryption-context condition limits that to this module's own
  # log groups, so the key cannot be used to read unrelated groups.
  statement {
    sid       = "AllowCloudWatchLogsForThisFunction"
    effect    = "Allow"
    actions   = ["kms:Encrypt*", "kms:Decrypt*", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:Describe*"]
    resources = ["*"]

    principals {
      type        = "Service"
      identifiers = ["logs.${local.region}.amazonaws.com"]
    }

    condition {
      test     = "ArnLike"
      variable = "kms:EncryptionContext:aws:logs:arn"
      values = [
        "arn:${local.partition}:logs:${local.region}:${local.account_id}:log-group:${local.log_group_name}",
        "arn:${local.partition}:logs:${local.region}:${local.account_id}:log-group:${local.api_log_group_name}",
      ]
    }
  }
}

resource "aws_kms_key" "this" {
  count = var.kms.create ? 1 : 0

  description              = "Environment variables and logs for the ${var.name} Lambda function"
  deletion_window_in_days  = var.kms.deletion_window_days
  enable_key_rotation      = true
  multi_region             = var.kms.multi_region
  key_usage                = "ENCRYPT_DECRYPT"
  customer_master_key_spec = "SYMMETRIC_DEFAULT"
  policy                   = data.aws_iam_policy_document.kms[0].json

  tags = local.tags
}

resource "aws_kms_alias" "this" {
  count = var.kms.create ? 1 : 0

  name          = "alias/${var.name}"
  target_key_id = aws_kms_key.this[0].key_id
}

# ---------------------------------------------------------------------------
# Log group, created before the function so that Lambda does not create an
# unencrypted one with no retention on first invocation.
# ---------------------------------------------------------------------------

resource "aws_cloudwatch_log_group" "lambda" {
  name              = local.log_group_name
  retention_in_days = var.log_retention_days
  kms_key_id        = local.kms_key_arn

  tags = local.tags
}

# ---------------------------------------------------------------------------
# The function
# ---------------------------------------------------------------------------

resource "aws_lambda_function" "this" {
  # checkov:skip=CKV_AWS_50: X-Ray tracing is available through var.tracing_enabled and is off by default, because it is billed per trace.
  # checkov:skip=CKV_AWS_116: a dead-letter target is available through var.dead_letter_queue_arn. It only applies to asynchronous invocations, which an API-fronted function does not receive.
  # checkov:skip=CKV_AWS_272: code signing needs a Signer profile this module does not own. Pass one by forking this resource; the module will not create a profile it cannot verify.
  function_name = var.name
  description   = var.description
  role          = aws_iam_role.lambda.arn

  runtime       = var.runtime
  handler       = var.handler
  architectures = [var.architecture]

  filename         = var.binary_path
  source_code_hash = var.binary_path != null ? filebase64sha256(var.binary_path) : null

  s3_bucket         = try(var.s3_package.bucket, null)
  s3_key            = try(var.s3_package.key, null)
  s3_object_version = try(var.s3_package.object_version, null)

  memory_size                    = var.memory_mb
  timeout                        = var.timeout
  reserved_concurrent_executions = var.reserved_concurrent_executions

  # Environment variables are encrypted at rest under the module's key rather
  # than the default Lambda-owned key, so access to them is auditable and can be
  # revoked by changing one key policy.
  kms_key_arn = local.has_environment ? local.kms_key_arn : null

  dynamic "environment" {
    for_each = local.has_environment ? [1] : []
    content {
      variables = local.all_environment
    }
  }

  ephemeral_storage {
    size = var.ephemeral_storage_mb
  }

  dynamic "tracing_config" {
    for_each = var.tracing_enabled ? [1] : []
    content {
      mode = "Active"
    }
  }

  dynamic "dead_letter_config" {
    for_each = var.dead_letter_queue_arn != null ? [var.dead_letter_queue_arn] : []
    content {
      target_arn = dead_letter_config.value
    }
  }

  dynamic "vpc_config" {
    for_each = var.vpc != null ? [var.vpc] : []
    content {
      subnet_ids         = vpc_config.value.subnet_ids
      security_group_ids = vpc_config.value.security_group_ids
    }
  }

  tags = local.tags

  depends_on = [
    aws_cloudwatch_log_group.lambda,
    aws_iam_role_policy.lambda,
  ]

  lifecycle {
    precondition {
      condition     = (var.binary_path == null) != (var.s3_package == null)
      error_message = "Set exactly one of binary_path or s3_package."
    }
  }
}
