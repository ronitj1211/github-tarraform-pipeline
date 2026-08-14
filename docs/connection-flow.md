# Connection Flow — from a Git push to an AWS API call

This document traces exactly what happens between a developer pushing code and Terraform mutating AWS: **how GitHub learns it needs to deploy**, **how the correct state file is selected and locked**, and **how the pipeline authenticates to AWS without any stored credentials**.

Everything below describes the code in this repository, not a generic pattern. File and line references point at the real definitions.

---

## Part 1 — How GitHub gets notified that a deploy is needed

There is no webhook to register and no agent polling for changes. GitHub Actions is *inside* GitHub: the same machinery that accepts your push emits an event onto GitHub's internal event bus, and the Actions service matches that event against the `on:` block of every workflow file **on the branch being pushed**.

### 1.1 The three triggers in this repo

| Event | Emitted when | Workflow | What runs |
|---|---|---|---|
| `pull_request` targeting `dev`, `staging` or `main` | A PR is opened, or a new commit is pushed to its head branch | [terraform-plan.yml](../.github/workflows/terraform-plan.yml) | fmt, validate, tfsec/checkov, `plan` for **the environment owned by the target branch** |
| `push` on `refs/heads/dev`, `refs/heads/staging`, `refs/heads/main` | A PR is merged (a merge is a push) | [terraform-apply.yml](../.github/workflows/terraform-apply.yml) | `apply` to **the environment owned by that branch** |
| `schedule` (cron) | 02:30 UTC, weekdays | [terraform-drift.yml](../.github/workflows/terraform-drift.yml) | `plan` each environment from its own branch; opens an issue if not empty; reports promotion lag |
| `workflow_dispatch` | A human clicks "Run workflow" | plan / apply / drift | Manual re-run; the environment comes from the branch you run it on |

The branch is the routing key for everything below:

| Branch | Environment | State file |
|---|---|---|
| `dev` | `environments/dev` | `dev/platform/terraform.tfstate` |
| `staging` | `environments/staging` | `staging/platform/terraform.tfstate` |
| `main` | `environments/prod` | `prod/platform/terraform.tfstate` |

Both main workflows also carry a **paths filter**, so a README-only commit does not spin up nine Terraform jobs:

```yaml
on:
  push:
    branches: [main]
    paths:
      - "environments/**"
      - "modules/**"
      - ".github/workflows/terraform-apply.yml"
```

### 1.2 The notification chain, step by step

```
Developer                GitHub                          Actions service            Runner (ubuntu-latest)
    │                      │                                    │                          │
    ├─ git push ──────────►│                                    │                          │
    │                      ├─ emits `push` / `pull_request`      │                          │
    │                      │  event internally ────────────────►│                          │
    │                      │                                    ├─ reads .github/workflows/*
    │                      │                                    │  from the pushed commit  │
    │                      │                                    ├─ matches on: + paths     │
    │                      │                                    ├─ creates a workflow run  │
    │                      │                                    ├─ queues each job ───────►│
    │                      │                                    │                          ├─ checkout
    │                      │                                    │                          ├─ setup-terraform
    │                      │                                    │                          ├─ assume AWS role (Part 3)
    │                      │                                    │                          ├─ terraform init (Part 2)
    │                      │                                    │                          └─ plan / apply
```

Two consequences worth internalising:

