output "consul_url" {
  description = "Consul UI URL"
  value       = "http://consul.${var.consul_domain}"
}

output "consul_token" {
  description = "Consul bootstrap token"
  value       = var.initial_token
  sensitive   = true
}

# Monitoring outputs
output "prometheus_url" {
  description = "Prometheus URL"
  value       = var.enable_monitoring ? "http://prometheus.${var.consul_domain}" : "Monitoring not enabled"
}

output "grafana_url" {
  description = "Grafana URL"
  value       = var.enable_monitoring ? "http://grafana.${var.consul_domain}" : "Monitoring not enabled"
}

output "grafana_admin_credentials" {
  description = "Grafana admin credentials"
  value       = var.enable_monitoring ? "Username: admin, Password: ${var.grafana_admin_password}" : "Monitoring not enabled"
  sensitive   = true
}

# K6 Load Testing outputs
# output "k6_autoscaling_group_name" {
#   description = "K6 Auto Scaling Group name for scaling load testing instances"
#   value       = var.enable_k6_load_testing ? module.k6_load_testing[0].autoscaling_group_name : "K6 not enabled"
# }

# output "k6_load_testing_instructions" {
#   description = "Instructions for running load tests"
#   value       = var.enable_k6_load_testing ? "K6 Partition Stress Testing is enabled. Target: 7000 admin partitions with 5 namespaces each (35,000 total namespaces). Use 'terraform output k6_scaling_commands' for scaling instructions." : "K6 not enabled"
# }

# output "k6_scaling_commands" {
#   description = "Commands to scale K6 instances up and down"
#   value = var.enable_k6_load_testing ? {
#     scale_up   = "aws autoscaling set-desired-capacity --auto-scaling-group-name ${module.k6_load_testing[0].autoscaling_group_name} --desired-capacity 1"
#     scale_down = "aws autoscaling set-desired-capacity --auto-scaling-group-name ${module.k6_load_testing[0].autoscaling_group_name} --desired-capacity 0"
#     test_commands = [
#       "/opt/load-testing/run-partition-stress-test.sh (MAIN: 7000 partitions, 35K namespaces)",
#       "/opt/load-testing/run-go-partition-test.sh (Go-based partition creation)",
#       "/opt/load-testing/run-api-test.sh (General API testing)",
#       "/opt/load-testing/run-all-tests.sh (Run all tests sequentially)",
#     ]
#     } : {
#     scale_up      = "K6 not enabled"
#     scale_down    = "K6 not enabled"
#     test_commands = []
#   }
# }

# output "k6_ssh_instructions" {
#   description = "Instructions for SSH access to K6 instances"
#   value       = var.enable_k6_load_testing ? "K6 instances are in public subnets with SSH access enabled. Use: ssh -i ssh/consul ec2-user@<instance-public-ip>. Get instance IPs with: aws ec2 describe-instances --region ${var.aws_region} --filters 'Name=tag:Name,Values=${var.environment}-k6-load-testing-instance' 'Name=instance-state-name,Values=running' --query 'Reservations[*].Instances[*].PublicIpAddress' --output text" : "K6 not enabled"
# }

output "consul_monitoring" {
  description = "Consul automated monitoring and health check information"
  value = {
    cloudwatch_alarms = {
      unhealthy_targets        = aws_cloudwatch_metric_alarm.consul_unhealthy_targets.arn
      healthy_targets_critical = aws_cloudwatch_metric_alarm.consul_healthy_targets_critical.arn
    }
    sns_topic                     = aws_sns_topic.consul_alerts.arn
    health_check_document         = aws_ssm_document.consul_health_check.name
    health_check_schedule         = aws_cloudwatch_event_rule.consul_health_check_schedule.name
    automated_replacement_enabled = "ELB health checks enabled via null_resource"
  }
}

output "consul_health_check_commands" {
  description = "Manual commands for Consul health verification"
  value = {
    run_health_check       = "aws ssm send-command --document-name '${aws_ssm_document.consul_health_check.name}' --targets Key=tag:Name,Values=${var.environment}-consul-monitoring-instance"
    view_health_check_logs = "aws logs filter-log-events --log-group-name '/aws/ssm/console' --filter-pattern 'consul-health-check'"
    check_alarms           = "aws cloudwatch describe-alarms --alarm-names '${aws_cloudwatch_metric_alarm.consul_unhealthy_targets.alarm_name}' '${aws_cloudwatch_metric_alarm.consul_healthy_targets_critical.alarm_name}'"
  }
}

output "consul_cluster_status_commands" {
  description = "Commands to check Consul cluster status manually"
  value = {
    check_leader               = "curl -s http://consul.${var.consul_domain}/v1/status/leader"
    check_peers                = "curl -s http://consul.${var.consul_domain}/v1/status/peers | jq length"
    check_autopilot            = "curl -s http://consul.${var.consul_domain}/v1/operator/autopilot/health | jq '.Healthy'"
    check_target_health        = "aws elbv2 describe-target-health --target-group-arn ${aws_lb_target_group.consul_ui.arn}"
    force_instance_replacement = "# Terminate unhealthy instance: aws ec2 terminate-instances --instance-ids <instance-id>"
  }
} 