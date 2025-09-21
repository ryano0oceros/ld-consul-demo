# Consul Enterprise Prerequisites

This Terraform configuration creates the prerequisite infrastructure required for deploying HashiCorp Consul Enterprise using the [terraform-aws-consul-enterprise-hvd](https://github.com/hashicorp/terraform-aws-consul-enterprise-hvd) module.

## Prerequisites

- AWS CLI configured with appropriate credentials
- Terraform >= 1.0.0
- AWS account with appropriate permissions

## Required Environment Variables

Export your AWS credentials as environment variables:

```bash
export AWS_ACCESS_KEY_ID="your_access_key"
export AWS_SECRET_ACCESS_KEY="your_secret_key"
```

## Resources Created

This configuration creates the following resources:

- VPC with DNS support enabled
- 3 public subnets (one per AZ)
- 3 private subnets (one per AZ)
- Internet Gateway
- NAT Gateway
- Route tables for public and private subnets
- S3 bucket for Consul snapshots
- Route53 hosted zone for Consul DNS

## Usage

1. Update the `terraform.tfvars` file with your desired values:
   - Set appropriate CIDR ranges
   - Set your S3 bucket name
   - Set your domain name

2. Initialize Terraform:
```bash
terraform init
```

3. Review the plan:
```bash
terraform plan
```

4. Apply the configuration:
```bash
terraform apply
```

## Outputs

The following outputs are available:

- `vpc_id`: ID of the created VPC
- `private_subnet_ids`: List of private subnet IDs
- `public_subnet_ids`: List of public subnet IDs
- `snapshot_bucket_id`: ID of the S3 bucket for Consul snapshots
- `route53_zone_id`: ID of the Route53 hosted zone
- `route53_name_servers`: Name servers for the Route53 zone

These outputs will be used in the subsequent Consul Enterprise deployment. 