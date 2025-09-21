output "prometheus_url" {
  description = "URL for accessing Prometheus"
  value       = "http://${local.prometheus_hostname}:9090"
}

output "grafana_url" {
  description = "URL for accessing Grafana"
  value       = "http://${local.grafana_hostname}:3000"
}

output "asg_name" {
  description = "Name of the Auto Scaling Group running monitoring"
  value       = aws_autoscaling_group.monitoring.name
}

output "security_group_id" {
  description = "ID of the security group for monitoring"
  value       = aws_security_group.monitoring.id
}

output "iam_role_name" {
  description = "Name of the IAM role for monitoring"
  value       = aws_iam_role.monitoring.name
}

output "load_balancer_dns_name" {
  description = "DNS name of the monitoring load balancer"
  value       = aws_lb.monitoring.dns_name
} 