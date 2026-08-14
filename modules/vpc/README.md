# modules/vpc

A VPC with public and private subnets across multiple AZs, NAT egress, and flow logs.

```hcl
module "vpc" {
  source = "../../modules/vpc"

  name       = "zayment-prod"
  cidr_block = "10.30.0.0/16"
  az_count   = 3

  enable_nat_gateway = true
  single_nat_gateway = false   # one NAT per AZ

  enable_s3_endpoint    = true
  enable_ssm_endpoints  = true
  flow_logs_kms_key_arn = module.kms_observability.key_arn

  tags = { Environment = "prod" }
}
```

## Subnet layout

With the defaults, a `/16` is carved into `/20`s: public subnets take indexes `0..n`, private subnets start at index 8. So `10.30.0.0/16` with 3 AZs gives public `10.30.0.0/20`, `10.30.16.0/20`, `10.30.32.0/20` and private `10.30.128.0/20`, `10.30.144.0/20`, `10.30.160.0/20`. Pass `public_subnet_cidrs` / `private_subnet_cidrs` to override.

## Decisions worth knowing

- **Public subnets do not auto-assign public IPs.** Anything that genuinely needs one attaches an EIP explicitly, so nothing becomes internet-reachable by accident.
- **One private route table per AZ.** With `single_nat_gateway = false` each AZ egresses through its own NAT, so losing an AZ does not cut egress for the others. `single_nat_gateway = true` points them all at one NAT — cheaper, single point of failure, fine for dev.
- **The default security group is stripped.** AWS will not let Terraform delete it, so the module adopts it and removes every rule. If something is attached to it, it has no connectivity — which is the intended signal.
- **S3 gateway endpoint is on by default.** It is free and keeps S3 traffic (including Terraform state) off the NAT gateway.
- **SSM interface endpoints are off by default** — three ENIs per AZ costs real money, and Session Manager already works through NAT. Turn them on where you want SSM to survive a NAT failure, or where private subnets have no NAT at all.
