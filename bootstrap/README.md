# bootstrap

Everything the pipeline needs before it can run: the remote state backend, the GitHub OIDC trust, and the IAM roles CI assumes.

Applied **once, by a human**, with elevated credentials. After that it changes rarely — and when it does, it is the highest-risk change in the repo, which is why `CODEOWNERS` puts it behind the infra leads.

## What it creates

| Resource | Purpose |
|---|---|
| S3 bucket `zayment-terraform-state` | Remote state. Versioned, SSE-KMS, public access blocked, HTTP and unencrypted uploads denied, `prevent_destroy` |
| DynamoDB table `zayment-tf-lock` | State locking, PITR enabled, encrypted with the same CMK, `prevent_destroy` |
| KMS key `alias/zayment-terraform-state` | Encrypts state objects and the lock table |
| OIDC provider | Trusts `token.actions.githubusercontent.com` for audience `sts.amazonaws.com` |
| `zayment-gha-terraform-<env>-plan` | Read-only role for PR plans. Trusted from `pull_request` and from the environment branches (so the drift check can run) |
| `zayment-gha-terraform-<env>-apply` | Write role. Trusted **only** from `environment:<env>` *and* that environment's branch, so the prod gate is enforced in IAM |
| `zayment-terraform-provisioning` | The permissions policy, with deny guardrails against privilege escalation |

## Running it

```bash
cd bootstrap
vim terraform.tfvars      # github_repository, bucket name (globally unique), region
terraform init            # local state — the backend does not exist yet
terraform plan
terraform apply
terraform output next_steps
```

Wire the outputs into GitHub as described in `next_steps`, then move this layer onto the backend it just created:

```bash
# uncomment the backend block in versions.tf
terraform init -migrate-state
```

## Branch mapping

`environment_branches` records which branch owns each environment:

```hcl
environment_branches = {
  dev     = "dev"
  staging = "staging"
  prod    = "main"
}
```

It drives the `ref` pin in each apply role's trust policy. **It must stay in step with the branch → environment `case` statements in `.github/workflows/terraform-plan.yml` and `terraform-apply.yml`** — change one without the other and the affected environment's applies fail at `sts:AssumeRoleWithWebIdentity`.

## Notes

- The `prevent_destroy` lifecycle blocks on the bucket and table are deliberate. Removing them to run a `terraform destroy` deletes the record of everything that exists in AWS.
- `create_oidc_provider = false` if the account already has a GitHub OIDC provider — an account can only have one per issuer URL.
- The provisioning policy is broad at the service level (`ec2:*`, `rds:*`) and narrow where it matters: no IAM users, no access keys, no touching the OIDC provider, no editing its own roles, no deleting the state backend. Tighten the service grants further once the resource set stops changing.
- Set `prod_permissions_boundary_arn` if you maintain a boundary policy — it caps what the prod role can do regardless of what is attached to it later.
