# Terraform AWS Rust Lambda

A Terraform module that deploys a compiled Rust binary to AWS Lambda on ARM64,
together with the API Gateway, WAF, customer-managed key, log groups and IAM
roles that belong around it.

<p align="center">
  <a href="https://webdirect.dev"><img src="docs/logos/webdirect.png" alt="WebDirect" height="72"></a>
  &nbsp;&nbsp;
  <a href="https://teninvent.ro"><img src="docs/logos/teninvent.png" alt="TEN INVENT" height="72"></a>
</p>

<p align="center">
  Created by <a href="https://webdirect.dev">WebDirect</a> and <a href="https://teninvent.ro">TEN INVENT</a>.<br>
  Contact <a href="mailto:office@webdirect.dev">office@webdirect.dev</a>
  · <a href="mailto:office@teninvent.ro">office@teninvent.ro</a>
</p>

The function itself is one resource. The module exists for the rest: an
execution policy derived from the resources you declared rather than copied from
a wildcard, environment variables encrypted under a key that rotates, a web ACL
in front of the API, and a GitHub Actions deploy role whose trust policy names
one repository and one ref.

## What it does

- **ARM64 by default**, on the `provided.al2023` OS-only runtime. The archive
  carries one executable, so there is no bootstrap shell script in the package.
- **One execution role per function**, with an inline policy built from the
  `grants` input. Every statement names concrete ARNs. Exactly two statements can
  carry `Resource = "*"`, and only when you ask for the feature that needs them:
  ENI management for a VPC-attached function and trace writes for X-Ray. AWS does
  not support resource-level permissions for either.
- **A customer-managed KMS key** with `enable_key_rotation = true`, used for the
  function's environment variables and for both log groups. Its key policy limits
  CloudWatch Logs to this module's own log groups through an encryption-context
  condition.
- **An API in front of the function**: an API Gateway v2 HTTP API by default, or
  a v1 REST API, both with JSON access logs to an encrypted log group.
- **A WAFv2 web ACL** with three managed rule groups that cannot be switched off
  and an IP rate rule, associated with the REST API stage.
- **GitHub Actions OIDC**: a deploy role whose trust policy is conditioned on the
  STS audience and on an exact `sub` claim built from one repository plus the
  branches, tags or environments you name. There is no input that produces a role
  trusted for every repository or every ref.
- **Optional VPC attachment**, optional X-Ray tracing, optional dead-letter
  target. All three are off unless asked for, so a function that needs none of
  them gets none of their permissions.

### The WAF and the API type

AWS can associate a WAFv2 web ACL with a CloudFront distribution, an ALB, an
**API Gateway v1 REST API stage**, AppSync, a Cognito user pool, App Runner or
Verified Access. It cannot associate one with an API Gateway v2 HTTP API.

So `api.waf = true` requires `api.type = "rest"`, and the module rejects the
combination at `terraform validate` time rather than silently creating a web ACL
that protects nothing:

```
api.waf = true requires api.type = "rest": WAFv2 cannot be associated with an
API Gateway HTTP API.
```

An earlier draft of this README promised a WAF in front of an HTTP API. That is
not something AWS supports, and the module does not pretend otherwise. If you
want both an HTTP API and a WAF you need a CloudFront distribution in between,
which this module does not create.

## Requirements

- Terraform >= 1.6.0 (exercised on 1.17.3)
- AWS provider >= 6.0.0, < 7.0.0 (exercised on 6.74.0)
- A built Lambda package, for example from
  `cargo lambda build --release --arm64 --output-format zip`

The provider floor is 6.0.0 because the module reads
`data.aws_region.current.region`, which only exists from provider 6 onwards.

## Use

This is the module block from `examples/http-api`, which `terraform validate` is run
against in CI, with `source` pointed at the repository instead of the relative
path the example uses:

```hcl
module "api" {
  source = "github.com/widentonline/tf-aws-rust-lambda"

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
```

`examples/rest-api-waf` shows the other shape: a REST API with the web ACL, a
custom domain, a VPC attachment, X-Ray and a dead-letter queue.

Both examples are published as source, not as a registry module. There is no
release on the Terraform Registry, so `source` is the repository URL.

## The generated policy

