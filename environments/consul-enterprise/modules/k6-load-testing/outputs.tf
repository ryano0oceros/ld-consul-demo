output "autoscaling_group_name" {
  description = "Name of the K6 Auto Scaling Group"
  value       = aws_autoscaling_group.k6.name
}

output "autoscaling_group_arn" {
  description = "ARN of the K6 Auto Scaling Group"
  value       = aws_autoscaling_group.k6.arn
}

output "security_group_id" {
  description = "ID of the K6 security group"
  value       = aws_security_group.k6.id
}

output "iam_role_arn" {
  description = "IAM role ARN for K6 instances"
  value       = aws_iam_role.k6.arn
}

output "launch_template_id" {
  description = "ID of the K6 launch template"
  value       = aws_launch_template.k6.id
}

output "partition_stress_test_info" {
  description = "Information about the partition stress test configuration"
  value = {
    target_partitions        = 7000
    namespaces_per_partition = 5
    total_namespaces         = 35000
    concurrent_vus           = 50
    test_duration            = "40 minutes"
    main_test_script         = "/opt/load-testing/run-partition-stress-test.sh"
  }
}

# SSM command output removed since Go test SSM document was removed
# Use k6 JavaScript tests via S3 deployment or direct SSH access instead 