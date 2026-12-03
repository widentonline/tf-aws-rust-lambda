# ---------------------------------------------------------------------------
# Function identity and code
# ---------------------------------------------------------------------------

variable "name" {
  description = "Name of the Lambda function. Also used as the prefix for the role, key alias, log group, API and web ACL."
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z0-9][a-zA-Z0-9_-]{0,55}$", var.name))
    error_message = "name must be 1-56 characters of letters, digits, hyphen or underscore, and must start with a letter or digit."
  }
}

variable "description" {
  description = "Description recorded on the Lambda function."
  type        = string
  default     = ""
}

variable "binary_path" {
  description = <<-EOT
    Path to a zip archive containing the Rust binary as `bootstrap`, for example the
    output of `cargo lambda build --release --arm64 --output-format zip`.
    Set either this or `s3_package`, not both.
  EOT
  type        = string
  default     = null
}

variable "s3_package" {
  description = "S3 location of the zip archive, as an alternative to `binary_path`."
  type = object({
    bucket         = string
    key            = string
    object_version = optional(string)
  })
  default = null
}

variable "handler" {
  description = "Handler name. For the `provided.*` runtimes this is the name of the executable inside the archive."
  type        = string
  default     = "bootstrap"
}

variable "runtime" {
  description = "Lambda runtime. Only the OS-only runtimes are supported, because the module packages a compiled binary."
  type        = string
  default     = "provided.al2023"

  validation {
    condition     = contains(["provided.al2023", "provided.al2"], var.runtime)
    error_message = "runtime must be provided.al2023 or provided.al2."
  }
}

variable "architecture" {
  description = "Instruction set for the function. arm64 runs on AWS Graviton."
  type        = string
  default     = "arm64"

  validation {
    condition     = contains(["arm64", "x86_64"], var.architecture)
    error_message = "architecture must be arm64 or x86_64."
  }
}

variable "memory_mb" {
  description = "Memory allocated to the function, in MiB. CPU share scales with it."
  type        = number
  default     = 256

  validation {
    condition     = var.memory_mb >= 128 && var.memory_mb <= 10240
    error_message = "memory_mb must be between 128 and 10240."
  }
}

variable "timeout" {
  description = "Function timeout in seconds."
  type        = number
  default     = 10

  validation {
    condition     = var.timeout >= 1 && var.timeout <= 900
    error_message = "timeout must be between 1 and 900 seconds."
  }
}

variable "ephemeral_storage_mb" {
  description = "Size of the function's /tmp directory, in MiB."
  type        = number
  default     = 512

  validation {
    condition     = var.ephemeral_storage_mb >= 512 && var.ephemeral_storage_mb <= 10240
    error_message = "ephemeral_storage_mb must be between 512 and 10240."
  }
}

variable "reserved_concurrent_executions" {
  description = "Reserved concurrency for the function. -1 leaves it unreserved."
  type        = number
  default     = -1
}

variable "environment" {
  description = "Plain environment variables. Still encrypted at rest under the module's key."
  type        = map(string)
  default     = {}
}

variable "secret_environment" {
  description = "Environment variables that must not appear in Terraform output. Merged with `environment` on the function."
  type        = map(string)
  default     = {}
  sensitive   = true
}

# ---------------------------------------------------------------------------
# Encryption and logs
# ---------------------------------------------------------------------------

variable "kms" {
  description = <<-EOT
    Encryption key used for environment variables and for the log group.
    Leave `create = true` to have the module make a customer-managed key with
    annual rotation enabled. Set `create = false` and `key_arn` to bring your own;
    that key's policy must already allow `logs.<region>.amazonaws.com`.
  EOT
  type = object({
    create               = optional(bool, true)
    key_arn              = optional(string)
    deletion_window_days = optional(number, 30)
    multi_region         = optional(bool, false)
  })
  default = {}

  validation {
    condition     = var.kms.create || var.kms.key_arn != null
    error_message = "Set kms.key_arn when kms.create is false."
  }

  validation {
    condition     = var.kms.deletion_window_days >= 7 && var.kms.deletion_window_days <= 30
    error_message = "kms.deletion_window_days must be between 7 and 30."
  }
}

variable "log_retention_days" {
  description = "Retention for the function log group and, when an API is created, for the API access log group. One year by default, which is what most audit regimes expect; shorten it deliberately."
  type        = number
  default     = 365

  validation {
    condition = contains(
      [1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653],
      var.log_retention_days
    )
    error_message = "log_retention_days must be one of the retention periods CloudWatch Logs accepts."
  }
}

# ---------------------------------------------------------------------------
# Networking
# ---------------------------------------------------------------------------

