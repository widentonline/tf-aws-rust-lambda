output "api_endpoint" {
  description = "Base URL of the HTTP API stage."
  value       = module.api.api_endpoint
}

output "execution_policy_json" {
  description = "The policy the module generated from the grants above."
  value       = module.api.execution_policy_json
}

output "github_deploy_role_arn" {
  description = "Role for `aws-actions/configure-aws-credentials` to assume."
  value       = module.api.github_deploy_role_arn
}

output "github_oidc_subjects" {
  description = "The only `sub` claims that role trusts."
  value       = module.api.github_oidc_subjects
}
