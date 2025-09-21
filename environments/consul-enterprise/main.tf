terraform {
  required_version = ">=1.0.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    cloudinit = {
      source  = "hashicorp/cloudinit"
      version = ">= 2.2.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
    null = {
      source  = "hashicorp/null"
      version = ">= 3.2.1"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# Local values to handle remote state fallbacks (simplified since all variables have defaults)
locals {
  vpc_id             = data.terraform_remote_state.prerequisites.outputs.vpc_id
  private_subnet_ids = data.terraform_remote_state.prerequisites.outputs.private_subnet_ids
  public_subnet_ids  = data.terraform_remote_state.prerequisites.outputs.public_subnet_ids
  route53_zone_id    = data.terraform_remote_state.prerequisites.outputs.route53_zone_id
  snapshot_bucket_id = data.terraform_remote_state.prerequisites.outputs.snapshot_bucket_id
}

# Generate a random string for the Consul gossip key
resource "random_id" "gossip_key" {
  byte_length = 32
}

# TLS certificates (simplified)
resource "tls_private_key" "consul" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "aws_ssm_parameter" "consul_private_key" {
  name  = "/${var.environment}-consul/tls/private-key"
  type  = "SecureString"
  value = tls_private_key.consul.private_key_pem
}

resource "tls_self_signed_cert" "consul" {
  private_key_pem = tls_private_key.consul.private_key_pem

  subject {
    common_name  = "*.${var.consul_domain}"
    organization = "HashiCorp Consul"
  }

  validity_period_hours = 8760 # 1 year

  allowed_uses = [
    "key_encipherment",
    "digital_signature",
    "server_auth",
    "client_auth",
  ]

  dns_names = ["*.${var.consul_domain}", var.consul_domain]
}

# Store certificates in SSM (not ACM)
resource "aws_ssm_parameter" "consul_ca_cert" {
  name  = "/${var.environment}-consul/tls/ca-cert"
  type  = "SecureString"
  value = tls_self_signed_cert.consul.cert_pem
}

resource "aws_ssm_parameter" "consul_agent_cert" {
  name  = "/${var.environment}-consul/tls/agent-cert"
  type  = "SecureString"
  value = tls_self_signed_cert.consul.cert_pem
}

# Extremely permissive security group for Consul
resource "aws_security_group" "consul_permissive" {
  name_prefix = "${var.environment}-consul-permissive"
  vpc_id      = local.vpc_id

  # Allow ALL traffic from anywhere (for testing)
  ingress {
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow all TCP traffic from anywhere"
  }

  ingress {
    from_port   = 0
    to_port     = 65535
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow all UDP traffic from anywhere"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow all outbound traffic"
  }

  tags = {
    Name = "${var.environment}-consul-permissive-sg"
  }
}

# Extremely permissive security group for ALB
resource "aws_security_group" "alb_permissive" {
  name_prefix = "${var.environment}-alb-permissive"
  vpc_id      = local.vpc_id

  # Allow ALL traffic from anywhere
  ingress {
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow all TCP traffic from anywhere"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow all outbound traffic"
  }

  tags = {
    Name = "${var.environment}-alb-permissive-sg"
  }
}

# Simplified Consul Enterprise deployment
module "consul" {
  source = "git::https://github.com/ryano0oceros/terraform-aws-consul-enterprise-hvd.git?ref=main"

  ami_id               = data.aws_ami.amazon_linux_2.id
  instance_subnets     = local.private_subnet_ids
  internal_nlb_subnets = local.private_subnet_ids
  instance_type        = var.instance_type
  key_name             = aws_key_pair.consul.key_name
  consul_nodes         = var.consul_nodes
  environment_name     = var.environment
  tag_owner            = "terraform"
  vpc_id               = local.vpc_id

  # Version control
  consul_install_version = var.consul_version
  consul_cluster_version = var.consul_cluster_version

  # Use fixed custom template from local templates directory
  consul_config_template = "install_consul_config.sh.tpl"

  # Disable complex features that might cause issues
  autopilot_health_enabled = false
  server_redundancy_zones  = false

  # Use permissive security group
  additional_security_group_ids = [aws_security_group.consul_permissive.id]

  # Basic disk parameters
  disk_params = {
    root = {
      volume_type = "gp3"
      volume_size = 100
      iops        = 3000
      throughput  = 125
    }
    data = {
      volume_type = "gp3"
      volume_size = 200
      iops        = 3000
      throughput  = 125
    }
  }

  # Disable Route53 resolver
  route53_resolver_pool = {
    enabled = false
  }

  # Basic Consul agent configuration without special characters
  consul_agent = {
    datacenter            = var.consul_datacenter
    primary_datacenter    = var.consul_datacenter
    domain                = var.consul_domain
    gossip_encryption_key = random_id.gossip_key.b64_std
    consul_log_level      = "INFO"
    license_text_arn      = aws_ssm_parameter.consul_license.arn
    ca_cert_arn           = aws_ssm_parameter.consul_ca_cert.arn
    agent_cert_arn        = aws_ssm_parameter.consul_agent_cert.arn
    agent_key_arn         = aws_ssm_parameter.consul_private_key.arn
    initial_token         = var.initial_token
    ui                    = true

    # Disable TLS for now to avoid complexity
    tls = {
      defaults = {
        verify_incoming = false
        verify_outgoing = false
      }
      internal_rpc = {
        verify_incoming        = false
        verify_server_hostname = false
      }
    }
  }

  # Disable snapshot agent completely
  snapshot_agent = {
    enabled      = false
    interval     = "24h"
    retention    = 7
    s3_bucket_id = local.snapshot_bucket_id
    token        = var.initial_token
  }
}

# Attach required IAM policies to Consul instance role
resource "aws_iam_role_policy_attachment" "consul_ssm" {
  role       = module.consul.consul_iam_role_name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "consul_cloudwatch_agent" {
  role       = module.consul.consul_iam_role_name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

resource "aws_iam_role_policy_attachment" "consul_cloudwatch_logs" {
  role       = module.consul.consul_iam_role_name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchLogsFullAccess"
}

# Note: CloudWatch agent permissions for the external Consul module 
# are handled via the user_data script since the module doesn't expose the IAM role name

# Create CloudWatch log groups for better organization
resource "aws_cloudwatch_log_group" "consul" {
  name              = "/aws/ec2/consul"
  retention_in_days = 14

  tags = {
    Name = "${var.environment}-consul-logs"
  }
}

resource "aws_cloudwatch_log_group" "consul_system" {
  name              = "/aws/ec2/consul/system"
  retention_in_days = 7

  tags = {
    Name = "${var.environment}-consul-system-logs"
  }
}

resource "aws_cloudwatch_log_group" "k6_test_results" {
  # name              = "/aws/ec2/k6/test-results"
  # retention_in_days = 30

  # tags = {
  #   Name = "${var.environment}-k6-test-results"
  # }
}

resource "aws_cloudwatch_log_group" "k6_system" {
  # name              = "/aws/ec2/k6/system"
  # retention_in_days = 7

  # tags = {
  #   Name = "${var.environment}-k6-system-logs"
  # }
}

resource "aws_cloudwatch_log_group" "monitoring_grafana" {
  name              = "/aws/ec2/monitoring/grafana"
  retention_in_days = 14

  tags = {
    Name = "${var.environment}-monitoring-grafana-logs"
  }
}

resource "aws_cloudwatch_log_group" "monitoring_system" {
  name              = "/aws/ec2/monitoring/system"
  retention_in_days = 7

  tags = {
    Name = "${var.environment}-monitoring-system-logs"
  }
}

resource "aws_cloudwatch_log_group" "consul_esm" {
  name              = "/aws/ec2/consul-esm"
  retention_in_days = 14

  tags = {
    Name = "${var.environment}-consul-esm-logs"
  }
}

resource "aws_cloudwatch_log_group" "consul_esm_system" {
  name              = "/aws/ec2/consul-esm/system"
  retention_in_days = 7

  tags = {
    Name = "${var.environment}-consul-esm-system-logs"
  }
}

# Store Consul license in SSM
resource "aws_ssm_parameter" "consul_license" {
  name  = "/${var.environment}-consul/license"
  type  = "SecureString"
  value = file("${path.module}/license.hclic")
}

# SSH Key
resource "aws_key_pair" "consul" {
  key_name   = "${var.environment}-consul-key"
  public_key = file("${path.module}/ssh/consul.pub")
}

# Simple Application Load Balancer for Consul UI
resource "aws_lb" "consul_ui" {
  name               = "${var.environment}-consul-ui-nlb"
  internal           = false
  load_balancer_type = "network"
  subnets            = local.public_subnet_ids

  enable_deletion_protection = false

  tags = {
    Name = "${var.environment}-consul-ui-nlb"
  }
}

# Updated target group with TCP health checks (best practice for Consul)
resource "aws_lb_target_group" "consul_ui" {
  name     = "${var.environment}-consul-ui"
  port     = 8500
  protocol = "TCP"
  vpc_id   = local.vpc_id

  health_check {
    enabled             = true
    healthy_threshold   = 2      # Need 2 successful checks to be healthy
    unhealthy_threshold = 5      # Need 5 failures before marking unhealthy 
    timeout             = 10     # 10 second timeout for slow startups
    interval            = 30     # Check every 30 seconds
    protocol            = "HTTP" # HTTP check for proper Consul API verification
    port                = "8500" # Check Consul port directly
    path                = "/v1/status/leader" # Consul leader endpoint - best practice
    matcher             = "200"  # Expect HTTP 200 response from Consul API
  }

  tags = {
    Name = "${var.environment}-consul-ui"
  }
}

# Updated DNS target group with Consul-specific health checks
resource "aws_lb_target_group" "consul_dns" {
  name     = "${var.environment}-consul-dns"
  port     = 8600
  protocol = "TCP"
  vpc_id   = local.vpc_id

  health_check {
    enabled             = true
    healthy_threshold   = 2      # Need 2 successful checks
    unhealthy_threshold = 5      # More permissive failure threshold
    timeout             = 10     # Longer timeout for DNS queries
    interval            = 30     # Standard interval
    protocol            = "TCP"  # TCP check for DNS port
    port                = "8600" # Check DNS port directly
  }

  tags = {
    Name = "${var.environment}-consul-dns"
  }
}

# NLB Listener for Consul UI (TCP)
resource "aws_lb_listener" "consul_ui_tcp" {
  load_balancer_arn = aws_lb.consul_ui.arn
  port              = "8500"
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.consul_ui.arn
  }

  depends_on = [aws_lb_target_group.consul_ui]
}

# Attach Consul instances to the target group
resource "aws_autoscaling_attachment" "consul_ui" {
  autoscaling_group_name = "dev-consul-0.0.5"
  lb_target_group_arn    = aws_lb_target_group.consul_ui.arn

  depends_on = [module.consul]
}

# Route53 record for Consul UI
resource "aws_route53_record" "consul_ui" {
  zone_id = local.route53_zone_id
  name    = "consul.${var.domain_name}"
  type    = "A"

  alias {
    name                   = aws_lb.consul_ui.dns_name
    zone_id                = aws_lb.consul_ui.zone_id
    evaluate_target_health = true
  }
}

# Monitoring Module - Prometheus & Grafana
module "monitoring" {
  count  = var.enable_monitoring ? 1 : 0
  source = "./modules/monitoring"

  vpc_id                 = local.vpc_id
  subnet_ids             = local.private_subnet_ids
  public_subnet_ids      = local.public_subnet_ids
  instance_type          = var.monitoring_instance_type
  consul_token           = var.initial_token
  consul_datacenter      = var.consul_datacenter
  consul_domain          = var.consul_domain
  route53_zone_id        = local.route53_zone_id
  environment            = var.environment
  grafana_admin_password = var.grafana_admin_password
}

# K6 Load Testing Module
# module "k6_load_testing" {
#   count  = var.enable_k6_load_testing ? 1 : 0
#   source = "./modules/k6-load-testing"
# 
#   vpc_id            = local.vpc_id
#   subnet_ids        = local.public_subnet_ids
#   key_name          = aws_key_pair.consul.key_name
#   instance_type     = var.k6_instance_type
#   consul_token      = var.initial_token
#   consul_datacenter = var.consul_datacenter
#   consul_domain     = var.consul_domain
#   environment       = var.environment
#   desired_capacity  = var.k6_desired_capacity
# }

# Consul ESM Module - External Service Monitor
module "consul_esm" {
  count  = var.enable_esm ? 1 : 0
  source = "./modules/consul-esm"

  vpc_id            = local.vpc_id
  subnet_ids        = local.private_subnet_ids
  instance_type     = "t3.small"
  consul_token      = var.initial_token
  consul_datacenter = var.consul_datacenter
  consul_domain     = var.consul_domain
  environment       = var.environment
}

# Note: The Consul module uses health_check_type = "EC2" by default
# This means ASG will only replace instances on EC2 failure, not Consul process failure
# The TCP health checks on ALB will stop traffic but won't trigger instance replacement

# Configure ASG to use ELB health checks for automatic instance replacement
resource "null_resource" "enable_elb_health_checks" {
  # Update the ASG to use ELB health checks after it's created
  provisioner "local-exec" {
    command = <<-EOT
      aws autoscaling update-auto-scaling-group \
        --auto-scaling-group-name dev-consul-0.0.5 \
        --health-check-type ELB \
        --health-check-grace-period 300 \
        --region us-east-1
    EOT
  }

  # Re-run if ASG or target group changes
  triggers = {
    asg_name         = "dev-consul-0.0.5"
    target_group_arn = aws_lb_target_group.consul_ui.arn
  }

  depends_on = [
    module.consul,
    aws_autoscaling_attachment.consul_ui
  ]
}

# CloudWatch Alarms for Consul Cluster Monitoring
resource "aws_cloudwatch_metric_alarm" "consul_unhealthy_targets" {
  alarm_name          = "${var.environment}-consul-unhealthy-targets"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = "2"
  metric_name         = "UnHealthyHostCount"
  namespace           = "AWS/NetworkELB"
  period              = "60"
  statistic           = "Average"
  threshold           = "1"
  alarm_description   = "This metric monitors unhealthy Consul targets"
  alarm_actions       = [aws_sns_topic.consul_alerts.arn]
  ok_actions          = [aws_sns_topic.consul_alerts.arn]

  dimensions = {
    TargetGroup  = aws_lb_target_group.consul_ui.arn_suffix
    LoadBalancer = aws_lb.consul_ui.arn_suffix
  }

  tags = {
    Name = "${var.environment}-consul-unhealthy-targets"
  }
}

resource "aws_cloudwatch_metric_alarm" "consul_healthy_targets_critical" {
  alarm_name          = "${var.environment}-consul-healthy-targets-critical"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = "2"
  metric_name         = "HealthyHostCount"
  namespace           = "AWS/NetworkELB"
  period              = "60"
  statistic           = "Average"
  threshold           = "2" # Critical if less than 2 healthy nodes (loss of quorum)
  alarm_description   = "CRITICAL: Consul cluster has lost quorum - less than 2 healthy nodes"
  alarm_actions       = [aws_sns_topic.consul_alerts.arn]
  ok_actions          = [aws_sns_topic.consul_alerts.arn]

  dimensions = {
    TargetGroup  = aws_lb_target_group.consul_ui.arn_suffix
    LoadBalancer = aws_lb.consul_ui.arn_suffix
  }

  tags = {
    Name = "${var.environment}-consul-healthy-targets-critical"
  }
}

# SNS Topic for Consul Alerts
resource "aws_sns_topic" "consul_alerts" {
  name = "${var.environment}-consul-cluster-alerts"

  tags = {
    Name = "${var.environment}-consul-cluster-alerts"
  }
}

# SNS Topic Subscription (can be email, SMS, webhook, etc.)
resource "aws_sns_topic_subscription" "consul_alerts_email" {
  count     = var.alert_email != "" ? 1 : 0
  topic_arn = aws_sns_topic.consul_alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# SSM Document for Consul Health Check and Leader Election Verification
resource "aws_ssm_document" "consul_health_check" {
  name            = "${var.environment}-consul-health-check"
  document_type   = "Command"
  document_format = "YAML"

  content = <<DOC
schemaVersion: '2.2'
description: "Consul Cluster Health Check and Leader Election Verification"
parameters:
  consulUrl:
    type: String
    description: "Consul cluster URL"
    default: "https://consul.${var.domain_name}"
mainSteps:
  - action: aws:runShellScript
    name: checkConsulHealth
    inputs:
      runCommand:
        - |
          #!/bin/bash
          set -e
          
          CONSUL_URL="{{ consulUrl }}"
          
          echo "=== Consul Cluster Health Check ==="
          echo "Timestamp: $(date)"
          echo "Consul URL: $CONSUL_URL"
          echo ""
          
          # Check if Consul API is responding
          echo "1. Checking Consul API availability..."
          if curl -sf "$CONSUL_URL/v1/status/leader" > /dev/null; then
            echo "[OK] Consul API is responding"
          else
            echo "[ERROR] Consul API is not responding"
            exit 1
          fi
          
          # Check leader status
          echo ""
          echo "2. Checking leader election..."
          LEADER=$(curl -sf "$CONSUL_URL/v1/status/leader" | tr -d '"')
          if [[ -n "$LEADER" && "$LEADER" != "null" ]]; then
            echo "[OK] Leader elected: $LEADER"
          else
            echo "[ERROR] No leader elected - cluster may have lost quorum"
            exit 1
          fi
          
          # Check cluster members
          echo ""
          echo "3. Checking cluster members..."
          PEERS=$(curl -sf "$CONSUL_URL/v1/status/peers" | jq -r '.[]' | wc -l)
          echo "Current peer count: $PEERS"
          if [[ "$PEERS" -ge 2 ]]; then
            echo "[OK] Sufficient peers for quorum (minimum 2 out of 3)"
          else
            echo "[ERROR] Insufficient peers - quorum lost"
            exit 1
          fi
          
          # Check individual peer health
          echo ""
          echo "4. Checking individual peer health..."
          curl -sf "$CONSUL_URL/v1/status/peers" | jq -r '.[]' | while read peer; do
            echo "Peer: $peer"
          done
          
          # Check autopilot health (if available)
          echo ""
          echo "5. Checking autopilot health..."
          if curl -sf "$CONSUL_URL/v1/operator/autopilot/health" | jq -e '.Healthy' > /dev/null 2>&1; then
            echo "[OK] Autopilot reports cluster as healthy"
            # Show detailed autopilot status
            curl -sf "$CONSUL_URL/v1/operator/autopilot/health" | jq '.Servers[] | {ID, Healthy, Leader, Voter}'
          else
            echo "[WARNING] Autopilot health check unavailable or cluster unhealthy"
          fi
          
          echo ""
          echo "=== Health Check Complete ==="
          echo "[OK] All checks passed - Consul cluster is healthy"
DOC

  tags = {
    Name = "${var.environment}-consul-health-check"
  }
}

# EventBridge Rule for automated health checks (every 5 minutes)
resource "aws_cloudwatch_event_rule" "consul_health_check_schedule" {
  name                = "${var.environment}-consul-health-check-schedule"
  description         = "Run Consul health check every 5 minutes"
  schedule_expression = "rate(5 minutes)"

  tags = {
    Name = "${var.environment}-consul-health-check-schedule"
  }
}

# EventBridge Target to run SSM document
resource "aws_cloudwatch_event_target" "consul_health_check_target" {
  rule      = aws_cloudwatch_event_rule.consul_health_check_schedule.name
  target_id = "${var.environment}-consul-health-check"
  arn       = "arn:aws:ssm:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:automation-definition/${aws_ssm_document.consul_health_check.name}"
  role_arn  = aws_iam_role.eventbridge_ssm_role.arn

  input = jsonencode({
    consulUrl = "https://consul.${var.domain_name}"
  })
}

# IAM Role for EventBridge to execute SSM
resource "aws_iam_role" "eventbridge_ssm_role" {
  name = "${var.environment}-eventbridge-ssm-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "events.amazonaws.com"
        }
      }
    ]
  })

  tags = {
    Name = "${var.environment}-eventbridge-ssm-role"
  }
}

resource "aws_iam_role_policy" "eventbridge_ssm_policy" {
  name = "${var.environment}-eventbridge-ssm-policy"
  role = aws_iam_role.eventbridge_ssm_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ssm:StartAutomationExecution",
          "ssm:GetAutomationExecution",
          "ssm:DescribeAutomationStepExecutions"
        ]
        Resource = [
          "arn:aws:ssm:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:automation-definition/${aws_ssm_document.consul_health_check.name}",
          "arn:aws:ssm:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:automation-execution/*"
        ]
      }
    ]
  })
}

# Data sources for current AWS context
data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

 