variable "vpc_id" {
  description = "ID of the VPC"
  type        = string
}

variable "subnet_ids" {
  description = "List of subnet IDs to deploy ESM into"
  type        = list(string)
}

variable "instance_type" {
  description = "EC2 instance type for ESM"
  type        = string
}

variable "consul_token" {
  description = "Consul ACL token for ESM"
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

variable "esm_version" {
  description = "Version of Consul ESM to install"
  type        = string
  default     = "0.7.1"
}

variable "environment" {
  description = "Environment name for tagging"
  type        = string
  default     = "dev"
}

variable "node_exporter_version" {
  description = "Version of node_exporter to install for monitoring"
  type        = string
  default     = "1.7.0"
}

variable "ping_type" {
  description = "Type of ping to use for health checks (socket or ping)"
  type        = string
  default     = "socket"
}

variable "ping_interval" {
  description = "Interval between ping checks"
  type        = string
  default     = "10s"
} 