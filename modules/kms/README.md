# modules/kms

A customer managed key with rotation, an alias, and a key policy assembled from the principals you pass in.

```hcl
module "kms_data" {
  source = "../../modules/kms"

  name        = "zayment-prod-data"
  description = "Encrypts EBS volumes, RDS storage and the database master secret"

  service_principals = [
    "rds.amazonaws.com",
    "secretsmanager.amazonaws.com",
  ]

  tags = { Environment = "prod" }
}
```

## Decisions worth knowing

- **The account root always keeps `kms:*`.** Without that statement the key becomes unmanageable — IAM can no longer delegate access to it, and a key you cannot administer is a key you cannot recover.
- **Service access is scoped by `aws:SourceAccount`,** so another account cannot use a principal like `logs.ap-south-1.amazonaws.com` to reach this key.
- **`CreateGrant` for key users is conditioned on `kms:GrantIsForAWSResource`** — grants can only be created on behalf of AWS services (how EBS and RDS attach a key to a volume), not handed out freely.
- **Rotation is on and the deletion window is 30 days** by default. Deletion is irreversible and takes every object encrypted with the key with it; the window is the only chance to cancel.
- CloudWatch Logs needs the regional principal (`logs.<region>.amazonaws.com`), not `logs.amazonaws.com`.