variable "vpc" {
  description = <<-EOT
    Attach the function to a VPC. Leave null unless the function needs to reach
    private addresses: a VPC-attached function needs the ENI permissions below,
    which are the only statement in the generated policy that cannot be scoped
    to a resource.
  EOT
  type = object({
    subnet_ids         = list(string)
    security_group_ids = list(string)
  })
  default = null

  validation {
    condition     = var.vpc == null || (length(var.vpc.subnet_ids) > 0 && length(var.vpc.security_group_ids) > 0)
    error_message = "vpc.subnet_ids and vpc.security_group_ids must each hold at least one id."
  }
}

# ---------------------------------------------------------------------------
# Generated execution policy
# ---------------------------------------------------------------------------

variable "grants" {
  description = <<-EOT
    What the function is allowed to do. Each entry names a concrete resource ARN,
    and the module turns the set into the function's inline execution policy.
    Omit `actions` to take the default action set for that resource type;
    the defaults are listed in the README.
  EOT
  type = object({
    dynamodb_tables = optional(list(object({
      arn     = string
      actions = optional(list(string))
    })), [])
    s3_buckets = optional(list(object({
      arn            = string
      key_prefix     = optional(string, "*")
      actions        = optional(list(string))
      bucket_actions = optional(list(string))
    })), [])
    sqs_queues = optional(list(object({
      arn     = string
      actions = optional(list(string))
    })), [])
    sns_topics = optional(list(object({
      arn     = string
      actions = optional(list(string))
    })), [])
    secrets = optional(list(object({
      arn     = string
      actions = optional(list(string))
    })), [])
    ssm_parameters = optional(list(object({
      arn     = string
      actions = optional(list(string))
    })), [])
    kms_keys = optional(list(object({
      arn     = string
      actions = optional(list(string))
    })), [])
    invoke_functions = optional(list(object({
      arn = string
    })), [])
  })
  default = {}

  validation {
    condition = alltrue([
      for g in var.grants.dynamodb_tables : can(regex("^arn:aws[a-z-]*:dynamodb:", g.arn))
    ])
    error_message = "Every grants.dynamodb_tables entry must be a DynamoDB ARN."
  }

  validation {
    condition = alltrue([
      for g in var.grants.s3_buckets : can(regex("^arn:aws[a-z-]*:s3:::?[^*]", g.arn))
    ])
    error_message = "Every grants.s3_buckets entry must be an S3 bucket ARN and must not start with a wildcard."
  }

  validation {
    condition = alltrue([
      for g in var.grants.sqs_queues : can(regex("^arn:aws[a-z-]*:sqs:", g.arn))
    ])
    error_message = "Every grants.sqs_queues entry must be an SQS ARN."
  }

  validation {
    condition = alltrue([
      for g in var.grants.sns_topics : can(regex("^arn:aws[a-z-]*:sns:", g.arn))
    ])
    error_message = "Every grants.sns_topics entry must be an SNS ARN."
  }

  validation {
    condition = alltrue([
      for g in var.grants.secrets : can(regex("^arn:aws[a-z-]*:secretsmanager:", g.arn))
    ])
    error_message = "Every grants.secrets entry must be a Secrets Manager ARN."
  }

  validation {
    condition = alltrue([
      for g in var.grants.ssm_parameters : can(regex("^arn:aws[a-z-]*:ssm:", g.arn))
    ])
    error_message = "Every grants.ssm_parameters entry must be an SSM ARN."
  }

  validation {
    condition = alltrue([
      for g in var.grants.kms_keys : can(regex("^arn:aws[a-z-]*:kms:", g.arn))
    ])
    error_message = "Every grants.kms_keys entry must be a KMS ARN."
  }

  validation {
    condition = alltrue([
      for g in var.grants.invoke_functions : can(regex("^arn:aws[a-z-]*:lambda:", g.arn))
    ])
    error_message = "Every grants.invoke_functions entry must be a Lambda ARN."
  }
}

variable "extra_policy_statements" {
  description = <<-EOT
    Escape hatch for permissions the typed grants cannot express. Each statement
    must name at least one resource; `resources = ["*"]` is rejected, so the
    escape hatch cannot quietly become an administrator policy.
  EOT
  type = list(object({
    sid       = optional(string)
    effect    = optional(string, "Allow")
    actions   = list(string)
    resources = list(string)
    condition = optional(map(map(list(string))), {})
  }))
  default = []

  validation {
    condition = alltrue([
      for s in var.extra_policy_statements :
      length(s.resources) > 0 && !contains(s.resources, "*") && length(s.actions) > 0
    ])
    error_message = "Each extra_policy_statements entry needs at least one action and at least one resource, and may not use \"*\" as a resource."
  }

  validation {
    condition = alltrue([
      for s in var.extra_policy_statements : contains(["Allow", "Deny"], s.effect)
    ])
    error_message = "extra_policy_statements effect must be Allow or Deny."
  }
}

# ---------------------------------------------------------------------------
# API in front of the function
# ---------------------------------------------------------------------------

