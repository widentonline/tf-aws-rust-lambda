# ---------------------------------------------------------------------------
# Execution role.
#
# One role per function, with an inline policy built from the `grants` input.
# Every statement names concrete ARNs. The one exception is the ENI statement a
# VPC-attached function needs, which AWS does not support at resource level; it
# is only emitted when var.vpc is set.
# ---------------------------------------------------------------------------

locals {
  default_actions = {
    dynamodb = [
      "dynamodb:BatchGetItem",
      "dynamodb:BatchWriteItem",
      "dynamodb:ConditionCheckItem",
      "dynamodb:DeleteItem",
      "dynamodb:DescribeTable",
      "dynamodb:GetItem",
      "dynamodb:PutItem",
      "dynamodb:Query",
      "dynamodb:Scan",
      "dynamodb:UpdateItem",
    ]
    s3_object = [
      "s3:DeleteObject",
      "s3:GetObject",
      "s3:PutObject",
    ]
    s3_bucket = [
      "s3:GetBucketLocation",
      "s3:ListBucket",
    ]
    sqs = [
      "sqs:ChangeMessageVisibility",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
      "sqs:GetQueueUrl",
      "sqs:ReceiveMessage",
      "sqs:SendMessage",
    ]
    sns = [
      "sns:Publish",
    ]
    secrets = [
      "secretsmanager:DescribeSecret",
      "secretsmanager:GetSecretValue",
    ]
    ssm = [
      "ssm:GetParameter",
      "ssm:GetParameters",
      "ssm:GetParametersByPath",
    ]
    kms = [
      "kms:Decrypt",
      "kms:DescribeKey",
      "kms:GenerateDataKey",
    ]
  }

  # Writing to the log group the module created. CreateLogGroup is deliberately
  # absent: the group already exists, with retention and a key on it, and a
  # function that can create log groups can create unencrypted ones.
  statement_logs = [{
    sid       = "WriteOwnLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.lambda.arn}:*"]
  }]

  # Lambda decrypts the function's environment variables at invocation time
  # using the execution role, so the role needs Decrypt on the key that
  # encrypted them, and nothing else on that key.
  statement_env_key = local.has_environment ? [{
    sid       = "DecryptOwnEnvironment"
    actions   = ["kms:Decrypt"]
    resources = [local.kms_key_arn]
  }] : []

  # ENI management for a VPC-attached function. ec2:CreateNetworkInterface and
  # its siblings do not accept a resource ARN, which is why this is the only
  # wildcard resource in the policy. It is omitted entirely when var.vpc is null.
  statement_vpc = var.vpc != null ? [{
    sid = "ManageVpcNetworkInterfaces"
    actions = [
      "ec2:AssignPrivateIpAddresses",
      "ec2:CreateNetworkInterface",
      "ec2:DeleteNetworkInterface",
      "ec2:DescribeNetworkInterfaces",
      "ec2:DescribeSubnets",
      "ec2:UnassignPrivateIpAddresses",
    ]
    resources = ["*"]
  }] : []

  # X-Ray's write actions do not accept a resource ARN, so this is the second
  # and last wildcard in the policy. Only emitted when tracing is switched on.
  statement_xray = var.tracing_enabled ? [{
    sid       = "WriteXRayTraces"
    actions   = ["xray:PutTelemetryRecords", "xray:PutTraceSegments"]
    resources = ["*"]
  }] : []

  statement_dlq = var.dead_letter_queue_arn != null ? [{
    sid       = "SendToDeadLetterTarget"
    actions   = strcontains(var.dead_letter_queue_arn, ":sqs:") ? ["sqs:SendMessage"] : ["sns:Publish"]
    resources = [var.dead_letter_queue_arn]
  }] : []

  statements_dynamodb = [
    for i, g in var.grants.dynamodb_tables : {
      sid       = "DynamoDb${i}"
      actions   = coalesce(g.actions, local.default_actions.dynamodb)
      resources = [g.arn, "${g.arn}/index/*"]
    }
  ]

  statements_s3_objects = [
    for i, g in var.grants.s3_buckets : {
      sid       = "S3Objects${i}"
      actions   = coalesce(g.actions, local.default_actions.s3_object)
      resources = ["${g.arn}/${g.key_prefix}"]
    }
  ]

  statements_s3_buckets = [
    for i, g in var.grants.s3_buckets : {
      sid       = "S3Bucket${i}"
      actions   = coalesce(g.bucket_actions, local.default_actions.s3_bucket)
      resources = [g.arn]
    }
  ]

  statements_sqs = [
    for i, g in var.grants.sqs_queues : {
      sid       = "Sqs${i}"
      actions   = coalesce(g.actions, local.default_actions.sqs)
      resources = [g.arn]
    }
  ]

  statements_sns = [
    for i, g in var.grants.sns_topics : {
      sid       = "Sns${i}"
      actions   = coalesce(g.actions, local.default_actions.sns)
      resources = [g.arn]
    }
  ]

  statements_secrets = [
    for i, g in var.grants.secrets : {
      sid       = "Secret${i}"
      actions   = coalesce(g.actions, local.default_actions.secrets)
      resources = [g.arn]
    }
  ]

  statements_ssm = [
    for i, g in var.grants.ssm_parameters : {
      sid       = "SsmParameter${i}"
      actions   = coalesce(g.actions, local.default_actions.ssm)
      resources = [g.arn]
    }
  ]

  statements_kms = [
    for i, g in var.grants.kms_keys : {
      sid       = "KmsKey${i}"
      actions   = coalesce(g.actions, local.default_actions.kms)
      resources = [g.arn]
    }
  ]

  statements_invoke = [
    for i, g in var.grants.invoke_functions : {
      sid       = "InvokeFunction${i}"
      actions   = ["lambda:InvokeFunction"]
      resources = [g.arn, "${g.arn}:*"]
    }
  ]

  generated_statements = concat(
    local.statement_logs,
    local.statement_env_key,
    local.statement_vpc,
    local.statement_xray,
    local.statement_dlq,
    local.statements_dynamodb,
    local.statements_s3_objects,
    local.statements_s3_buckets,
    local.statements_sqs,
    local.statements_sns,
    local.statements_secrets,
    local.statements_ssm,
    local.statements_kms,
    local.statements_invoke,
  )
}

