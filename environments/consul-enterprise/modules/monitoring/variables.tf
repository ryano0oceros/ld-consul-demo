variable "vpc_id" {
  description = "ID of the VPC"
  type        = string
}

variable "subnet_ids" {
  description = "List of private subnet IDs to deploy monitoring instances into"
  type        = list(string)
}

variable "public_subnet_ids" {
  description = "List of public subnet IDs for the ALB"
  type        = list(string)
}

variable "instance_type" {
  description = "EC2 instance type for monitoring instances"
  type        = string
}

variable "consul_token" {
  description = "Consul ACL token for monitoring"
  type        = string
  sensitive   = true
}

variable "consul_datacenter" {
  description = "Consul datacenter name"
  type        = string
}

variable "consul_domain" {
  description = "Consul domain name"
  type        = string
}

variable "route53_zone_id" {
  description = "Route53 zone ID for DNS records"
  type        = string
}

variable "environment" {
  description = "Environment name for tagging"
  type        = string
  default     = "dev"
}

variable "prometheus_version" {
  description = "Version of Prometheus to install"
  type        = string
  default     = "2.49.1"
}

variable "grafana_version" {
  description = "Version of Grafana to install"
  type        = string
  default     = "10.3.3"
}

variable "grafana_admin_password" {
  description = "Admin password for Grafana"
  type        = string
  sensitive   = true
}

variable "retention_days" {
  description = "Number of days to retain Prometheus data"
  type        = number
  default     = 15
}

variable "scrape_interval" {
  description = "How frequently to scrape targets"
  type        = string
  default     = "15s"
}

variable "evaluation_interval" {
  description = "How frequently to evaluate rules"
  type        = string
  default     = "15s"
}

variable "alertmanager_enabled" {
  description = "Whether to enable Alertmanager"
  type        = bool
  default     = true
}

variable "prometheus_disk_size" {
  description = "Size of the Prometheus data disk in GB"
  type        = number
  default     = 50
} 