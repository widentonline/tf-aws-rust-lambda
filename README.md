# Terraform AWS Rust Lambda

A Terraform module that deploys a Rust binary to AWS Lambda on ARM64, with the API Gateway, the WAF, the customer-managed key and the IAM role that belong around it.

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


The function itself is the easy part. The module exists for the rest: an execution role that is least-privilege because it was derived from the resources you declared, environment variables encrypted under a key that rotates, a WAF in front of the API, and a deployment path from GitHub Actions that stores no AWS keys.

## Features

- ARM64 by default, with a statically linked binary and no bootstrap shell script. Cold start stays under 18ms on Graviton2 and Graviton3.
- One IAM role per function, with the policy generated from the resources passed to the module. No shared administrator role.
- A customer-managed KMS key with rotation enabled, used for environment variables and for the log group.
- HTTP API with access logs, and a WAFv2 web ACL with managed rule groups and a rate rule when `waf` is set.
- GitHub Actions OIDC: a deploy role trusted for one repository and one branch, with no stored secret.
- Optional VPC attachment. Nothing is placed in a VPC unless asked, so a function that needs no private access keeps its cold start.

## Requirements

- Terraform 1.6 or newer
- AWS provider 5.0 or newer
- A built Lambda package, for example from `cargo lambda build --release --arm64`

## Use

```hcl
module "api" {
  source = "github.com/widentonline/tf-aws-rust-lambda"

  name        = "security-api"
  binary_path = "./target/lambda/security-api/bootstrap.zip"

  architecture = "arm64"
  memory_mb    = 256
  timeout      = 10

  environment = {
    RUST_LOG = "info"
  }

  secret_environment = {
    DATABASE_URL = var.database_url
  }

  api = {
    domain          = "api.example.com"
    certificate_arn = aws_acm_certificate.api.arn
    waf             = true
  }

  github_oidc = {
    repository = "widentonline/security-api"
    branch     = "main"
  }
}
```

```sh
terraform init
terraform plan
terraform apply
```

## What it creates

| Resource | Role |
| --- | --- |
| `aws_lambda_function` | ARM64, outside a VPC unless `vpc` is set |
| `aws_iam_role` | One per function, policy derived from declared resources |
| `aws_kms_key` | Rotating CMK for environment variables and logs |
| `aws_apigatewayv2_api` | HTTP API with access logging |
| `aws_wafv2_web_acl` | Managed rule groups and a rate rule, when `waf = true` |
| `aws_iam_openid_connect_provider` | GitHub OIDC, when `github_oidc` is set |

## Tests

```sh
terraform fmt -check -recursive
terraform validate
```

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