data "aws_iam_policy_document" "lambda_trust" {
  # checkov:skip=CKV_AWS_358: not a GitHub OIDC policy.
  statement {
    sid     = "LambdaAssumeRole"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "lambda" {
  # checkov:skip=CKV_AWS_356: the only "*" resources this document can contain are the ENI statement (var.vpc) and the X-Ray statement (var.tracing_enabled); AWS does not support resource-level permissions for either action set. Every other statement names concrete ARNs, and extra_policy_statements rejects "*".
  # checkov:skip=CKV_AWS_111: see above.
  # checkov:skip=CKV_AWS_109: see above.
  dynamic "statement" {
    for_each = local.generated_statements
    content {
      sid       = statement.value.sid
      effect    = "Allow"
      actions   = statement.value.actions
      resources = statement.value.resources
    }
  }

  dynamic "statement" {
    for_each = var.extra_policy_statements
    content {
      sid       = coalesce(statement.value.sid, "Extra${statement.key}")
      effect    = statement.value.effect
      actions   = statement.value.actions
      resources = statement.value.resources

      dynamic "condition" {
        for_each = statement.value.condition
        content {
          test     = condition.key
          variable = keys(condition.value)[0]
          values   = values(condition.value)[0]
        }
      }
    }
  }
}

resource "aws_iam_role" "lambda" {
  name                  = "${var.name}-lambda"
  description           = "Execution role for the ${var.name} Lambda function"
  assume_role_policy    = data.aws_iam_policy_document.lambda_trust.json
  force_detach_policies = true

  tags = local.tags
}

resource "aws_iam_role_policy" "lambda" {
  name   = "${var.name}-lambda"
  role   = aws_iam_role.lambda.id
  policy = data.aws_iam_policy_document.lambda.json
}