This is the actual execution policy the module renders for the grants in
`examples/rest-api-waf` plus a VPC attachment, X-Ray and a DLQ — produced by
reading `data.aws_iam_policy_document.lambda` with the account, region and log
group pinned to fixed values. Abbreviated, with action lists collapsed:

| Sid | Actions | Resource |
| --- | --- | --- |
| `WriteOwnLogs` | `logs:CreateLogStream`, `logs:PutLogEvents` | the function's own log group only |
| `DecryptOwnEnvironment` | `kms:Decrypt` | the module's key only |
| `ManageVpcNetworkInterfaces` | 6 `ec2:*NetworkInterface*` actions | `*` — AWS has no resource-level support |
| `WriteXRayTraces` | `xray:PutTraceSegments`, `xray:PutTelemetryRecords` | `*` — AWS has no resource-level support |
| `SendToDeadLetterTarget` | `sqs:SendMessage` or `sns:Publish` | the one target ARN |
| `DynamoDb0` | 10 table actions | `table/sessions` and `table/sessions/index/*` |
| `S3Objects0` | as declared | `arn:aws:s3:::uploads/incoming/*` |
| `S3Bucket0` | `s3:ListBucket`, `s3:GetBucketLocation` | the bucket ARN |
| `Secret0` | `secretsmanager:GetSecretValue`, `DescribeSecret` | the one secret ARN |

`logs:CreateLogGroup` is deliberately absent: the group already exists with
retention and a key on it, and a function that can create log groups can create
unencrypted ones.

Default action sets, used when a grant omits `actions`:

| Grant | Default actions |
| --- | --- |
| `dynamodb_tables` | `BatchGetItem`, `BatchWriteItem`, `ConditionCheckItem`, `DeleteItem`, `DescribeTable`, `GetItem`, `PutItem`, `Query`, `Scan`, `UpdateItem` |
| `s3_buckets` | objects: `GetObject`, `PutObject`, `DeleteObject`; bucket: `ListBucket`, `GetBucketLocation` |
| `sqs_queues` | `ChangeMessageVisibility`, `DeleteMessage`, `GetQueueAttributes`, `GetQueueUrl`, `ReceiveMessage`, `SendMessage` |
| `sns_topics` | `Publish` |
| `secrets` | `DescribeSecret`, `GetSecretValue` |
| `ssm_parameters` | `GetParameter`, `GetParameters`, `GetParametersByPath` |
| `kms_keys` | `Decrypt`, `DescribeKey`, `GenerateDataKey` |
| `invoke_functions` | `lambda:InvokeFunction` on the function and its versions |

`extra_policy_statements` is the escape hatch, and it rejects `resources = ["*"]`
so that it cannot quietly become an administrator policy.

## The GitHub Actions deploy role

`github_oidc = { repository = "widentonline/security-api", branches = ["main"], environments = ["production"] }`
renders this trust policy:

```json
{
  "Sid": "GitHubActionsAssumeRole",
  "Effect": "Allow",
  "Action": "sts:AssumeRoleWithWebIdentity",
  "Principal": {
    "Federated": "arn:aws:iam::111122223333:oidc-provider/token.actions.githubusercontent.com"
  },
  "Condition": {
    "StringEquals": {
      "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
      "token.actions.githubusercontent.com:sub": [
        "repo:widentonline/security-api:ref:refs/heads/main",
        "repo:widentonline/security-api:environment:production"
      ]
    }
  }
}
```

`StringEquals`, not `StringLike`: the subjects are literal, and `variables.tf`
rejects wildcards and colons inside branch, tag and environment names, rejects a
wildcard in `repository`, and rejects a configuration with no subject at all:

```
Set at least one of github_oidc.branches, tags, environments or pull_request.
An unconditioned trust policy would trust every repository on GitHub.
```

The role's own policy allows `lambda:GetFunction`,
`GetFunctionConfiguration`, `PublishVersion` and `UpdateFunctionCode` on this one
function and its versions, plus `s3:PutObject` on the exact package key when
`s3_package` is used. Nothing else.

## What it creates

