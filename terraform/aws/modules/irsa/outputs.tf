output "role_arn" {
  description = "Role ARN, for the eks.amazonaws.com/role-arn ServiceAccount annotation."
  value       = aws_iam_role.this.arn
}

output "role_name" {
  description = "Role name."
  value       = aws_iam_role.this.name
}
