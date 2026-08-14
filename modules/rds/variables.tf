variable "name" {
  description = "Name prefix for the database and its supporting resources."
  type        = string
}

variable "vpc_id" {
  description = "VPC the database lives in."
  type        = string
}

variable "subnet_ids" {
  description = "Private subnet IDs for the DB subnet group. Must cover at least two AZs."
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "RDS requires subnets in at least two availability zones."
  }
}

variable "engine" {
  description = "Database engine."
  type        = string
  default     = "postgres"
}

variable "engine_version" {
  description = "Engine version. A major version alone (e.g. \"16\") lets AWS pick the current minor."
  type        = string
  default     = "16"
}

variable "parameter_group_family" {
  description = "Parameter group family - must match engine_version's major version."
  type        = string
  default     = "postgres16"
}

variable "port" {
  description = "Port the engine listens on."
  type        = number
  default     = 5432
}

variable "instance_class" {
  description = "RDS instance class."
  type        = string
  default     = "db.t3.micro"
}

variable "allocated_storage" {
  description = "Initial storage in GiB."
  type        = number
  default     = 20
}

variable "max_allocated_storage" {
  description = "Ceiling for storage autoscaling in GiB. Set equal to allocated_storage to disable."
  type        = number
  default     = 100
}

variable "storage_type" {
  description = "EBS storage type for the database."
  type        = string
  default     = "gp3"
}

variable "database_name" {
  description = "Name of the initial database created on the instance."
  type        = string
  default     = "zayment"
}

variable "master_username" {
  description = "Master username. Cannot be a reserved word such as admin or rdsadmin."
  type        = string
  default     = "zayment_admin"
}

variable "kms_key_arn" {
  description = "KMS key used for storage encryption. Empty falls back to the AWS-managed RDS key."
  type        = string
  default     = ""
}

variable "secret_kms_key_arn" {
  description = "KMS key used to encrypt the AWS-managed master password secret. Empty uses the default Secrets Manager key."
  type        = string
  default     = ""
}

variable "multi_az" {
  description = "Run a synchronous standby in a second AZ. Keep true in prod."
  type        = bool
  default     = false
}

variable "allowed_security_group_ids" {
  description = "Security groups allowed to reach the database port. This is the intended access path."
  type        = list(string)
  default     = []
}

variable "allowed_cidr_blocks" {
  description = "CIDRs allowed to reach the database port. Prefer security group references; never put 0.0.0.0/0 here."
  type        = list(string)
  default     = []

  validation {
    condition     = !contains(var.allowed_cidr_blocks, "0.0.0.0/0")
    error_message = "Refusing to expose the database to 0.0.0.0/0."
  }
}

variable "backup_retention_period" {
  description = "Days of automated backups to keep. 0 disables backups and is rejected below."
  type        = number
  default     = 7

  validation {
    condition     = var.backup_retention_period >= 1
    error_message = "backup_retention_period must be at least 1 day."
  }
}

variable "backup_window" {
  description = "Daily backup window in UTC. Pick a low-traffic period."
  type        = string
  default     = "18:00-19:00"
}

variable "maintenance_window" {
  description = "Weekly maintenance window in UTC, after the backup window."
  type        = string
  default     = "sun:19:30-sun:20:30"
}

variable "deletion_protection" {
  description = "Block deletion of the instance via API or console. Keep true in prod."
  type        = bool
  default     = true
}

variable "skip_final_snapshot" {
  description = "Skip the final snapshot on destroy. Only ever true in throwaway environments."
  type        = bool
  default     = false
}

variable "apply_immediately" {
  description = "Apply modifications at once instead of during the maintenance window. Can cause downtime."
  type        = bool
  default     = false
}

variable "auto_minor_version_upgrade" {
  description = "Let AWS apply minor engine upgrades during the maintenance window."
  type        = bool
  default     = true
}

variable "monitoring_interval" {
  description = "Enhanced Monitoring granularity in seconds (0, 1, 5, 10, 15, 30 or 60). 0 disables it."
  type        = number
  default     = 60

  validation {
    condition     = contains([0, 1, 5, 10, 15, 30, 60], var.monitoring_interval)
    error_message = "monitoring_interval must be one of 0, 1, 5, 10, 15, 30, 60."
  }
}

variable "performance_insights_enabled" {
  description = "Enable Performance Insights. Not supported on db.t3.micro/small - leave false on burstable micro classes."
  type        = bool
  default     = false
}

variable "performance_insights_retention_period" {
  description = "Performance Insights retention in days (7 is free tier)."
  type        = number
  default     = 7
}

variable "enabled_cloudwatch_logs_exports" {
  description = "Engine log types published to CloudWatch Logs."
  type        = list(string)
  default     = ["postgresql", "upgrade"]
}

variable "ca_cert_identifier" {
  description = "RDS certificate authority for TLS connections."
  type        = string
  default     = "rds-ca-rsa2048-g1"
}

variable "parameters" {
  description = "Engine parameters. Defaults force TLS and log slow queries."
  type = list(object({
    name         = string
    value        = string
    apply_method = optional(string, "immediate")
  }))

  default = [
    { name = "rds.force_ssl", value = "1", apply_method = "pending-reboot" },
    { name = "log_connections", value = "1" },
    { name = "log_disconnections", value = "1" },
    { name = "log_min_duration_statement", value = "1000" },
  ]
}

variable "alarm_actions" {
  description = "SNS topic ARNs notified when a database alarm fires."
  type        = list(string)
  default     = []
}

variable "free_storage_alarm_threshold_bytes" {
  description = "Free storage level that triggers an alarm. Default is 2 GiB."
  type        = number
  default     = 2147483648
}

variable "tags" {
  description = "Tags merged onto every resource in this module."
  type        = map(string)
  default     = {}
}
