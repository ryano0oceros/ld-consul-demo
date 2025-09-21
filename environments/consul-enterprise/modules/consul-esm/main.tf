locals {
  name_prefix = "${var.environment}-consul-esm"
  esm_config = {
    log_level       = "INFO"
    enable_syslog   = false

    # Basic ESM settings
    node_reconnect_timeout = "72h"
    node_probe_interval = var.ping_interval
    http_addr = "0.0.0.0:8080"
    disable_coordinate_updates = false
    instance_id = "consul-esm-${var.environment}"

    # Consul connection configuration
    consul = {
      address    = "consul.${var.consul_domain}:8500"
      token      = var.consul_token
      datacenter = var.consul_datacenter
    }

    # Service registration
    service = {
      name = "consul-esm"
      tag  = "external-service-monitor"
    }

    # External node metadata - Using standard ESM detection keys
    external_node_meta = {
      "external-node" = "true"      # Standard ESM detection key
      "external-probe" = "true"     # Enable ESM node health probing
    }

    # Telemetry configuration
    telemetry = {
      disable_hostname = true
      prometheus_retention_time = "60s"
    }
  }
}

# Get the latest Amazon Linux 2 AMI
data "aws_ami" "amazon_linux_2" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["amzn2-ami-hvm-*-x86_64-gp2"]
  }
}

# IAM role for ESM instance
resource "aws_iam_role" "esm" {
  name = "${local.name_prefix}-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
      }
    ]
  })
}

# IAM instance profile
resource "aws_iam_instance_profile" "esm" {
  name = "${local.name_prefix}-profile"
  role = aws_iam_role.esm.name
}

# Allow SSM access for remote management
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.esm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Allow CloudWatch agent access
resource "aws_iam_role_policy_attachment" "cloudwatch_agent" {
  role       = aws_iam_role.esm.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

# Allow CloudWatch logs access
resource "aws_iam_role_policy_attachment" "cloudwatch_logs" {
  role       = aws_iam_role.esm.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchLogsFullAccess"
}

# Add IAM policy for reading SSM parameters
resource "aws_iam_role_policy" "ssm_parameters" {
  name = "${local.name_prefix}-ssm-parameters"
  role = aws_iam_role.esm.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ssm:GetParameter",
          "ssm:GetParameters",
          "ssm:GetParametersByPath"
        ]
        Resource = [
          aws_ssm_parameter.esm_config.arn
        ]
      }
    ]
  })
}

# Security group for ESM
resource "aws_security_group" "esm" {
  name_prefix = "${local.name_prefix}-sg"
  vpc_id      = var.vpc_id

  # Allow all traffic from VPC for debugging
  ingress {
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8"]
    description = "Allow all TCP traffic from private networks"
  }

  ingress {
    from_port   = 0
    to_port     = 65535
    protocol    = "udp"
    cidr_blocks = ["10.0.0.0/8"]
    description = "Allow all UDP traffic from private networks"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow all outbound traffic"
  }

  tags = {
    Name = "${local.name_prefix}-sg"
  }
}

# Create ESM configuration
resource "aws_ssm_parameter" "esm_config" {
  name  = "/${var.environment}-consul/esm/config"
  type  = "SecureString"
  value = jsonencode(local.esm_config)
}

# Launch template for ESM
resource "aws_launch_template" "esm" {
  name_prefix   = "${local.name_prefix}-lt"
  image_id      = data.aws_ami.amazon_linux_2.id
  instance_type = var.instance_type

  network_interfaces {
    associate_public_ip_address = false
    security_groups             = [aws_security_group.esm.id]
  }

  iam_instance_profile {
    name = aws_iam_instance_profile.esm.name
  }

  user_data = base64encode(templatefile("${path.module}/templates/user_data.sh.tpl", {
    esm_version           = var.esm_version
    node_exporter_version = var.node_exporter_version
    config_param_name     = aws_ssm_parameter.esm_config.name
    region                = data.aws_region.current.name
    consul_domain         = var.consul_domain
    consul_token          = var.consul_token
    consul_datacenter     = var.consul_datacenter
    ping_interval         = var.ping_interval
    environment           = var.environment
  }))

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "${local.name_prefix}-instance"
    }
  }
}

# Auto Scaling Group for ESM
resource "aws_autoscaling_group" "esm" {
  name_prefix         = "${local.name_prefix}-asg"
  desired_capacity    = 1
  max_size            = 1
  min_size            = 1
  target_group_arns   = []
  vpc_zone_identifier = var.subnet_ids

  launch_template {
    id      = aws_launch_template.esm.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "${local.name_prefix}-instance"
    propagate_at_launch = true
  }
}

# Current region data source
data "aws_region" "current" {} 