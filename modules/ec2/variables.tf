variable "name" {
  description = "Name prefix for the instance and its supporting resources."
  type        = string
}

variable "environment" {
  description = "Environment this instance belongs to (dev, staging, prod)."
  type        = string
}

variable "vpc_id" {
  description = "VPC the instance is launched into."
  type        = string
}

variable "subnet_id" {
  description = "Subnet the instance is launched into. Use a private subnet for application workloads."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type."
  type        = string
  default     = "t3.micro"
}

variable "ami_id" {
  description = "Pinned AMI ID. Leave empty to look up the newest Ubuntu 24.04 LTS (Noble) image. Pin this in prod so a rebuild never silently changes the OS image."
  type        = string
  default     = ""
}

variable "ubuntu_version" {
  description = "Ubuntu release used for the AMI lookup when ami_id is empty."
  type        = string
  default     = "24.04"
}

variable "ubuntu_codename" {
  description = "Ubuntu codename matching ubuntu_version (noble = 24.04)."
  type        = string
  default     = "noble"
}

variable "architecture" {
  description = "CPU architecture for the AMI lookup: amd64 or arm64. Must match instance_type."
  type        = string
  default     = "amd64"

  validation {
    condition     = contains(["amd64", "arm64"], var.architecture)
    error_message = "architecture must be amd64 or arm64."
  }
}

variable "key_name" {
  description = "EC2 key pair name. Leave empty - access is via SSM Session Manager, not SSH keys."
  type        = string
  default     = ""
}

variable "associate_public_ip" {
  description = "Attach an Elastic IP. Only meaningful for an instance in a public subnet."
  type        = bool
  default     = false
}

variable "ingress_rules" {
  description = <<-EOT
    Inbound rules for the instance security group. Each rule sets exactly one source:
    either cidr_ipv4 or source_security_group_id.
  EOT

  type = list(object({
    description              = string
    from_port                = number
    to_port                  = number
    ip_protocol              = optional(string, "tcp")
    cidr_ipv4                = optional(string)
    source_security_group_id = optional(string)
  }))

  default = []

  validation {
    condition = alltrue([
      for r in var.ingress_rules :
      (r.cidr_ipv4 == null) != (r.source_security_group_id == null)
    ])
    error_message = "Each ingress rule must set exactly one of cidr_ipv4 or source_security_group_id."
  }
}

variable "egress_cidr_blocks" {
  description = "Destinations the instance may reach. Defaults to all - tighten when the workload's egress is known."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "root_volume_size" {
  description = "Root EBS volume size in GiB."
  type        = number
  default     = 20
}

variable "root_volume_type" {
  description = "Root EBS volume type."
  type        = string
  default     = "gp3"
}

variable "root_volume_iops" {
  description = "Provisioned IOPS for the root volume (gp3 baseline is 3000)."
  type        = number
  default     = 3000
}

variable "root_volume_throughput" {
  description = "Throughput in MiB/s for the root volume (gp3 baseline is 125)."
  type        = number
  default     = 125
}

variable "kms_key_arn" {
  description = "KMS key used to encrypt the root volume. Empty falls back to the AWS-managed EBS key."
  type        = string
  default     = ""
}

variable "enable_detailed_monitoring" {
  description = "Enable 1-minute CloudWatch metrics instead of the default 5-minute."
  type        = bool
  default     = true
}

variable "enable_termination_protection" {
  description = "Block API termination of the instance. Keep true in prod."
  type        = bool
  default     = false
}

variable "additional_policy_arns" {
  description = "Extra managed policy ARNs to attach to the instance role, beyond SSM and CloudWatch agent access."
  type        = list(string)
  default     = []
}

variable "user_data" {
  description = "Override the built-in cloud-init script. Leave empty to use the module's bootstrap script."
  type        = string
  default     = ""
}

variable "log_retention_days" {
  description = "Retention for the instance's CloudWatch log group."
  type        = number
  default     = 30
}

variable "log_kms_key_arn" {
  description = "KMS key used to encrypt the instance log group."
  type        = string
  default     = ""
}

variable "alarm_actions" {
  description = "SNS topic ARNs notified when an instance alarm fires."
  type        = list(string)
  default     = []
}

variable "cpu_alarm_threshold" {
  description = "Average CPU percentage that triggers the high-CPU alarm."
  type        = number
  default     = 80
}

variable "tags" {
  description = "Tags merged onto every resource in this module."
  type        = map(string)
  default     = {}
}