- **The workflow definition comes from the commit being tested.** A PR that edits `terraform-plan.yml` runs the *edited* version. That is precisely why the plan job is restricted to a read-only AWS role — see [§3.5](#35-why-the-prod-gate-is-enforced-by-aws-not-just-github).
- **Nothing in AWS is notified.** AWS has no idea a deploy is coming; the runner initiates every call outbound. There is no inbound path from GitHub into your account, and no AWS credential sitting in GitHub waiting to be stolen.

### 1.3 How the branch decides the environment

Neither workflow hardcodes an environment. Both begin with a `resolve` job that translates the branch into an environment name and refuses to continue if the branch is unmapped:

```yaml
resolve:
  outputs:
    environment: ${{ steps.map.outputs.environment }}
  steps:
    - id: map
      env:
        # base_ref is the branch a PR targets; ref_name covers push and dispatch.
        TARGET_BRANCH: ${{ github.event_name == 'pull_request' && github.base_ref || github.ref_name }}
      run: |
        case "$TARGET_BRANCH" in
          dev)     environment=dev ;;
          staging) environment=staging ;;
          main)    environment=prod ;;
          *) echo "::error::No environment is mapped to '$TARGET_BRANCH'"; exit 1 ;;
        esac
        echo "environment=$environment" >> "$GITHUB_OUTPUT"
```

`terraform-apply.yml` then calls [terraform-apply-reusable.yml](../.github/workflows/terraform-apply-reusable.yml) **once**, with the resolved name:

```yaml
apply:
  needs: [resolve]
  uses: ./.github/workflows/terraform-apply-reusable.yml
  with:
    environment: ${{ needs.resolve.outputs.environment }}
  secrets: inherit
```

Note what this rules out: a merge into `dev` cannot touch staging or prod, because no job for them is ever created. Promotion is a separate, separately-reviewed PR — `dev` → `staging`, then `staging` → `main` — and each promotion PR gets a plan for the environment it is promoting *into*, since that is the branch it targets.

Applies are serialized per branch rather than globally:

```yaml
concurrency:
  group: terraform-apply-${{ github.ref_name }}
  cancel-in-progress: false
```

Each environment has its own state file and its own lock, so a dev apply has no reason to queue behind a prod apply. `cancel-in-progress: false` is deliberate — cancelling a running `terraform apply` is how you get a half-applied change and a stale lock.

The resolved `environment:` value is threaded through to three places, and this is the whole mechanism by which "deploy dev" differs from "deploy prod":

```yaml
environment:
  name: ${{ inputs.environment }}          # 1. the approval gate + scoped variables

defaults:
  run:
    working-directory: environments/${{ inputs.environment }}   # 2. which state file (Part 2)

- uses: aws-actions/configure-aws-credentials@v4
  with:
    role-to-assume: ${{ vars.AWS_ROLE_ARN }}                    # 3. which AWS role (Part 3)
```

### 1.4 How the prod approval notification works

`dev` and `staging` have no protection rules, so a merge into those branches dispatches their job immediately. A merge into `main` is different:

```
PR staging → main is merged
        │
        ▼
resolve maps `main` → prod; the apply job declares `environment: prod`
        │
        ▼
Actions evaluates the job's `environment: prod`
        │
        ├─ GitHub creates a *deployment* targeting the prod environment
        ├─ Deployment protection rules are evaluated
        │     └─ "Required reviewers" is configured → NOT satisfied
        │
        ▼
Job enters "Waiting" state. NO runner is assigned.
NO OIDC token is minted. NO AWS credential exists yet.
        │
        ├─ GitHub notifies the required reviewers
        │     (email, web/mobile notification, and Slack/Teams if the
        │      GitHub app is installed — this is GitHub's own notification
        │      system, nothing in this repo configures it)
        │
        ▼
Reviewer opens the run in the Actions tab → clicks "Approve and deploy"
        │
        ▼
Protection rule satisfied → job dispatched to a runner → Part 2 and Part 3 proceed
```

A reviewer can also **Reject**, which fails the job and ends the run.

One more safeguard sits behind the gate: GitHub Environments carry a **deployment branch rule**, set to the single branch that owns each environment (`dev` → `dev`, `staging` → `staging`, `prod` → `main`). A job triggered on the wrong branch cannot reach the environment at all, so it never gets the token described in Part 3. The DynamoDB lock (Part 2) is the last backstop; these checks stop a bad run long before it gets there.

---

## Part 2 — How the state file is picked, read and locked

### 2.1 Selection is by directory, not by configuration

Terraform's backend is resolved from `backend.tf` **in the working directory**. There are no workspaces, no `-backend-config` flags, no environment variables feeding the backend, and nothing interpolated — a Terraform backend block cannot contain variables, and this repo does not try to work around that.

So the state file is chosen by exactly one thing: which directory the job `cd`s into — and that comes from the environment the branch resolved to.

```yaml
defaults:
  run:
    working-directory: environments/${{ inputs.environment }}
```

| Branch | Resolved environment | Working directory | `backend.tf` key | Resulting S3 object |
|---|---|---|---|---|
| `dev` | `dev` | `environments/dev` | `dev/platform/terraform.tfstate` | `s3://zayment-terraform-state/dev/platform/terraform.tfstate` |
| `staging` | `staging` | `environments/staging` | `staging/platform/terraform.tfstate` | `s3://zayment-terraform-state/staging/platform/terraform.tfstate` |
| `main` | `prod` | `environments/prod` | `prod/platform/terraform.tfstate` | `s3://zayment-terraform-state/prod/platform/terraform.tfstate` |

Every branch carries all three `environments/` directories. The branch does not change *what code exists* — it changes *which directory the pipeline operates on*. That is why a module fix made on `dev` is already present, unapplied, on `staging` and `main` until it is promoted.

[environments/prod/backend.tf](../environments/prod/backend.tf):

```hcl
terraform {
  backend "s3" {
    bucket         = "zayment-terraform-state"
    key            = "prod/platform/terraform.tfstate"   # only this line differs per env
    region         = "ap-south-1"
    dynamodb_table = "zayment-tf-lock"
    encrypt        = true
  }
}
```

Same bucket, same lock table, isolated key paths. Because the key is a static string committed to Git, "which state file did that run touch?" is answerable by reading the diff — never by inspecting runtime state.

### 2.2 What `terraform init` actually does

```bash
terraform init -lock-timeout=10m
```

1. **Reads `backend.tf`** for bucket, key, region and lock table.
2. **Resolves providers** against `.terraform.lock.hcl`, which pins `hashicorp/aws 5.100.0` with checksums for both `linux_amd64` (the runner) and `darwin_arm64` (local machines). A provider whose hash does not match the lock file is rejected — the supply chain is pinned, not merely versioned.
3. **Authenticates to AWS** using the credentials already in the environment from the previous step (Part 3). Note the ordering: `configure-aws-credentials` runs *before* `init`, because init itself needs S3 access.
4. **Fetches the state object** — `GetObject` on the key above. The object is SSE-KMS encrypted, so this also requires `kms:Decrypt` on the state key; S3 transparently decrypts once KMS authorises.
5. **Does not lock yet.** `init` reads state; locking happens per operation.

### 2.3 Locking, on every plan and apply

Before `plan` or `apply` touches state, Terraform writes a lock item into DynamoDB:

| DynamoDB item | `LockID` value | Purpose |
|---|---|---|
| Lock | `zayment-terraform-state/prod/platform/terraform.tfstate` | Mutual exclusion. Written with a conditional put — if it already exists, the write fails |
| Digest | `zayment-terraform-state/prod/platform/terraform.tfstate-md5` | Checksum of the last-written state, so Terraform detects a truncated or clobbered upload |

The conditional `PutItem` is what makes this safe: two runners attempting it simultaneously means exactly one succeeds. The loser waits, retrying until `-lock-timeout` expires (5 minutes on plan, 10 on apply), then fails with `Error acquiring the state lock`.

Because each environment has its own `key`, each has its own `LockID`. **A prod apply and a dev apply never block each other** — the lock is per state file, not per table.

The full operation sequence:

```
terraform apply
   │
   ├─ PutItem   LockID = "<bucket>/<key>"     (conditional — fails if held)
   ├─ GetObject <key>                          → current state  ─┐
   ├─ refresh: read every tracked resource from the AWS APIs     │ diff
   ├─ compare desired config vs refreshed state ─────────────────┘
   ├─ AWS API calls: Create / Update / Delete
   ├─ PutObject <key>                          → new state (S3 keeps the old version)
   ├─ PutItem   LockID = "<key>-md5"           → new digest
   └─ DeleteItem LockID = "<bucket>/<key>"     → lock released
```

If the job is killed between the lock and the release — a cancelled run, a runner crash — the lock item survives and every later run fails to acquire it. That is the intended failure mode: it is safer to block than to run concurrently against unknown state. Clear it deliberately, after confirming nothing is actually running:

```bash
terraform force-unlock <lock-id>      # the ID is printed in the error message
```

### 2.4 Why plan and apply run in the same job

The apply job re-plans instead of consuming the PR's plan artifact:

```yaml
- name: terraform plan
  run: terraform plan -detailed-exitcode -out=tfplan

- name: terraform apply
  if: steps.plan.outputs.exitcode == '2'
  run: terraform apply -auto-approve tfplan
```

Both steps run in one job, against one lock, seconds apart. `apply` is handed the **exact plan file** just produced, so Terraform verifies state has not moved since the plan and refuses if it has. A plan generated hours earlier during code review is never applied — by then, reality may have changed.

`-detailed-exitcode` gives three outcomes: `0` = no changes (apply is skipped entirely), `2` = changes present, `1` = error.

### 2.5 State isolation is enforced by IAM, not just by directory

Directory-based selection prevents accidents. IAM prevents the rest. Each role's inline state policy ([modules/iam/main.tf](../modules/iam/main.tf)) is scoped by key prefix:

```hcl
state_key_prefixes = ["prod/*"]     # set per environment in bootstrap/main.tf
```

```json
{
  "Sid": "ReadWriteStateObjects",
  "Effect": "Allow",
  "Action": ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:GetObjectVersion"],
  "Resource": ["arn:aws:s3:::zayment-terraform-state/prod/*"]
}
```

So if a job ever ran `terraform init` in the wrong directory, it would not silently corrupt another environment — it would fail with `AccessDenied` on the first `GetObject`. Two independent mechanisms have to fail simultaneously for cross-environment damage to occur.

The bucket itself adds a third layer ([bootstrap/main.tf](../bootstrap/main.tf)): versioning on (any bad write is recoverable for 90 days), a bucket policy denying non-TLS requests and unencrypted uploads, public access blocked, and `prevent_destroy` on both bucket and lock table.

> **Forward note:** Terraform 1.10+ supports native S3 locking (`use_lockfile = true`), which makes the DynamoDB table optional. This repo pins 1.9.8 and uses DynamoDB. If you upgrade, migrate deliberately — running both mechanisms on one state file gives two independent locks and no real mutual exclusion.

---

## Part 3 — How the pipeline authenticates to AWS

**No AWS access keys exist anywhere in this system.** Not in GitHub secrets, not in the workflow files, not on the runner. Every credential is minted per job and expires with it.

### 3.1 The trust relationship, established once

[bootstrap/main.tf](../bootstrap/main.tf) registers GitHub as an OIDC identity provider in the AWS account:

```
Provider URL: https://token.actions.githubusercontent.com
Audience:     sts.amazonaws.com
```

This tells AWS: *"JWTs signed by GitHub's OIDC issuer are cryptographically verifiable identities."* It grants nothing by itself. Permission comes from a role's trust policy naming this provider.

### 3.2 Two roles per environment

| Role | Trusted `sub` claims | Extra `ref` pin | Attached permissions | Used by |
|---|---|---|---|---|
| `zayment-gha-terraform-<env>-plan` | `repo:<org>/<repo>:pull_request`<br>`repo:<org>/<repo>:ref:refs/heads/{dev,staging,main}` | none | `ReadOnlyAccess` + state access | terraform-plan.yml, terraform-drift.yml |
| `zayment-gha-terraform-<env>-apply` | `repo:<org>/<repo>:environment:<env>` | `refs/heads/<that env's branch>` | provisioning policy + state access | terraform-apply-reusable.yml |

The plan roles carry no `ref` pin on purpose: a `pull_request` token's `ref` claim is `refs/pull/<n>/merge`, so a branch pattern would never match. Their `sub` list includes the environment branches so the scheduled drift check — which runs on the default branch — can still assume them.

The role ARN reaches the workflow as a **variable**, not a secret — a role ARN is not sensitive, since possessing it grants nothing without a valid matching token:

- Plan roles: repository variables `AWS_PLAN_ROLE_ARN_DEV` / `_STAGING` / `_PROD`, selected by the `resolve` job from the target branch.
- Apply roles: an **environment-scoped** variable `AWS_ROLE_ARN` on each GitHub Environment. The same expression `${{ vars.AWS_ROLE_ARN }}` resolves to a different ARN depending on which environment the job declared.

### 3.3 The token exchange, call by call

```
Runner                     GitHub OIDC endpoint          AWS STS                    AWS service APIs
  │                                │                        │                              │
  │ permissions: id-token: write   │                        │                              │
  │ → runner receives              │                        │                              │
  │   ACTIONS_ID_TOKEN_REQUEST_URL │                        │                              │
  │   ACTIONS_ID_TOKEN_REQUEST_TOKEN                        │                              │
  │                                │                        │                              │
  ├─ GET ?audience=sts.amazonaws.com ──────────►│           │                              │
  │                                │                        │                              │
  │◄── JWT signed by GitHub ───────┤                        │                              │
  │    { iss, aud, sub, repository, ref,                     │                              │
  │      environment, run_id, job_workflow_ref, exp }        │                              │
  │                                │                        │                              │
  ├─ sts:AssumeRoleWithWebIdentity(role_arn, JWT) ─────────►│                              │
  │                                │                        ├─ fetch GitHub's JWKS         │
  │                                │                        ├─ verify signature + exp      │
  │                                │                        ├─ evaluate role trust policy: │
  │                                │                        │    aud StringEquals ✓        │
  │                                │                        │    sub StringLike   ✓        │
  │                                │                        │                              │
  │◄── AccessKeyId + SecretAccessKey + SessionToken ────────┤                              │
  │    (valid 1h — max_session_duration = 3600)             │                              │
  │                                │                        │                              │
  ├─ exported as AWS_* env vars; Terraform's provider and the S3/DynamoDB backend pick them up
  ├─ aws sts get-caller-identity ──────────────────────────────────────────────────────────►│
  ├─ terraform init / plan / apply ────────────────────────────────────────────────────────►│
  │                                                                                         │
  └─ job ends → credentials expire → nothing persists, nothing to rotate
```

In the workflow this is five lines:

```yaml
permissions:
  id-token: write        # without this, the runner cannot request a JWT at all
  contents: read

steps:
  - uses: aws-actions/configure-aws-credentials@v4
    with:
      role-to-assume: ${{ vars.AWS_ROLE_ARN }}
      aws-region: ap-south-1
      role-session-name: gha-apply-${{ inputs.environment }}-${{ github.run_id }}
```

`role-session-name` is not cosmetic: it lands in every CloudTrail event for the session, so an audit traces an AWS API call back to a specific workflow run ID.

### 3.4 What the trust policy actually checks

From [modules/iam/main.tf](../modules/iam/main.tf):

```json
{
  "Effect": "Allow",
  "Principal": { "Federated": "arn:aws:iam::<account-id>:oidc-provider/token.actions.githubusercontent.com" },
  "Action": "sts:AssumeRoleWithWebIdentity",
  "Condition": {
    "StringEquals": { "token.actions.githubusercontent.com:aud": "sts.amazonaws.com" },
    "StringLike":   { "token.actions.githubusercontent.com:sub": "repo:zayment-org/zayment-infra:environment:prod" }
  }
}
```

- **`aud`** must be `sts.amazonaws.com`. Without this condition the role would accept a token GitHub minted for some entirely different service.
- **`sub`** pins *which* workflow context may assume the role. GitHub computes this claim itself; a workflow cannot forge it.
- **`ref`** (apply roles only) pins *which branch* the run was triggered on. Both claims must match:

```json
"StringLike": {
  "token.actions.githubusercontent.com:sub": "repo:zayment-org/zayment-infra:environment:prod",
  "token.actions.githubusercontent.com:ref": "refs/heads/main"
}
```

With one environment per branch, this closes the gap that `sub` alone leaves open. If someone added `environment: prod` to a job running on the `dev` branch, GitHub would mint the environment claim once approved — but the `ref` claim would read `refs/heads/dev`, and STS would refuse. Branch and environment have to agree.

The module also validates the input, so a debugging shortcut cannot silently open the role to the entire internet:

```hcl
validation {
  condition = alltrue([
    for s in var.allowed_subjects : startswith(s, "repo:") && !strcontains(s, "repo:*")
  ])
  error_message = "...must not wildcard the repository - that would let any repo assume this role."
}
```

### 3.5 Why the prod gate is enforced by AWS, not just GitHub

This is the part that makes the approval real rather than decorative.

GitHub includes `environment:prod` in the `sub` claim **only** for a job that declares `environment: prod` — and such a job is not dispatched to a runner until the environment's protection rules pass. So the ordering is:

```
merge into main  →  resolve maps main → prod  →  approval granted  →  job dispatched
                 →  JWT minted with sub=…:environment:prod, ref=refs/heads/main
                 →  STS accepts
```

With no approval, no runner starts, no token is minted, and the apply role's trust policy has nothing to match. Someone who can edit workflow files still cannot obtain apply credentials, because the constraint lives in an AWS trust policy that GitHub cannot influence.

Three independent things must line up for a prod apply: the push is on `main`, the environment's deployment branch rule permits `main`, and a reviewer approves. Any one of them failing stops it.

The plan role is the mirror image: trusted from `pull_request`, holding only `ReadOnlyAccess`. A pull request that rewrites `terraform-plan.yml` to run `terraform apply` gets `AccessDenied` from AWS on the first mutating call.

### 3.6 What the credentials are allowed to do

The apply role carries `zayment-terraform-provisioning` — broad at the service level, and explicitly fenced where it matters:

| Allowed | Denied outright |
|---|---|
| `ec2:*`, `rds:*`, `elasticloadbalancing:*`, `autoscaling:*` | `iam:CreateUser`, `iam:CreateAccessKey`, `iam:CreateLoginProfile` |
| `cloudwatch:*`, `logs:*`, `sns:*`, KMS management | Creating or modifying OIDC/SAML providers — the trust chain is out of reach |
| Service roles and instance profiles, `iam:PassRole` | Any action on `zayment-gha-terraform-*` roles — it cannot edit itself |
| Scoped state access (`<env>/*`, the lock table, the state KMS key) | Deleting the state bucket, its policy, its versioning, or the lock table |

An explicit `Deny` beats any `Allow`, including a future one. Even if someone attaches `AdministratorAccess` to this role later, these paths stay closed.

### 3.7 The final guard: right credentials, wrong account

Authentication succeeding does not prove the credentials belong to the intended account. Two checks close that gap:

```yaml
- name: Confirm target account
  run: aws sts get-caller-identity     # recorded in the job log
```

```hcl
provider "aws" {
  allowed_account_ids = length(var.allowed_account_ids) > 0 ? var.allowed_account_ids : null
}
```

Set `allowed_account_ids` in each `terraform.tfvars` and Terraform refuses to run against any other account — so a misconfigured role ARN fails before it creates anything, rather than provisioning prod infrastructure into the dev account.

### 3.8 Application secrets are not part of this flow

The pipeline's credentials provision infrastructure; they are not how the application authenticates to its database. The RDS master password is generated by AWS, stored in Secrets Manager and rotated there (`manage_master_user_password = true`). It never enters Terraform state, the workflow logs, or Git. Terraform outputs only the secret's ARN; the application resolves it at runtime through its instance role.

---

## Appendix — End-to-end trace of one prod change

A change starts on `dev` and is promoted forward. The same commit is planned three times — once per environment, as it targets each branch.

| # | Where | What happens |
|---|---|---|
| 1 | Laptop | Branch off `dev`, edit `modules/ec2` and all three `terraform.tfvars`, push, open a PR **into `dev`** |
| 2 | GitHub | `pull_request` event, base branch `dev` → `resolve` maps it to **dev** |
| 3 | Runner | Assumes `...-dev-plan` via OIDC (`sub=repo:…:pull_request`), read-only |
| 4 | Runner | `init` in `environments/dev` → backend key `dev/platform/terraform.tfstate` |
| 5 | AWS | Lock acquired, state read (KMS-decrypted), resources refreshed, lock released |
| 6 | GitHub | Plan posted as a sticky PR comment stating "merging into `dev` applies to **dev**"; destroys listed; tfsec/checkov uploaded |
| 7 | Human | Reviewer reads the diff *and* the plan, approves; merge into `dev` |
| 8 | GitHub | `push` on `refs/heads/dev` → `resolve` → apply job with `environment: dev`, no protection rules |
| 9 | AWS | dev applies: plan, then `apply tfplan` under one lock; new state written to S3 |
| 10 | Human | **Promotion:** open PR `dev` → `staging`. Pipeline now plans **staging**, because that is the target branch |
| 11 | AWS | Review, merge, staging applies — same mechanics, its own state key and lock |
| 12 | Human | **Promotion:** open PR `staging` → `main`. Pipeline plans **prod**. `CODEOWNERS` requires an infra lead for `environments/prod/` |
| 13 | GitHub | Merge → `push` on `refs/heads/main` → apply job declares `environment: prod` → **Waiting**. No runner, no token, no credential. Reviewers notified |
| 14 | Human | Approver clicks "Approve and deploy" in the Actions tab |
| 15 | GitHub | Deployment branch rule (`main`) satisfied → JWT minted with `sub=…:environment:prod`, `ref=refs/heads/main` |
| 16 | AWS STS | Signature, `sub` and `ref` validated against the trust policy → 1-hour credentials for `...-prod-apply` |
| 17 | Runner | `get-caller-identity` logged → `init` → `plan -out=tfplan` → `apply tfplan`, same lock throughout |
| 18 | AWS | Resources changed; new state written to S3 (previous version retained); digest updated; lock released |
| 19 | GitHub | Outputs written to the job summary; Slack notified with actor, environment and result |
| 20 | Runner | Job ends; credentials expire. Nothing to rotate, nothing left behind |
| 21 | GitHub | Next weekday 02:30 UTC, the drift check plans all three environments from their own branches and reports promotion lag as zero |

## Appendix — Failure modes and what they mean

| Error | Cause | Fix |
|---|---|---|
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | The token's `sub` or `ref` does not match the role's trust policy — a wrong `github_repository` in `bootstrap/terraform.tfvars`, an apply job missing its `environment:` declaration, or a branch/environment mismatch | Compare the run's OIDC claims against `allowed_subjects` and `allowed_refs` |
| `No environment is mapped to '<branch>'` | The `resolve` job ran on a branch outside dev/staging/main | Target one of the three environment branches, or extend the mapping in **both** workflows and `environment_branches` in bootstrap |
| Workflow never triggers on a PR | The PR targets a branch not listed in `on.pull_request.branches`, or touches no path in the paths filter | Check the base branch and the changed paths |
| Prod applied but the change is missing from `dev` | A hotfix went straight to `main` and was never back-merged | Merge `main` into `staging` and `dev`; the promotion lag job flags this |
| `Credentials could not be loaded` | `permissions: id-token: write` missing from the workflow or job | Add it; without it no JWT can be requested |
| `AccessDenied` on `s3:GetObject` during `init` | Role's `state_key_prefixes` does not cover this environment's key, or `kms:Decrypt` is missing on the state key | Check the role's `terraform-remote-state` inline policy |
| `Error acquiring the state lock` | Another run holds it, or a previous run was killed mid-operation | Wait; if genuinely stale, `terraform force-unlock <id>` |
| `Error: Provider checksum mismatch` | `.terraform.lock.hcl` lacks a hash for the runner's platform | `terraform providers lock -platform=linux_amd64 -platform=darwin_arm64` |
| Apply fails with an account-ID error | `allowed_account_ids` does not include the account the role lives in | Confirm the role ARN on the environment points at the intended account |
| Job stuck in "Waiting" forever | No required reviewer is available, or reviewers were never configured on the environment | Check Settings → Environments → prod |
| `Branch "<name>" is not allowed to deploy to <env>` | The environment's deployment branch rule does not include the branch that triggered the run | Settings → Environments → *env* → Deployment branches; it must match the branch that owns the environment |
