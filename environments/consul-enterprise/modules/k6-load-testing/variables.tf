variable "vpc_id" {
  description = "ID of the VPC"
  type        = string
}

variable "subnet_ids" {
  description = "List of subnet IDs to deploy K6 instances into"
  type        = list(string)
}

variable "key_name" {
  description = "EC2 Key Pair name for SSH access to K6 instances"
  type        = string
  default     = null
}

variable "instance_type" {
  description = "EC2 instance type for K6 load testing instances"
  type        = string
  default     = "m5.2xlarge"
}

variable "consul_token" {
  description = "Consul ACL token for load testing"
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


variable "environment" {
  description = "Environment name for tagging"
  type        = string
  default     = "dev"
}

variable "k6_version" {
  description = "Version of K6 to install"
  type        = string
  default     = "0.57.0"
}

variable "go_version" {
  description = "Version of Go to install"
  type        = string
  default     = "1.23.4"
}

variable "desired_capacity" {
  description = "Desired number of K6 instances (normally 0)"
  type        = number
  default     = 0
}

variable "min_size" {
  description = "Minimum number of K6 instances"
  type        = number
  default     = 0
}

variable "max_size" {
  description = "Maximum number of K6 instances"
  type        = number
  default     = 5
} 