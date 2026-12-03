# A Rust function behind an HTTP API, with a generated execution policy and a
# GitHub Actions deploy role. No WAF: a web ACL cannot be attached to an HTTP
# API, so see ../rest-api-waf for that.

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

  name        = "security-api"
  description = "Rust HTTP API"
  binary_path = var.binary_path

  architecture = "arm64"
  memory_mb    = 256
  timeout      = 10

  environment = {
    RUST_LOG = "info"
  }

  secret_environment = {
    DATABASE_URL = var.database_url
  }

  log_retention_days = 365

  # The execution policy is built from exactly these resources.
  grants = {
    dynamodb_tables = [
      { arn = "arn:aws:dynamodb:${var.region}:${var.account_id}:table/sessions" },
    ]
    secrets = [
      { arn = "arn:aws:secretsmanager:${var.region}:${var.account_id}:secret:prod/api-signing-key-AbCdEf" },
    ]
    s3_buckets = [
      {
        arn        = "arn:aws:s3:::security-api-uploads"
        key_prefix = "incoming/*"
        actions    = ["s3:PutObject"]
      },
    ]
  }

  api = {
    type = "http"
    throttle = {
      burst_limit = 200
      rate_limit  = 100
    }
  }

  github_oidc = {
    repository = "widentonline/security-api"
    branches   = ["main"]
  }

  tags = {
    Project = "security-api"
    Owner   = "platform"
  }
}
