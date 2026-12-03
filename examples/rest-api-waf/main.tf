# A Rust function behind a REST API with a WAFv2 web ACL, a custom domain and a
# VPC attachment. REST rather than HTTP because WAFv2 can only be associated
# with a REST API stage.

terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0.0, < 7.0.0"
    }
  }
}

provider "aws" {
  region = var.region
}

module "api" {
  source = "../../"

  name        = "edge-api"
  description = "Rust REST API behind a web ACL"
  binary_path = var.binary_path

  architecture = "arm64"
  memory_mb    = 512
  timeout      = 15

  environment = {
    RUST_LOG = "warn"
  }

  log_retention_days = 365

  tracing_enabled       = true
  dead_letter_queue_arn = "arn:aws:sqs:${var.region}:${var.account_id}:edge-api-dlq"

  # Private subnets, because this function talks to RDS. The generated policy
  # gains exactly one wildcard-resource statement for ENI management, which AWS
  # does not support at resource level.
  vpc = {
    subnet_ids         = var.subnet_ids
    security_group_ids = var.security_group_ids
  }

  grants = {
    secrets = [
      { arn = "arn:aws:secretsmanager:${var.region}:${var.account_id}:secret:prod/edge-db-XyZ123" },
    ]
    sqs_queues = [
      {
        arn     = "arn:aws:sqs:${var.region}:${var.account_id}:edge-events"
        actions = ["sqs:SendMessage"]
      },
    ]
  }

  api = {
    type            = "rest"
    stage_name      = "live"
    domain          = var.domain
    certificate_arn = var.certificate_arn

    waf            = true
    waf_rate_limit = 500
    # Common, KnownBadInputs and IpReputation are always applied; this adds to them.
    waf_extra_managed_rule_groups = ["AWSManagedRulesSQLiRuleSet"]

    throttle = {
      burst_limit = 100
      rate_limit  = 50
    }
  }

  github_oidc = {
    repository   = "widentonline/edge-api"
    environments = ["production"]
    tags         = ["v1.0.0"]
  }

  tags = {
    Project = "edge-api"
  }
}
