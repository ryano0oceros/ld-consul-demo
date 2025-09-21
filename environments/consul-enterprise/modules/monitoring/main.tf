locals {
  name_prefix         = "${var.environment}-consul-monitoring"
  prometheus_hostname = "prometheus.${var.consul_domain}"
  grafana_hostname    = "grafana.${var.consul_domain}"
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

# IAM role for monitoring instances
resource "aws_iam_role" "monitoring" {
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

# Allow SSM access
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.monitoring.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Allow CloudWatch agent access
resource "aws_iam_role_policy_attachment" "cloudwatch_agent" {
  role       = aws_iam_role.monitoring.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

# Allow CloudWatch logs access
resource "aws_iam_role_policy_attachment" "cloudwatch_logs" {
  role       = aws_iam_role.monitoring.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchLogsFullAccess"
}

# IAM instance profile
resource "aws_iam_instance_profile" "monitoring" {
  name = "${local.name_prefix}-profile"
  role = aws_iam_role.monitoring.name
}

# Security group for monitoring
resource "aws_security_group" "monitoring" {
  name_prefix = "${local.name_prefix}-sg"
  vpc_id      = var.vpc_id

  # Allow HTTP access from anywhere for Grafana and Prometheus
  ingress {
    from_port   = 3000
    to_port     = 3000
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow HTTP access to Grafana from anywhere"
  }

  ingress {
    from_port   = 9090
    to_port     = 9090
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow HTTP access to Prometheus from anywhere"
  }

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

  # Also allow ALB health checks from anywhere in VPC
  ingress {
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    cidr_blocks = ["10.66.0.0/16"] # Specific to your VPC CIDR
    description = "Allow all traffic from VPC CIDR"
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

# Security group for the public ALB
resource "aws_security_group" "monitoring_alb" {
  name_prefix = "${local.name_prefix}-alb-sg"
  vpc_id      = var.vpc_id

  # Allow HTTP access from anywhere for Grafana
  ingress {
    from_port   = 3000
    to_port     = 3000
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow HTTP access to Grafana from anywhere"
  }

  # Allow HTTP access from anywhere for Prometheus
  ingress {
    from_port   = 9090
    to_port     = 9090
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow HTTP access to Prometheus from anywhere"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow all outbound traffic"
  }

  tags = {
    Name = "${local.name_prefix}-alb-sg"
  }
}

# Prometheus configuration
resource "aws_ssm_parameter" "prometheus_config" {
  name = "/${local.name_prefix}/prometheus/config"
  type = "SecureString"
  value = templatefile("${path.module}/templates/prometheus.yml.tpl", {
    scrape_interval     = var.scrape_interval
    evaluation_interval = var.evaluation_interval
    consul_domain       = var.consul_domain
    consul_token        = var.consul_token
    consul_datacenter   = var.consul_datacenter
  })
}

# Grafana configuration
resource "aws_ssm_parameter" "grafana_config" {
  name = "/${local.name_prefix}/grafana/config"
  type = "SecureString"
  value = templatefile("${path.module}/templates/grafana.ini.tpl", {
    admin_password = var.grafana_admin_password
    domain         = var.consul_domain
  })
}

# EBS volume for Prometheus data
resource "aws_ebs_volume" "prometheus_data" {
  availability_zone = data.aws_subnet.first.availability_zone
  size              = var.prometheus_disk_size
  type              = "gp3"

  tags = {
    Name = "${local.name_prefix}-prometheus-data"
  }
}

# Launch template for monitoring
resource "aws_launch_template" "monitoring" {
  name_prefix   = "${local.name_prefix}-lt"
  image_id      = data.aws_ami.amazon_linux_2.id
  instance_type = var.instance_type

  network_interfaces {
    associate_public_ip_address = false
    security_groups             = [aws_security_group.monitoring.id]
  }

  iam_instance_profile {
    name = aws_iam_instance_profile.monitoring.name
  }

  user_data = base64encode(templatefile("${path.module}/templates/user_data.sh.tpl", {
    prometheus_version     = var.prometheus_version
    grafana_version        = var.grafana_version
    consul_token           = var.consul_token
    consul_domain          = var.consul_domain
    consul_datacenter      = var.consul_datacenter
    prometheus_config      = aws_ssm_parameter.prometheus_config.name
    grafana_config         = aws_ssm_parameter.grafana_config.name
    region                 = data.aws_region.current.name
    retention_days         = var.retention_days
    alertmanager_enabled   = var.alertmanager_enabled
    grafana_admin_password = var.grafana_admin_password
  }))

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "${local.name_prefix}-instance"
    }
  }
}

# Auto Scaling Group for monitoring
resource "aws_autoscaling_group" "monitoring" {
  name_prefix         = "${local.name_prefix}-asg"
  desired_capacity    = 1
  max_size            = 1
  min_size            = 1
  target_group_arns   = [aws_lb_target_group.prometheus.arn, aws_lb_target_group.grafana.arn]
  vpc_zone_identifier = var.subnet_ids

  # Use ELB health checks with very long grace period
  health_check_grace_period = 2400  # 40 minutes for service startup
  health_check_type         = "ELB" # Use ELB health checks to see actual status

  launch_template {
    id      = aws_launch_template.monitoring.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "${local.name_prefix}-instance"
    propagate_at_launch = true
  }
}

# Application Load Balancer (now public)
resource "aws_lb" "monitoring" {
  name               = "${local.name_prefix}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.monitoring_alb.id]
  subnets            = var.public_subnet_ids
}

# Target groups
resource "aws_lb_target_group" "prometheus" {
  name     = "${local.name_prefix}-prometheus"
  port     = 9090
  protocol = "HTTP"
  vpc_id   = var.vpc_id

  health_check {
    path                = "/graph"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 10
    interval            = 30
    matcher             = "200,302,301" # Allow redirects
  }
}

resource "aws_lb_target_group" "grafana" {
  name     = "${local.name_prefix}-grafana"
  port     = 3000
  protocol = "HTTP"
  vpc_id   = var.vpc_id

  health_check {
    enabled             = true
    healthy_threshold   = 2
    unhealthy_threshold = 3
    interval            = 30
    matcher             = "200,302,301,401" # Allow redirects and unauthorized (login page)
    path                = "/api/health"     # Use the health API endpoint
    port                = "traffic-port"
    protocol            = "HTTP"
    timeout             = 10
  }
}

# Listeners
resource "aws_lb_listener" "prometheus" {
  load_balancer_arn = aws_lb.monitoring.arn
  port              = "9090"
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.prometheus.arn
  }
}

resource "aws_lb_listener" "grafana" {
  load_balancer_arn = aws_lb.monitoring.arn
  port              = "3000"
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.grafana.arn
  }
}

# Route53 records
resource "aws_route53_record" "prometheus" {
  zone_id = var.route53_zone_id
  name    = local.prometheus_hostname
  type    = "A"

  alias {
    name                   = aws_lb.monitoring.dns_name
    zone_id                = aws_lb.monitoring.zone_id
    evaluate_target_health = true
  }
}

resource "aws_route53_record" "grafana" {
  zone_id = var.route53_zone_id
  name    = local.grafana_hostname
  type    = "A"

  alias {
    name                   = aws_lb.monitoring.dns_name
    zone_id                = aws_lb.monitoring.zone_id
    evaluate_target_health = true
  }
}

# Data sources
data "aws_region" "current" {}

data "aws_subnet" "first" {
  id = var.subnet_ids[0]
} 