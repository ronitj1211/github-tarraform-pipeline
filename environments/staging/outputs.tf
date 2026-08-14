output "vpc_id" {
  description = "ID of the environment VPC."
  value       = module.vpc.vpc_id
}

output "public_subnet_ids" {
  description = "Public subnet IDs."
  value       = module.vpc.public_subnet_ids
}

output "private_subnet_ids" {
  description = "Private subnet IDs."
  value       = module.vpc.private_subnet_ids
}

output "nat_public_ips" {
  description = "Egress IPs of this environment - allowlist these with third parties."
  value       = module.vpc.nat_public_ips
}

output "app_instance_id" {
  description = "Application EC2 instance ID."
  value       = module.app_server.instance_id
}

output "app_private_ip" {
  description = "Private IP of the application instance."
  value       = module.app_server.private_ip
}

output "app_ami_id" {
  description = "AMI the application instance is running. Copy into ami_id to pin it."
  value       = module.app_server.ami_id
}

output "app_security_group_id" {
  description = "Security group of the application instance."
  value       = module.app_server.security_group_id
}

output "session_manager_command" {
  description = "Open a shell on the application instance without SSH."
  value       = module.app_server.session_manager_command
}

output "db_endpoint" {
  description = "Database endpoint in host:port form."
  value       = module.database.endpoint
}

output "db_name" {
  description = "Initial database name."
  value       = module.database.database_name
}

output "db_master_user_secret_arn" {
  description = "Secrets Manager secret holding the database master password."
  value       = module.database.master_user_secret_arn
}

output "alerts_topic_arn" {
  description = "SNS topic that CloudWatch alarms publish to."
  value       = aws_sns_topic.alerts.arn
}
