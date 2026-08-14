# modules/rds

A PostgreSQL instance in private subnets, encrypted, backed up, and reachable only from the security groups you name.

```hcl
module "database" {
  source = "../../modules/rds"

  name       = "zayment-prod-db"
  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnet_ids

  instance_class = "db.t3.micro"
  engine_version = "16"

  kms_key_arn        = module.kms_data.key_arn
  secret_kms_key_arn = module.kms_data.key_arn

  allowed_security_group_ids = [module.app_server.security_group_id]

  multi_az                = true
  backup_retention_period = 30
  deletion_protection     = true

  alarm_actions = [aws_sns_topic.alerts.arn]
  tags          = { Environment = "prod" }
}
```

## The master password

There is no `password` argument, and no password in state or in Git. `manage_master_user_password = true` makes RDS generate the credential, store it in Secrets Manager and rotate it there. Terraform only exposes the secret's ARN:

```bash
aws secretsmanager get-secret-value \
  --secret-id "$(terraform output -raw db_master_user_secret_arn)" \
  --query SecretString --output text | jq -r .password
```

## Decisions worth knowing

- **No egress rules on the database security group.** A database does not initiate outbound connections; if it appears to need to, something else is wrong.
- **`rds.force_ssl = 1`** in the parameter group — unencrypted client connections are rejected. It is a static parameter, so it applies on reboot.
- **Performance Insights defaults to off.** It is not supported on `db.t3.micro`/`db.t3.small`; enabling it there fails the apply. Turn it on when the class moves to `db.t3.medium` or larger.
- **`ignore_changes = [engine_version]`.** With `auto_minor_version_upgrade` on, AWS bumps the minor version during the maintenance window. That is expected, not drift to revert.
- **Storage autoscales** from `allocated_storage` up to `max_allocated_storage`, so a full disk does not become an outage.
- **`allowed_cidr_blocks` rejects `0.0.0.0/0`** at the variable level. Prefer `allowed_security_group_ids` entirely.
- **`final_snapshot_identifier` is deterministic** (`<name>-final-snapshot`). Destroying and recreating the same database twice collides on that name — rename or delete the old snapshot first.