| Resource | When |
| --- | --- |
| `aws_lambda_function` | always; `arm64` unless `architecture` says otherwise, outside a VPC unless `vpc` is set |
| `aws_iam_role` + `aws_iam_role_policy` | always; one role per function, inline policy from `grants` |
| `aws_cloudwatch_log_group` | always, for the function; a second one for API access logs |
| `aws_kms_key` + `aws_kms_alias` | unless `kms.create = false` |
| `aws_apigatewayv2_api`, integration, route, stage | `api.type = "http"` |
| `aws_api_gateway_rest_api`, proxy resource, two methods, two integrations, deployment, stage, method settings | `api.type = "rest"` |
| `aws_apigatewayv2_domain_name` / `aws_api_gateway_domain_name` + mapping | `api.domain` is set |
| `aws_wafv2_web_acl` + association | `api.waf = true` (REST only) |
| `aws_lambda_permission` | an API is created; `source_arn` is scoped to that API |
| `aws_iam_openid_connect_provider` | `github_oidc.create_provider = true` only — there can be one per account |
| `aws_iam_role` + `aws_iam_role_policy` for deploys | `github_oidc` is set |

## Variables

| Name | Type | Default | Notes |
| --- | --- | --- | --- |
| `name` | `string` | required | prefix for every resource |
| `description` | `string` | `""` | on the function |
| `binary_path` | `string` | `null` | local zip; set this or `s3_package`, not both |
| `s3_package` | `object` | `null` | `{ bucket, key, object_version }` |
| `handler` | `string` | `"bootstrap"` | executable name inside the archive |
| `runtime` | `string` | `"provided.al2023"` | or `provided.al2`; nothing else is accepted |
| `architecture` | `string` | `"arm64"` | or `x86_64` |
| `memory_mb` | `number` | `256` | 128–10240 |
| `timeout` | `number` | `10` | 1–900 seconds |
| `ephemeral_storage_mb` | `number` | `512` | 512–10240 |
| `reserved_concurrent_executions` | `number` | `-1` | `-1` leaves it unreserved |
| `environment` | `map(string)` | `{}` | encrypted at rest under the module's key |
| `secret_environment` | `map(string)` | `{}` | same, and marked sensitive |
| `kms` | `object` | `{}` | `{ create, key_arn, deletion_window_days, multi_region }` |
| `log_retention_days` | `number` | `365` | one of the periods CloudWatch Logs accepts |
| `vpc` | `object` | `null` | `{ subnet_ids, security_group_ids }` |
| `grants` | `object` | `{}` | the typed resource lists the policy is built from |
| `extra_policy_statements` | `list(object)` | `[]` | `resources = ["*"]` is rejected |
| `api` | `object` | `null` | `{ type, stage_name, domain, certificate_arn, waf, waf_rate_limit, waf_extra_managed_rule_groups, throttle }` |
| `github_oidc` | `object` | `null` | `{ repository, branches, tags, environments, pull_request, create_provider, extra_actions, role_name, max_session_duration }` |
| `tracing_enabled` | `bool` | `false` | X-Ray on the function and the REST stage |
| `dead_letter_queue_arn` | `string` | `null` | SQS or SNS; asynchronous invocations only |
| `tags` | `map(string)` | `{}` | on everything that supports tags |

## Outputs

`function_name`, `function_arn`, `function_invoke_arn`, `function_version`,
`execution_role_arn`, `execution_role_name`, `execution_policy_json`,
`kms_key_arn`, `kms_key_alias`, `log_group_name`, `log_group_arn`,
`api_log_group_name`, `api_id`, `api_endpoint`, `api_stage_arn`,
`custom_domain_target`, `custom_domain_zone_id`, `web_acl_arn`,
`github_deploy_role_arn`, `github_oidc_subjects`.

`execution_policy_json` is there so that a change to the generated policy shows
up as a diff in review, and `github_oidc_subjects` so that the exact trusted
subjects do too.

## What it does not do

This is the honest list. Nothing here is a to-do promise.

- **Nothing in this repository has been applied to an AWS account.** There is no
  AWS account behind it and no credentials. Verification is `terraform fmt`,
  `terraform init -backend=false`, `terraform validate` on the root module and on
  both examples, `checkov`, and reading the IAM policy documents with the account
  and region pinned. No `terraform plan` has run against the real AWS APIs, so
  no resource here is known to create successfully.
- **No cold-start measurement.** An earlier version of this README claimed cold
  start "under 18ms on Graviton2 and Graviton3". That number was never measured;
  it has been deleted rather than widened into a range. Measuring it needs an
  account, a deployed function and a load generator, none of which exist here.
