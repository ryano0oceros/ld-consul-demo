output "asg_name" {
  description = "Name of the Auto Scaling Group running ESM"
  value       = aws_autoscaling_group.esm.name
}

output "security_group_id" {
  description = "ID of the security group for ESM"
  value       = aws_security_group.esm.id
}

output "iam_role_name" {
  description = "Name of the IAM role for ESM"
  value       = aws_iam_role.esm.name
}

output "config_parameter_name" {
  description = "Name of the SSM parameter storing ESM configuration"
  value       = aws_ssm_parameter.esm_config.name
} 