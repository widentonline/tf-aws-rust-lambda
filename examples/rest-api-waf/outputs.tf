output "api_endpoint" {
  description = "Base URL of the REST API stage."
  value       = module.api.api_endpoint
}

output "web_acl_arn" {
  description = "ARN of the web ACL associated with the stage."
  value       = module.api.web_acl_arn
}

output "custom_domain_target" {
  description = "Regional endpoint to point an alias record at."
  value       = module.api.custom_domain_target
}

output "custom_domain_zone_id" {
  description = "Hosted zone id for that alias record."
  value       = module.api.custom_domain_zone_id
}

output "execution_policy_json" {
  description = "The policy the module generated from the grants and the VPC attachment."
  value       = module.api.execution_policy_json
}
