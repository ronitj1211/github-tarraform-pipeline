# modules/ec2

An Ubuntu 24.04 LTS instance with an instance profile, security group, log group and alarms.

```hcl
module "app_server" {
  source = "../../modules/ec2"

  name        = "zayment-prod-app"
  environment = "prod"

  vpc_id    = module.vpc.vpc_id
  subnet_id = module.vpc.private_subnet_ids[0]

  instance_type = "t3.micro"
  ami_id        = "ami-0123456789abcdef0"   # pin in prod
  kms_key_arn   = module.kms_data.key_arn

  ingress_rules = [
    {
      description              = "HTTP from the load balancer"
      from_port                = 80
      to_port                  = 80
      source_security_group_id = module.alb.security_group_id
    },
  ]

  alarm_actions = [aws_sns_topic.alerts.arn]
  tags          = { Environment = "prod" }
}
```

## Access

There is no SSH and no key pair. The instance profile carries `AmazonSSMManagedInstanceCore`, so you connect through Session Manager:

```bash
aws ssm start-session --target $(terraform output -raw app_instance_id)
```

Every session is logged in CloudTrail, and access is revoked by changing IAM rather than by rotating keys.

## Decisions worth knowing

- **IMDSv2 is required** (`http_tokens = "required"`, hop limit 1). This closes the SSRF-to-credential-theft path that IMDSv1 leaves open.
- **`ignore_changes = [ami]`.** With `ami_id = ""` the module resolves the newest Canonical image at plan time; without this, an unrelated apply would replace a running instance the day Canonical publishes a new build. Pin `ami_id` in prod and bump it deliberately.
- **`user_data_replace_on_change = false`.** Editing the bootstrap script does not destroy the instance. The new script applies on the next rebuild — taint the instance when you need it sooner. For workloads that should roll on every change, move to a launch template and an ASG.
- **Root volume is encrypted gp3** with a customer managed key when one is passed.
- **Ingress rules are validated**: each rule sets exactly one of `cidr_ipv4` or `source_security_group_id`. Prefer the security group form — it survives IP changes and expresses the actual dependency.
- The AMI lookup pins Canonical's publisher account (`099720109477`) rather than trusting a name pattern alone.
