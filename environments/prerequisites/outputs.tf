output "vpc_id" {
  description = "ID of the created VPC"
  value       = aws_vpc.main.id
}

output "private_subnet_ids" {
  description = "IDs of the private subnets"
  value       = aws_subnet.private[*].id
}

output "public_subnet_ids" {
  description = "IDs of the public subnets"
  value       = aws_subnet.public[*].id
}

output "snapshot_bucket_id" {
  description = "ID of the S3 bucket for Consul snapshots"
  value       = aws_s3_bucket.consul_snapshots.id
}

output "route53_zone_id" {
  description = "ID of the Route53 hosted zone"
  value       = aws_route53_zone.consul.zone_id
}

output "route53_name_servers" {
  description = "Name servers for the Route53 zone"
  value       = aws_route53_zone.consul.name_servers
}

output "parent_zone_id" {
  description = "ID of the parent Route53 zone"
  value       = data.aws_route53_zone.parent.zone_id
}

output "dns_validation" {
  description = "DNS validation information"
  value = {
    parent_zone_name = data.aws_route53_zone.parent.name
    consul_zone_name = aws_route53_zone.consul.name
    ns_record_name   = aws_route53_record.consul_ns.name
    ns_record_values = aws_route53_record.consul_ns.records
  }
} 