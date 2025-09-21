locals {
  name_prefix = "${var.environment}-k6-load-testing"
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

# IAM role for K6 load testing instances
resource "aws_iam_role" "k6" {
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

# Allow SSM access for remote management
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.k6.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Allow CloudWatch agent access
resource "aws_iam_role_policy_attachment" "cloudwatch_agent" {
  role       = aws_iam_role.k6.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

# Allow CloudWatch logs access
resource "aws_iam_role_policy_attachment" "cloudwatch_logs" {
  role       = aws_iam_role.k6.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchLogsFullAccess"
}

# Add IAM policy for reading SSM parameters
# SSM parameters IAM policy removed - we now use S3 for large files
# Small config files and scripts are deployed directly via user data

# IAM instance profile
resource "aws_iam_instance_profile" "k6" {
  name = "${local.name_prefix}-profile"
  role = aws_iam_role.k6.name
}

# Security group for K6 load testing
resource "aws_security_group" "k6" {
  name_prefix = "${local.name_prefix}-sg"
  vpc_id      = var.vpc_id

  # Allow all traffic from VPC for load testing
  ingress {
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8"]
    description = "Allow all TCP traffic from private networks"
  }

  # Allow SSH from anywhere (demo environment)
  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow SSH from anywhere (demo environment)"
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

# Launch template for K6 load testing
resource "aws_launch_template" "k6" {
  name_prefix   = "${local.name_prefix}-lt"
  image_id      = data.aws_ami.amazon_linux_2.id
  instance_type = var.instance_type
  key_name      = var.key_name

  network_interfaces {
    associate_public_ip_address = true
    security_groups             = [aws_security_group.k6.id]
  }

  iam_instance_profile {
    name = aws_iam_instance_profile.k6.name
  }

  user_data = base64encode(templatefile("${path.module}/templates/user_data.sh.tpl", {
    consul_datacenter = var.consul_datacenter
    consul_domain     = var.consul_domain
    consul_token      = var.consul_token
    region            = data.aws_region.current.name
    environment       = var.environment
    s3_bucket         = aws_s3_bucket.k6_test_files.bucket
    s3_key_enterprise_test = aws_s3_object.consul_enterprise_stress_test.key
  }))

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name              = "${local.name_prefix}-instance"
      Environment       = var.environment
      Purpose           = "load-testing"
      K6TestFilesBucket = aws_s3_bucket.k6_test_files.bucket
    }
  }
}

# Auto Scaling Group for K6 load testing (normally 0, scale up when testing)
resource "aws_autoscaling_group" "k6" {
  name_prefix         = "${local.name_prefix}-asg"
  desired_capacity    = var.desired_capacity
  max_size            = var.max_size
  min_size            = var.min_size
  vpc_zone_identifier = var.subnet_ids

  launch_template {
    id      = aws_launch_template.k6.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "${local.name_prefix}-instance"
    propagate_at_launch = true
  }
}

# Data sources
data "aws_region" "current" {}
data "aws_subnet" "first" {
  id = var.subnet_ids[0]
}

# SSM document for Go-based partition tests removed
# The Go test implementation is kept in templates/ for reference but not deployed

# SSM run command permissions removed since Go test SSM document was removed
# k6 instances use direct script execution via user data instead

# Get current AWS account ID
data "aws_caller_identity" "current" {}

# SSM Parameters for test scripts - only enterprise 7K test files remain
# Other test files removed to focus on enterprise-scale 7000 partition testing

# Go test files kept in repository for reference but not deployed
# - consul-partition-test.go.tpl
# - run-partition-test.sh.tpl  
# These provide alternative implementation examples but are not actively used

# S3 bucket for storing large k6 test files
resource "aws_s3_bucket" "k6_test_files" {
  bucket = "${var.environment}-k6-test-files-${random_id.bucket_suffix.hex}"
  
  tags = {
    Name        = "${var.environment}-k6-test-files"
    Environment = var.environment
    Purpose     = "k6-load-testing"
  }
}

resource "random_id" "bucket_suffix" {
  byte_length = 4
}

resource "aws_s3_bucket_versioning" "k6_test_files" {
  bucket = aws_s3_bucket.k6_test_files.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "k6_test_files" {
  bucket = aws_s3_bucket.k6_test_files.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "k6_test_files" {
  bucket = aws_s3_bucket.k6_test_files.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Store large test files in S3 (files that exceed SSM parameter limits)
resource "aws_s3_object" "consul_enterprise_stress_test" {
  bucket = aws_s3_bucket.k6_test_files.id
  key    = "scripts/consul-enterprise-stress-test.js"
  source = "${path.module}/templates/consul-enterprise-stress-test.js.tpl"
  etag   = filemd5("${path.module}/templates/consul-enterprise-stress-test.js.tpl")
}

resource "aws_s3_object" "run_enterprise_7k_test" {
  bucket = aws_s3_bucket.k6_test_files.id
  key    = "scripts/run-enterprise-7k-test.sh"
  source = "${path.module}/templates/run-enterprise-7k-test.sh.tpl"
  etag   = filemd5("${path.module}/templates/run-enterprise-7k-test.sh.tpl")
}

resource "aws_s3_object" "config_enterprise_7k" {
  bucket  = aws_s3_bucket.k6_test_files.id
  key     = "scripts/config-enterprise-7k.env"
  content = templatefile("${path.module}/templates/config-enterprise-7k.env.tpl", {
    consul_token = var.consul_token
    region       = data.aws_region.current.name
  })
  content_type = "text/plain"
}

# Update IAM role to include S3 access for the k6 instances
resource "aws_iam_role_policy" "k6_s3_access" {
  name = "${var.environment}-k6-s3-access"
  role = aws_iam_role.k6.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:ListBucket"
        ]
        Resource = [
          aws_s3_bucket.k6_test_files.arn,
          "${aws_s3_bucket.k6_test_files.arn}/*"
        ]
      }
    ]
  })
} 