- **It does not build the Rust binary.** You run `cargo lambda build` yourself
  and hand the module a zip. Whether that binary is statically linked is a
  property of your build, not of this module.
- **No API Gateway authoriser.** Both API shapes use `authorization = "NONE"` and
  hand the whole request to the function, which is where authentication belongs
  for a Rust service. There is no input for a JWT, Cognito or Lambda authoriser.
- **It does not create the account-level API Gateway CloudWatch Logs role.** REST
  API access logging needs that role once per account and region
  (`aws_api_gateway_account`). The module will not manage an account-wide
  resource; set it up yourself or access logs will stay empty.
- **No DNS.** A custom domain gets the API Gateway domain name and the mapping;
  the alias record is yours to create from `custom_domain_target` and
  `custom_domain_zone_id`.
- **No WAF logging destination**, no response caching, no code signing, no
  Lambda alias, no canary or weighted deployment, no provisioned concurrency.
- **No CloudFront**, which is why an HTTP API cannot have a WAF here.
- **Not on the Terraform Registry.** There is no published release and no
  version tag history to speak of; use the repository URL as `source`.
- **Only one Terraform and one provider version has actually been exercised**
  (1.17.3, AWS provider 6.74.0). The declared ranges are wider than what has
  been run.

## Verifying it locally

```sh
terraform fmt -check -recursive -diff
```

```sh
terraform init -backend=false && terraform validate
```

```sh
for dir in examples/*/; do terraform -chdir="$dir" init -backend=false && terraform -chdir="$dir" validate; done
```

```sh
checkov -d . --framework terraform --compact
```

None of these contacts AWS. The last reported run on an Apple M4 under macOS
27.2 with Terraform 1.17.3, AWS provider 6.74.0 and checkov 3.4.14: `fmt` clean,
`validate` clean for the root module and both examples, and checkov **81 passed,
0 failed, 34 skipped**.

Every skip is an inline `# checkov:skip=<id>: <reason>` comment at the resource
it applies to, covering twelve check ids:

| Check | Why it is skipped |
| --- | --- |
| `CKV_AWS_109`, `CKV_AWS_111`, `CKV_AWS_356` on `aws_iam_policy_document.kms` | it is a KMS key policy, where `Resource = "*"` means "this key"; the account-root statement is what AWS requires for the key to stay manageable |
| `CKV_AWS_109`, `CKV_AWS_111`, `CKV_AWS_356` on `aws_iam_policy_document.lambda` | the only `"*"` resources possible are the ENI and X-Ray statements, both opt-in, and neither action set accepts a resource ARN |
| `CKV_AWS_358` | the check reads `sub` values out of the HCL and cannot resolve `local.oidc_subjects`; the rendered policy is quoted above |
| `CKV_AWS_59`, `CKV_AWS_309` | `authorization = "NONE"` is the design, as above |
| `CKV_AWS_50`, `CKV_AWS_73` | X-Ray follows `tracing_enabled`, off by default because it is billed per trace |
| `CKV_AWS_116` | a dead-letter target follows `dead_letter_queue_arn`, and it only applies to asynchronous invocations |
| `CKV_AWS_120`, `CKV_AWS_225` | response caching changes the semantics of a Lambda-backed API and is billed by the hour |
| `CKV_AWS_272` | code signing needs a Signer profile the module does not own |

`CKV_AWS_192` (the Log4j rule), `CKV_AWS_237` (create before destroy) and
`CKV_AWS_338` (a year of log retention) were findings and are now fixed rather
than skipped: the three baseline WAF rule groups are static and cannot be
removed by a caller, the REST API has `create_before_destroy`, and
`log_retention_days` defaults to 365.

`tflint` was not run: it is no longer available as a Homebrew formula on this
machine, and no other installation path was used.

The CI workflow in `.github/workflows/ci.yml` runs the same four commands. It is
present in the working tree but not in the repository history: the token used to
push here has no `workflow` scope.

## Security

A security problem does not go in an issue. Write to
[security@wident.online](mailto:security@wident.online), or use the form at
[wident.online/security](https://wident.online/security#reporting). The key and
the policy are at
[wident.online/.well-known/security.txt](https://wident.online/.well-known/security.txt).
A reply comes within 72 hours, and the advisory is published once a patch
exists.

## License

Apache-2.0.
