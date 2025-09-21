variable "aws_region" {
  description = "AWS region to deploy resources into"
  type        = string
  default     = "us-east-1"
}

variable "environment" {
  description = "Environment name for tagging"
  type        = string
  default     = "dev"
}

variable "instance_type" {
  description = "EC2 instance type for Consul servers"
  type        = string
  default     = "m5.large"
}

variable "domain_name" {
  description = "Domain name for Consul"
  type        = string
  default     = "consul.projectrefuge.io"
}

variable "consul_version" {
  description = "Version of Consul Enterprise to install"
  type        = string
  default     = "1.19.2+ent"
}

variable "consul_nodes" {
  description = "Number of Consul server nodes"
  type        = number
  default     = 3
}

variable "enable_monitoring" {
  description = "Enable Prometheus and Grafana monitoring"
  type        = bool
  default     = true
}

variable "enable_esm" {
  description = "Whether to enable Consul ESM"
  type        = bool
  default     = true
}

# Data from prerequisites - fallback to hardcoded values if not provided
variable "vpc_id" {
  description = "ID of the VPC"
  type        = string
  default     = "vpc-092b5141d741d4bec" # Default to existing VPC
}

variable "private_subnet_ids" {
  description = "List of private subnet IDs"
  type        = list(string)
  default     = ["subnet-054d96c002ab9f83a", "subnet-021acb42115f43ba4", "subnet-0688726c0774438b6"]
}

variable "public_subnet_ids" {
  description = "List of public subnet IDs"
  type        = list(string)
  default     = ["subnet-02104e1ab2bc0d17a", "subnet-010810c62bed16b84", "subnet-01ffd2979a349357c"]
}

variable "route53_zone_id" {
  description = "Route53 zone ID for DNS records"
  type        = string
  default     = "Z087574935MPLYJNRZD1I" # Default to existing zone
}

variable "snapshot_bucket_id" {
  description = "ID of the S3 bucket for Consul snapshots"
  type        = string
  default     = "breaking-consul-083732173806" # Default to existing bucket
}

variable "consul_datacenter" {
  description = "Name of the Consul datacenter"
  type        = string
  default     = "dc1"
}

variable "consul_domain" {
  description = "Domain name for Consul"
  type        = string
  default     = "consul.projectrefuge.io"
}

variable "consul_cluster_version" {
  description = "Version of the Consul cluster deployment"
  type        = string
  default     = "0.0.5"
}

variable "monitoring_instance_type" {
  description = "Instance type for monitoring servers"
  type        = string
  default     = "t3.medium"
}

variable "grafana_admin_password" {
  description = "Admin password for Grafana"
  type        = string
  sensitive   = true
  default     = "admin123!@#"
}

variable "initial_token" {
  description = "Initial ACL token for Consul access"
  type        = string
  sensitive   = true
  default     = "09bcb4df-6545-d78c-33f5-69ff3c374a81" # Use existing token
}

# Consul Enterprise License
variable "consul_license" {
  description = "Consul Enterprise license string"
  type        = string
  sensitive   = true
  default     = "" # Will be read from license.hclic file, empty string as fallback
}

# K6 Load Testing variables
variable "enable_k6_load_testing" {
  description = "Enable K6 load testing infrastructure"
  type        = bool
  default     = true
}

variable "k6_instance_type" {
  description = "Instance type for K6 load testing instances"
  type        = string
  default     = "t3.medium"
}

variable "k6_desired_capacity" {
  description = "Desired number of K6 instances (set to 0 to disable, scale up when testing)"
  type        = number
  default     = 1
}

variable "alert_email" {
  description = "Email address for Consul cluster alerts (leave empty to disable email notifications)"
  type        = string
  default     = ""
}
