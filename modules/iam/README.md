# modules/iam

An IAM role that GitHub Actions assumes over OIDC, with a trust policy scoped to specific repository subjects and a built-in remote-state policy.

```hcl
module "github_actions_apply_role" {
  source = "../modules/iam"

  name              = "zayment-gha-terraform-prod-apply"
  oidc_provider_arn = aws_iam_openid_connect_provider.github.arn

  allowed_subjects = [
    "repo:zayment-org/zayment-infra:environment:prod",
  ]

  # prod is owned by the main branch, so pin the role to it as well.
  allowed_refs = ["refs/heads/main"]

  state_bucket_arn   = aws_s3_bucket.state.arn
  state_key_prefixes = ["prod/*"]
  lock_table_arn     = aws_dynamodb_table.lock.arn
  state_kms_key_arn  = module.state_kms.key_arn

  managed_policy_arns = [aws_iam_policy.terraform_provisioning.arn]
}
```

## Subjects

The `sub` claim is what decides who may assume the role. The useful forms:

| Subject | Matches |
|---|---|
| `repo:<org>/<repo>:ref:refs/heads/<branch>` | Workflows running on that branch |
| `repo:<org>/<repo>:pull_request` | Workflows triggered by a pull request |
| `repo:<org>/<repo>:environment:prod` | Jobs that declare `environment: prod` — issued only after the environment's protection rules pass |

The last one is the important one: pairing an apply role with an `environment:` subject means the manual approval gate is enforced by AWS's trust policy, not just by GitHub's UI. Someone who can edit a workflow file still cannot obtain those credentials without an approver.

## Refs

`allowed_refs` adds a second, independent condition on the token's `ref` claim. In this repo each environment is owned by one branch (`dev`, `staging`, `main` → prod), so every apply role is pinned to its branch: a job would need *both* the right environment claim and the right branch to assume it.

Leave it empty for plan roles. A `pull_request` token's `ref` is `refs/pull/<n>/merge`, so any branch pattern would reject every PR.

## Decisions worth knowing

- **A wildcard repository is rejected.** `allowed_subjects` must start with `repo:` and must not contain `repo:*` — that pattern would let any repository on GitHub assume the role, and it is an easy mistake to make while debugging.
- **The audience condition is not optional.** Without `aud = sts.amazonaws.com` the role would accept tokens GitHub minted for something else entirely.
- **State access is scoped by prefix.** `state_key_prefixes = ["prod/*"]` means the prod role cannot read or write dev state, so environment isolation is enforced by IAM rather than by directory convention.
- **`max_session_duration` should be just above your longest apply.** An hour is generous for this repo.
