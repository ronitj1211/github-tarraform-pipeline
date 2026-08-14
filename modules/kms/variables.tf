variable "name" {
  description = "Alias name for the key. The module prefixes it with alias/."
  type        = string
}

variable "description" {
  description = "Human-readable purpose of the key."
  type        = string
  default     = "Customer managed key"
}

variable "service_principals" {
  description = "AWS service principals allowed to use the key (e.g. logs.ap-south-1.amazonaws.com, rds.amazonaws.com)."
  type        = list(string)
  default     = []
}

variable "key_administrator_arns" {
  description = "IAM principals allowed to administer (but not use) the key, in addition to the account root."
  type        = list(string)
  default     = []
}

variable "key_user_arns" {
  description = "IAM principals allowed to encrypt/decrypt with the key."
  type        = list(string)
  default     = []
}

variable "deletion_window_in_days" {
  description = "Waiting period before a scheduled key deletion completes."
  type        = number
  default     = 30

  validation {
    condition     = var.deletion_window_in_days >= 7 && var.deletion_window_in_days <= 30
    error_message = "deletion_window_in_days must be between 7 and 30."
  }
}

variable "enable_key_rotation" {
  description = "Rotate the key material annually."
  type        = bool
  default     = true
}

variable "multi_region" {
  description = "Create a multi-region key."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to the key."
  type        = map(string)
  default     = {}
}
