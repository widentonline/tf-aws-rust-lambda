output "function_name" {
  description = "Name of the Lambda function."
  value       = aws_lambda_function.this.function_name
}

output "function_arn" {
  description = "ARN of the Lambda function."
  value       = aws_lambda_function.this.arn
}

output "function_invoke_arn" {
  description = "Invoke ARN, for wiring the function into another integration."
  value       = aws_lambda_function.this.invoke_arn
}

output "function_version" {
  description = "Published version of the function, or $LATEST."
  value       = aws_lambda_function.this.version
}

output "execution_role_arn" {
  description = "ARN of the execution role."
  value       = aws_iam_role.lambda.arn
}

output "execution_role_name" {
  description = "Name of the execution role."
  value       = aws_iam_role.lambda.name
}

output "execution_policy_json" {
  description = "The generated execution policy, so that it can be reviewed or diffed in CI."
  value       = data.aws_iam_policy_document.lambda.json
}

output "kms_key_arn" {
  description = "ARN of the key used for environment variables and logs."
  value       = local.kms_key_arn
}

output "kms_key_alias" {
  description = "Alias of the key the module created, or null when a key was supplied."
  value       = var.kms.create ? aws_kms_alias.this[0].name : null
}

output "log_group_name" {
  description = "Name of the function's log group."
  value       = aws_cloudwatch_log_group.lambda.name
}

output "log_group_arn" {
  description = "ARN of the function's log group."
  value       = aws_cloudwatch_log_group.lambda.arn
}

output "api_log_group_name" {
  description = "Name of the API access log group, or null when no API was created."
  value       = local.api_enabled ? aws_cloudwatch_log_group.api[0].name : null
}

output "api_id" {
  description = "Id of the API, or null when no API was created."
  value = local.api_is_http ? try(aws_apigatewayv2_api.this[0].id, null) : (
    local.api_is_rest ? try(aws_api_gateway_rest_api.this[0].id, null) : null
  )
}

output "api_endpoint" {
  description = "Base URL of the API stage, or null when no API was created."
  value = local.api_is_http ? try(aws_apigatewayv2_stage.this[0].invoke_url, null) : (
    local.api_is_rest ? try(aws_api_gateway_stage.this[0].invoke_url, null) : null
  )
}

output "api_stage_arn" {
  description = "ARN of the API stage. For a REST API this is what the web ACL is associated with."
  value = local.api_is_http ? try(aws_apigatewayv2_stage.this[0].arn, null) : (
    local.api_is_rest ? try(aws_api_gateway_stage.this[0].arn, null) : null
  )
}

output "custom_domain_target" {
  description = "Regional target to point a DNS alias record at, or null when no custom domain was configured."
  value = !local.custom_domain ? null : (
    local.api_is_http
    ? try(aws_apigatewayv2_domain_name.this[0].domain_name_configuration[0].target_domain_name, null)
    : try(aws_api_gateway_domain_name.this[0].regional_domain_name, null)
  )
}

output "custom_domain_zone_id" {
  description = "Hosted zone id of the regional endpoint, for an alias record."
  value = !local.custom_domain ? null : (
    local.api_is_http
    ? try(aws_apigatewayv2_domain_name.this[0].domain_name_configuration[0].hosted_zone_id, null)
    : try(aws_api_gateway_domain_name.this[0].regional_zone_id, null)
  )
}

output "web_acl_arn" {
  description = "ARN of the web ACL, or null when api.waf is false."
  value       = local.waf_enabled ? aws_wafv2_web_acl.this[0].arn : null
}

output "github_deploy_role_arn" {
  description = "ARN of the GitHub Actions deploy role, for `role-to-assume` in a workflow. Null when github_oidc is unset."
  value       = local.oidc_enabled ? aws_iam_role.github[0].arn : null
}

output "github_oidc_subjects" {
  description = "The exact `sub` claims the deploy role trusts."
  value       = local.oidc_subjects
}
