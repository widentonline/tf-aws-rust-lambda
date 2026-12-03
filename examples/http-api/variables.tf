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

variable "database_url" {
  description = "Connection string passed to the function as an encrypted environment variable."
  type        = string
  sensitive   = true
}
