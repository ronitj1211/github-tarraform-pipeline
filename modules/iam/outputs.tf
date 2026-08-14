output "role_arn" {
  description = "ARN of the role. Put this in the matching GitHub Environment as AWS_ROLE_ARN."
  value       = aws_iam_role.this.arn
}

output "role_name" {
  description = "Name of the role."
  value       = aws_iam_role.this.name
}

output "allowed_subjects" {
  description = "OIDC subjects permitted to assume the role."
  value       = var.allowed_subjects
}
