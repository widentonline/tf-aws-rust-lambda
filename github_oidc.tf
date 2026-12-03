# ---------------------------------------------------------------------------
# GitHub Actions deploy role, assumed over OIDC. No AWS access key is stored
# in the repository.
#
# The trust policy is conditioned on both the audience and an exact subject.
# The subject list is built from var.github_oidc and can never be empty or
# contain a wildcard: variables.tf rejects both. An unconditioned
# sts:AssumeRoleWithWebIdentity on this provider would be assumable by any
# workflow in any repository on GitHub.
# ---------------------------------------------------------------------------

locals {
  oidc_enabled = var.github_oidc != null

  oidc_subjects = local.oidc_enabled ? concat(
    [for b in var.github_oidc.branches : "repo:${var.github_oidc.repository}:ref:refs/heads/${b}"],
    [for t in var.github_oidc.tags : "repo:${var.github_oidc.repository}:ref:refs/tags/${t}"],
    [for e in var.github_oidc.environments : "repo:${var.github_oidc.repository}:environment:${e}"],
    var.github_oidc.pull_request ? ["repo:${var.github_oidc.repository}:pull_request"] : [],
  ) : []

  oidc_provider_arn = !local.oidc_enabled ? null : (
    var.github_oidc.create_provider
    ? aws_iam_openid_connect_provider.github[0].arn
    : "arn:${local.partition}:iam::${local.account_id}:oidc-provider/token.actions.githubusercontent.com"
  )

  oidc_role_name = local.oidc_enabled ? coalesce(var.github_oidc.role_name, "${var.name}-github-deploy") : null
}

resource "aws_iam_openid_connect_provider" "github" {
  count = local.oidc_enabled && var.github_oidc.create_provider ? 1 : 0

  url = "https://token.actions.githubusercontent.com"

  # Only the STS audience. Leaving this empty, or adding another audience, would
  # let tokens minted for a different service be used here.
  client_id_list = ["sts.amazonaws.com"]

  tags = local.tags
}

data "aws_iam_policy_document" "github_trust" {
  # checkov:skip=CKV_AWS_358: the check reads the sub values out of the HCL, and here they come from local.oidc_subjects, which it cannot resolve. The rendered policy is StringEquals on an exact list such as ["repo:owner/name:ref:refs/heads/main"]; variables.tf rejects wildcards and an empty subject list. See "Verifying it locally" in the README for the command that prints the rendered policy.
  count = local.oidc_enabled ? 1 : 0

  statement {
    sid     = "GitHubActionsAssumeRole"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    # StringEquals, not StringLike: every subject here is a literal value, so
    # there is nothing for a wildcard to widen.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.oidc_subjects
    }
  }
}

data "aws_iam_policy_document" "github_deploy" {
  count = local.oidc_enabled ? 1 : 0

  statement {
    sid    = "UpdateThisFunctionOnly"
    effect = "Allow"
    actions = concat([
      "lambda:GetFunction",
      "lambda:GetFunctionConfiguration",
      "lambda:PublishVersion",
      "lambda:UpdateFunctionCode",
    ], var.github_oidc.extra_actions)
    resources = [
      aws_lambda_function.this.arn,
      "${aws_lambda_function.this.arn}:*",
    ]
  }

  # Only when the package is delivered through S3: the exact key, nothing else
  # in the bucket.
  dynamic "statement" {
    for_each = var.s3_package != null ? [var.s3_package] : []
    content {
      sid       = "UploadPackage"
      effect    = "Allow"
      actions   = ["s3:PutObject"]
      resources = ["arn:${local.partition}:s3:::${statement.value.bucket}/${statement.value.key}"]
    }
  }
}

resource "aws_iam_role" "github" {
  count = local.oidc_enabled ? 1 : 0

  name                 = local.oidc_role_name
  description          = "GitHub Actions deploy role for ${var.github_oidc.repository}"
  assume_role_policy   = data.aws_iam_policy_document.github_trust[0].json
  max_session_duration = var.github_oidc.max_session_duration

  tags = local.tags
}

resource "aws_iam_role_policy" "github" {
  count = local.oidc_enabled ? 1 : 0

  name   = local.oidc_role_name
  role   = aws_iam_role.github[0].id
  policy = data.aws_iam_policy_document.github_deploy[0].json
}
