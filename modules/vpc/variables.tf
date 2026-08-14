variable "name" {
  description = "Name prefix applied to every resource in this module (e.g. zayment-prod)."
  type        = string
}

variable "cidr_block" {
  description = "IPv4 CIDR block for the VPC. Use a /16 so subnet math below has room."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.cidr_block))
    error_message = "cidr_block must be a valid IPv4 CIDR, e.g. 10.10.0.0/16."
  }
}

variable "az_count" {
  description = "How many AZs to spread subnets across when availability_zones is not set explicitly."
  type        = number
  default     = 2

  validation {
    condition     = var.az_count >= 2 && var.az_count <= 4
    error_message = "az_count must be between 2 and 4 - a single AZ is not highly available."
  }
}

variable "availability_zones" {
  description = "Explicit AZ names. Leave empty to auto-select the first az_count available AZs in the region."
  type        = list(string)
  default     = []
}

variable "public_subnet_cidrs" {
  description = "Explicit public subnet CIDRs (one per AZ). Leave empty to derive them from cidr_block."
  type        = list(string)
  default     = []
}

variable "private_subnet_cidrs" {
  description = "Explicit private subnet CIDRs (one per AZ). Leave empty to derive them from cidr_block."
  type        = list(string)
  default     = []
}

variable "subnet_newbits" {
  description = "Bits added to the VPC prefix when deriving subnets (4 on a /16 yields /20 subnets)."
  type        = number
  default     = 4
}

variable "private_subnet_offset" {
  description = "Index offset for derived private subnets, so public and private ranges never overlap."
  type        = number
  default     = 8
}

variable "enable_nat_gateway" {
  description = "Create NAT gateways so private subnets get outbound internet access."
  type        = bool
  default     = true
}

variable "single_nat_gateway" {
  description = "Use one shared NAT gateway instead of one per AZ. Cheaper, but a single AZ failure cuts egress. Keep false in prod."
  type        = bool
  default     = false
}

variable "map_public_ip_on_launch" {
  description = "Auto-assign public IPs in public subnets. Keep false and attach EIPs explicitly."
  type        = bool
  default     = false
}

variable "enable_flow_logs" {
  description = "Ship VPC flow logs to CloudWatch Logs for audit and network forensics."
  type        = bool
  default     = true
}

variable "flow_logs_retention_days" {
  description = "CloudWatch Logs retention for VPC flow logs."
  type        = number
  default     = 90
}

variable "flow_logs_kms_key_arn" {
  description = "KMS key ARN used to encrypt the flow logs log group. Empty uses the CloudWatch Logs service key."
  type        = string
  default     = ""
}

variable "flow_logs_traffic_type" {
  description = "Which traffic to capture in flow logs: ACCEPT, REJECT or ALL."
  type        = string
  default     = "ALL"

  validation {
    condition     = contains(["ACCEPT", "REJECT", "ALL"], var.flow_logs_traffic_type)
    error_message = "flow_logs_traffic_type must be ACCEPT, REJECT or ALL."
  }
}

variable "enable_s3_endpoint" {
  description = "Create the S3 gateway VPC endpoint. Free, and keeps S3 traffic (including Terraform state) off the NAT gateway."
  type        = bool
  default     = true
}

variable "enable_ssm_endpoints" {
  description = "Create interface endpoints for SSM/SSM Messages/EC2 Messages so Session Manager works without NAT. Costs ~3 ENIs per AZ."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags merged onto every resource in this module."
  type        = map(string)
  default     = {}
}
