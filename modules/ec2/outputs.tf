output "instance_id" {
  description = "EC2 instance ID."
  value       = aws_instance.this.id
}

output "instance_arn" {
  description = "EC2 instance ARN."
  value       = aws_instance.this.arn
}

output "private_ip" {
  description = "Private IP of the instance."
  value       = aws_instance.this.private_ip
}

output "public_ip" {
  description = "Elastic IP attached to the instance, if any."
  value       = try(aws_eip.this[0].public_ip, null)
}

output "ami_id" {
  description = "AMI the instance booted from. Copy this into ami_id to pin the image."
  value       = aws_instance.this.ami
}

output "security_group_id" {
  description = "Security group protecting the instance. Reference it from the RDS module to allow database access."
  value       = aws_security_group.this.id
}

output "iam_role_arn" {
  description = "ARN of the instance role."
  value       = aws_iam_role.this.arn
}

output "iam_role_name" {
  description = "Name of the instance role - attach extra policies to this."
  value       = aws_iam_role.this.name
}

output "instance_profile_name" {
  description = "Name of the instance profile."
  value       = aws_iam_instance_profile.this.name
}

output "log_group_name" {
  description = "CloudWatch log group the instance ships logs to."
  value       = aws_cloudwatch_log_group.this.name
}

output "session_manager_command" {
  description = "Command to open a shell on the instance without SSH."
  value       = "aws ssm start-session --target ${aws_instance.this.id} --region ${data.aws_region.current.name}"
}
