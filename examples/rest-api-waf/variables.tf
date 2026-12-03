variable "region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "eu-central-1"
}

variable "account_id" {
  description = "Account id, used only to spell out the grant ARNs in this example."
  type        = string
}

variable "binary_path" {
  description = "Path to the zip from `cargo lambda build --release --arm64 --output-format zip`."
  type        = string
}

variable "domain" {
  description = "Custom domain for the API."
  type        = string
}

variable "certificate_arn" {
  description = "ACM certificate in this region for `domain`."
  type        = string
}

variable "subnet_ids" {
  description = "Private subnets for the function's ENIs."
  type        = list(string)
}

variable "security_group_ids" {
  description = "Security groups for the function's ENIs."
  type        = list(string)
}
