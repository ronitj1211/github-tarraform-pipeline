########################################
# Identity
########################################

variable "project" {
  description = "Project name, used as the resource name prefix."
  type        = string
  default     = "zayment"
}

variable "environment" {
  description = "Environment name. Must match the directory this config lives in."
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be dev, staging or prod."
  }
}

variable "aws_region" {
  description = "AWS region for this environment."
  type        = string
  default     = "ap-south-1"
}

variable "allowed_account_ids" {
  description = "Account IDs this configuration may be applied to. Leave empty to skip the check."
  type        = list(string)
  default     = []
}

variable "github_repository" {
  description = "Repository that owns this infrastructure, for tagging."
  type        = string
  default     = "zayment-org/zayment-infra"
}

variable "owner" {
  description = "Team accountable for this environment."
  type        = string
  default     = "platform-engineering"
}

variable "cost_center" {
  description = "Cost allocation tag value."
  type        = string
  default     = "engineering"
}

########################################
# Network
########################################

variable "vpc_cidr" {
  description = "CIDR block for the VPC."
  type        = string
}

variable "az_count" {
  description = "Number of AZs to spread subnets across."
  type        = number
  default     = 2
}

variable "single_nat_gateway" {
  description = "Share one NAT gateway across AZs. Cheaper for lower environments; false in prod."
  type        = bool
  default     = true
}

variable "enable_ssm_endpoints" {
  description = "Create interface endpoints so Session Manager works without NAT."
  type        = bool
  default     = false
}

variable "flow_logs_retention_days" {
  description = "Retention for VPC flow logs."
  type        = number
  default     = 30
}

########################################
# Application instance
########################################

variable "instance_type" {
  description = "EC2 instance type for the application server."
  type        = string
  default     = "t3.micro"
}

variable "ami_id" {
  description = "Pinned Ubuntu 24.04 AMI. Empty looks up the newest Canonical image at plan time."
  type        = string
  default     = ""
}

variable "root_volume_size" {
  description = "Root volume size in GiB."
  type        = number
  default     = 20
}

variable "app_ingress_rules" {
  description = "Inbound rules for the application instance. Each rule sets exactly one of cidr_ipv4 or source_security_group_id."

  type = list(object({
    description              = string
    from_port                = number
    to_port                  = number
    ip_protocol              = optional(string, "tcp")
    cidr_ipv4                = optional(string)
    source_security_group_id = optional(string)
  }))

  default = []
}

variable "enable_termination_protection" {
  description = "Block API termination of the instance."
  type        = bool
  default     = false
}

variable "app_log_retention_days" {
  description = "Retention for the application instance's log group."
  type        = number
  default     = 30
}

########################################
# Database
########################################

variable "db_instance_class" {
  description = "RDS instance class."
  type        = string
  default     = "db.t3.micro"
}

variable "db_engine_version" {
  description = "PostgreSQL version."
  type        = string
  default     = "16"
}

variable "db_parameter_group_family" {
  description = "Parameter group family matching db_engine_version."
  type        = string
  default     = "postgres16"
}

variable "db_name" {
  description = "Initial database name."
  type        = string
  default     = "zayment"
}

variable "db_allocated_storage" {
  description = "Initial database storage in GiB."
  type        = number
  default     = 20
}

variable "db_max_allocated_storage" {
  description = "Storage autoscaling ceiling in GiB."
  type        = number
  default     = 100
}

variable "db_multi_az" {
  description = "Run a standby in a second AZ."
  type        = bool
  default     = false
}

variable "db_backup_retention_period" {
  description = "Days of automated backups."
  type        = number
  default     = 7
}

variable "db_deletion_protection" {
  description = "Block deletion of the database."
  type        = bool
  default     = true
}

variable "db_skip_final_snapshot" {
  description = "Skip the final snapshot on destroy."
  type        = bool
  default     = false
}

variable "db_monitoring_interval" {
  description = "Enhanced Monitoring interval in seconds. 0 disables it."
  type        = number
  default     = 60
}

variable "db_performance_insights_enabled" {
  description = "Enable Performance Insights. Unsupported on db.t3.micro."
  type        = bool
  default     = false
}

variable "db_apply_immediately" {
  description = "Apply database changes immediately instead of in the maintenance window."
  type        = bool
  default     = false
}

########################################
# Alerting
########################################

variable "alert_email" {
  description = "Address subscribed to the alarm topic. Empty creates the topic with no subscriptions."
  type        = string
  default     = ""
}