variable "api" {
  description = <<-EOT
    Create an API in front of the function. Leave null to deploy the function alone.

    `type = "http"` makes an API Gateway v2 HTTP API: cheaper, faster, and the
    default. `type = "rest"` makes an API Gateway v1 REST API.

    A WAFv2 web ACL can only be associated with a REST API stage, so `waf = true`
    requires `type = "rest"`. AWS does not support associating a web ACL with an
    HTTP API; see the README.
  EOT
  type = object({
    type            = optional(string, "http")
    stage_name      = optional(string)
    domain          = optional(string)
    certificate_arn = optional(string)
    waf             = optional(bool, false)
    waf_rate_limit  = optional(number, 2000)
    # Three managed rule groups are always applied and cannot be removed; see
    # waf.tf. This list adds to them.
    waf_extra_managed_rule_groups = optional(list(string), [])
    throttle = optional(object({
      burst_limit = number
      rate_limit  = number
    }))
  })
  default = null

  validation {
    condition     = var.api == null || contains(["http", "rest"], try(var.api.type, "http"))
    error_message = "api.type must be http or rest."
  }

  validation {
    condition     = var.api == null || !try(var.api.waf, false) || try(var.api.type, "http") == "rest"
    error_message = "api.waf = true requires api.type = \"rest\": WAFv2 cannot be associated with an API Gateway HTTP API."
  }

  validation {
    condition     = var.api == null || (try(var.api.domain, null) == null) == (try(var.api.certificate_arn, null) == null)
    error_message = "Set api.domain and api.certificate_arn together, or neither."
  }

  validation {
    condition     = var.api == null || try(var.api.waf_rate_limit, 2000) >= 10
    error_message = "api.waf_rate_limit must be at least 10, the lowest limit WAFv2 accepts."
  }

}

# ---------------------------------------------------------------------------
# GitHub Actions OIDC deploy role
# ---------------------------------------------------------------------------

variable "github_oidc" {
  description = <<-EOT
    Create a deploy role that GitHub Actions can assume over OIDC, so no AWS
    access key is stored in the repository.

    The trust policy is always conditioned on a concrete subject: at least one of
    `branches`, `tags`, `environments` or `pull_request` must be set, and the
    module builds the `sub` claim from `repository` plus those values. There is
    no input that produces a role trusted for every repository or every ref.

    Set `create_provider = true` only if the account does not already have the
    GitHub OIDC provider; there can be one per account.
  EOT
  type = object({
    repository           = string
    branches             = optional(list(string), [])
    tags                 = optional(list(string), [])
    environments         = optional(list(string), [])
    pull_request         = optional(bool, false)
    create_provider      = optional(bool, false)
    extra_actions        = optional(list(string), [])
    role_name            = optional(string)
    max_session_duration = optional(number, 3600)
  })
  default = null

  validation {
    condition     = var.github_oidc == null || can(regex("^[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*$", var.github_oidc.repository))
    error_message = "github_oidc.repository must be owner/name, with no wildcard."
  }

  validation {
    condition = var.github_oidc == null || (
      length(var.github_oidc.branches) +
      length(var.github_oidc.tags) +
      length(var.github_oidc.environments) +
      (var.github_oidc.pull_request ? 1 : 0)
    ) > 0
    error_message = "Set at least one of github_oidc.branches, tags, environments or pull_request. An unconditioned trust policy would trust every repository on GitHub."
  }

  validation {
    condition = var.github_oidc == null || alltrue([
      for v in concat(var.github_oidc.branches, var.github_oidc.tags, var.github_oidc.environments) :
      !strcontains(v, "*") && !strcontains(v, ":") && length(v) > 0
    ])
    error_message = "github_oidc branches, tags and environments must be literal names: no wildcards and no colons."
  }

  validation {
    condition     = var.github_oidc == null || (var.github_oidc.max_session_duration >= 900 && var.github_oidc.max_session_duration <= 43200)
    error_message = "github_oidc.max_session_duration must be between 900 and 43200 seconds."
  }
}

variable "tracing_enabled" {
  description = <<-EOT
    Turn on AWS X-Ray active tracing for the function and, for a REST API, for
    the stage. Off by default: it costs money per trace, and it adds the only
    other wildcard-resource statement to the generated policy, because
    xray:PutTraceSegments does not accept a resource ARN.
  EOT
  type        = bool
  default     = false
}

variable "dead_letter_queue_arn" {
  description = <<-EOT
    SQS queue or SNS topic that receives the event when an asynchronous
    invocation fails after its retries. Only affects asynchronous invocations;
    an API request is synchronous and never reaches it. The generated policy
    gains send permission on this one ARN.
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.dead_letter_queue_arn == null || can(regex("^arn:aws[a-z-]*:(sqs|sns):", var.dead_letter_queue_arn))
    error_message = "dead_letter_queue_arn must be an SQS or SNS ARN."
  }
}

variable "tags" {
  description = "Tags applied to every resource the module creates that supports tagging."
  type        = map(string)
  default     = {}
}
