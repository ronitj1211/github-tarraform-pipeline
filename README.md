# zayment-infra — Infrastructure Deployment Documentation

## 1. What is this?

This is the **Infrastructure as Code (IaC) repository** for the Zayment platform. It contains all Terraform code that provisions and manages AWS infrastructure — VPC, EC2, RDS, IAM, KMS — across three environments (`dev`, `staging`, `prod`).

Infrastructure changes are **never applied manually** from a developer's laptop. Every change goes through:

- A **Git-based PR workflow** with **one long-lived branch per environment** — the branch a PR targets decides which environment is planned, and merging into it applies that environment
- A **GitHub Actions CI/CD pipeline** that runs `terraform plan` and `terraform apply`
- A **remote state backend** (S3 + DynamoDB) so state is centralized, locked, encrypted and versioned

Every infra change is reviewed, planned, approved and auditable before it touches real AWS resources.

### Branch → environment mapping

| Branch | Environment | On PR into it | On merge into it |
|---|---|---|---|
| `dev` | `environments/dev` | plans dev | applies dev |
| `staging` | `environments/staging` | plans staging | applies staging |
| `main` | `environments/prod` | plans prod | applies prod, **after manual approval** |

Changes travel **forward only**: `feature/*` → `dev` → `staging` → `main`. Promotion is a PR between environment branches, which means the next environment's plan is reviewed before it is applied there. `main` remains the branch that reflects production reality.

All three `environments/` directories exist on every branch. A branch does not carry only its own config — it carries the whole repo, and the workflow selects the one directory matching that branch. That is what keeps module code from diverging between environments, and makes promotion an ordinary merge rather than a cherry-pick.

### Repository structure

```
.
├── .github/
│   ├── workflows/
│   │   ├── terraform-plan.yml            # PR: fmt, validate, security scan, plan the target env → PR comment
│   │   ├── terraform-apply.yml           # push to dev/staging/main: apply the matching env
│   │   ├── terraform-apply-reusable.yml  # the per-environment apply job
│   │   └── terraform-drift.yml           # scheduled: does AWS still match each env branch? + promotion lag
│   ├── CODEOWNERS
│   └── pull_request_template.md
├── bootstrap/                # one-time: state bucket, lock table, OIDC provider, CI roles
├── modules/
│   ├── vpc/                  # VPC, public + private subnets, NAT, endpoints, flow logs
│   ├── ec2/                  # Ubuntu 24.04 instance, SG, instance profile, alarms
│   ├── rds/                  # PostgreSQL, subnet group, SG, parameter group, alarms
│   ├── kms/                  # customer managed keys with least-privilege key policies
│   └── iam/                  # GitHub OIDC role with a repo/branch/environment-scoped trust policy
├── environments/
│   ├── dev/                  # main.tf, backend.tf, providers.tf, variables.tf, terraform.tfvars
│   ├── staging/
│   └── prod/
├── docs/
│   └── connection-flow.md    # push → notification → state selection → AWS auth, traced end to end
├── Makefile
├── .tflint.hcl
└── .gitignore
```

`environments/*/main.tf` is **byte-for-byte identical** across the three environments. Everything that differs between dev and prod lives in `terraform.tfvars`. That is what makes staging a real rehearsal for prod rather than a different system that happens to share a name.

### What gets built in each environment

| Layer | Resource |
|---|---|
| Network | VPC, public + private subnets across 2–3 AZs, IGW, NAT gateway(s), per-AZ private route tables, S3 gateway endpoint, VPC flow logs |
| Compute | One `t3.micro` EC2 instance on **Ubuntu 24.04 LTS (Noble)** in a **private** subnet, IMDSv2 enforced, encrypted gp3 root volume, SSM-managed |
| Database | PostgreSQL 16 on `db.t3.micro` in the **private** subnets, encrypted with a CMK, TLS forced, automated backups |
| Security | Per-environment KMS keys, locked-down default SG, no SSH keys, no public database |
| Observability | CloudWatch log groups, EC2 + RDS alarms, SNS alert topic, flow logs |

The public subnets carry the internet gateway route and the NAT gateways; nothing with data on it is placed there. The EC2 instance and the database both sit in private subnets, and the database's security group accepts traffic **only** from the EC2 instance's security group — not from a CIDR range.

There is no SSH. The instance is reached with:

```bash
aws ssm start-session --target <instance-id> --region ap-south-1
# or: make ssh ENV=prod
```

## 2. Flow — how a change reflects on infra

```
Developer branches off dev → edits .tf files → opens PR into dev
        │
        ▼
GitHub Actions: fmt + validate (all layers), tfsec/checkov,
                terraform plan for DEV only  ← the branch decides
        │       (read-only PLAN role — cannot mutate anything)
        ▼
Plan posted as a PR comment, destroys called out explicitly
        │
        ▼
Peer review + CODEOWNERS approval → merge into dev
        │
        ▼
terraform apply (dev) → automatic
        │
        ▼
PROMOTE: open PR  dev → staging
        │            └─ pipeline plans STAGING, reviewed, merged
        ▼
terraform apply (staging) → automatic
        │
        ▼
PROMOTE: open PR  staging → main
        │            └─ pipeline plans PROD, reviewed, merged
        ▼
terraform apply (prod) → WAITS for manual approval (GitHub Environment gate)
        │
        ▼
Approver clicks "Approve" in the Actions tab
        │
        ▼
Apply runs → AWS resources created/updated → state written back to S3
        │
        ▼
Slack notification with actor, environment and result
```

### Step by step

1. **Developer raises a change** — branch off `dev`, edit Terraform, push, open a PR **into `dev`**.
2. **PR pipeline runs** (`terraform-plan.yml`):
   - A `resolve` job maps the PR's target branch to an environment (`dev` → dev, `staging` → staging, `main` → prod) and fails loudly if the branch has no mapping
   - `terraform fmt -check` and `terraform validate` across **every** module and environment — a module edit made on `dev` will eventually reach prod, so it has to compile everywhere
   - `tfsec` and `checkov` scan for misconfigurations; findings are uploaded as SARIF and show up in the PR's Security tab
   - `terraform plan` for **the target environment only**, posted as a **sticky PR comment** (updated in place on every push, not appended) that states which environment the merge will apply to
   - Any resource being **destroyed or replaced** is listed at the top of the comment and raised as a workflow warning
   - This stage is **read-only** — it assumes that environment's plan role holding `ReadOnlyAccess`, so it cannot change infrastructure even if the workflow file itself is edited in the PR
3. **Review and approval** — a reviewer reads the code diff *and* the plan output, checks for unexpected destroys and cost impact, and approves. `CODEOWNERS` requires infra leads on `environments/prod/`, `bootstrap/` and `.github/workflows/`.
4. **Merge into `dev`** — triggers `terraform-apply.yml`, which resolves `dev` → `environments/dev` and applies it. Nothing else is touched.
5. **Promote to staging** — open a PR from `dev` into `staging`. The same pipeline now plans **staging**, because that is the target branch. Review, merge, and staging applies.
6. **Promote to prod** — open a PR from `staging` into `main`. The pipeline plans **prod**. On merge, the apply job declares `environment: prod`, so it pauses until a required reviewer approves.
7. **Resources provisioned** — Terraform calls AWS, then writes updated state to S3 and releases the lock.
8. **Notification** — success or failure goes to Slack with the actor and environment.

Because each environment has its own state file and its own lock, applies are serialized **per branch** (`concurrency: terraform-apply-${{ github.ref_name }}`) rather than globally — a dev apply has no reason to queue behind a prod apply.

### The failure mode this model has, and how it is handled

Branch-per-environment trades one risk for another: environments can silently **diverge**. A change merged into `dev` and never promoted leaves `staging` and `main` behind, and a hotfix committed straight to `main` never gets back down to `dev`, so the next promotion tries to undo it.

Two guardrails address this:

- The scheduled **drift check** plans each environment *from its own branch*, so an unapplied or unpromoted change surfaces as a real diff rather than staying invisible.
- The **promotion lag** job in the same workflow reports how many commits `dev` is ahead of `staging`, and `staging` ahead of `main`, and raises a warning when either is non-zero.

The discipline that keeps it working: land every change on `dev` first and promote forward. If a production hotfix must go straight to `main`, immediately back-merge `main` into `staging` and `dev`.

Apply always **re-plans against fresh state and applies that exact plan file** in the same job, holding the same lock. A stale plan from the PR is never applied.

> For the mechanics underneath this diagram — how GitHub emits the event, how the state file is selected and locked, and how the OIDC token becomes AWS credentials — see **[docs/connection-flow.md](docs/connection-flow.md)**.

## 3. Managing different environments

| Layer | How isolation is achieved |
|---|---|
| **Branch** | One long-lived branch owns each environment (`dev`, `staging`, `main`); a push to one can only apply that one |
| **Directory** | `environments/<env>/` with its own `main.tf`, `backend.tf`, `terraform.tfvars` |
| **State file** | Separate S3 key per environment — a dev apply can never touch prod state |
| **IAM role** | Separate plan and apply roles per environment, each scoped to its own state prefix and pinned to its own branch |
| **AWS account** | Ideally one account per environment. `allowed_account_ids` in `terraform.tfvars` makes Terraform refuse to apply into the wrong one |
| **Variables** | Environment-specific `terraform.tfvars` — sizing, retention, CIDRs, protection flags |
| **Approval gate** | `prod` requires manual approval via GitHub Environments; `dev`/`staging` apply automatically |
| **Modules** | Shared and reused — environments differ in the values passed in, never in the underlying logic |

What actually differs:

| Setting | dev | staging | prod |
|---|---|---|---|
| VPC CIDR | `10.10.0.0/16` | `10.20.0.0/16` | `10.30.0.0/16` |
| AZs | 2 | 2 | 3 |
| NAT gateways | 1 (shared) | per AZ | per AZ |
| SSM interface endpoints | off | off | on |
| Flow log retention | 14 days | 30 days | 90 days |
| RDS Multi-AZ | no | yes | yes |
| Backup retention | 1 day | 7 days | 30 days |
| Deletion protection | off | on | on |
| Final snapshot | skipped | taken | taken |
| Termination protection | off | off | on |

`dev` is deliberately cheap and destroyable. `staging` matches prod's shape — Multi-AZ, NAT per AZ — so failover behaviour is exercised before prod ever sees it.

## 4. How we manage the state file

- **Backend:** Amazon S3 holds the `.tfstate`
- **Locking:** a DynamoDB table prevents two people or pipelines applying at once
- **Encryption:** SSE-KMS with a dedicated customer managed key, plus a bucket policy that **denies** any unencrypted upload and any request over plain HTTP
- **Versioning:** enabled, so a corrupted state can be rolled back to a previous version; superseded versions expire after 90 days
- **One state file per environment**, via a unique `key` path
- The bucket and lock table carry `prevent_destroy` — Terraform will refuse to delete the thing that records everything else

### Backend configuration (per environment)

```hcl
# environments/prod/backend.tf
terraform {
  backend "s3" {
    bucket         = "zayment-terraform-state"
    key            = "prod/platform/terraform.tfstate"
    region         = "ap-south-1"
    dynamodb_table = "zayment-tf-lock"
    encrypt        = true
  }
}
```

```hcl
# environments/dev/backend.tf
terraform {
  backend "s3" {
    bucket         = "zayment-terraform-state"
    key            = "dev/platform/terraform.tfstate"
    region         = "ap-south-1"
    dynamodb_table = "zayment-tf-lock"
    encrypt        = true
  }
}
```

Only the `key` changes — same bucket, same lock table, isolated paths. Each environment's IAM role is scoped to `<env>/*` in the bucket, so the isolation is enforced by IAM and not only by convention.

## 5. How we pull the state file from S3

Terraform handles this automatically during `terraform init`:

```bash
cd environments/prod
terraform init
```

**What happens under the hood:**

1. Terraform reads `backend.tf` for the bucket, key and lock table.
2. It authenticates to AWS — via the OIDC role in CI, or your local credentials for a read-only debug run.
3. It fetches `s3://zayment-terraform-state/prod/platform/terraform.tfstate`.
4. Before any plan or apply it writes a lock item into `zayment-tf-lock`, so no other process can operate on that state.
5. `plan`/`apply` read and write against this state.
6. On completion the updated state is pushed back to S3 and the lock is released.

### Manually inspecting state (debug/audit only)

```bash
terraform state list                                   # what is tracked
terraform state show module.app_server.aws_instance.this
terraform state pull > state-backup.json               # rarely needed
```

> Manual `state pull`/`push` should be avoided outside incident response — a hand-edited state file causes drift or corruption that the pipeline cannot see. Pipeline-driven `plan`/`apply` is the source of truth. If a lock is stuck after a cancelled run, `terraform force-unlock <lock-id>` releases it — confirm no apply is actually running first.

## 6. Key management — how the pipeline connects to AWS

We do **not** use long-lived AWS access keys stored as GitHub secrets. Static keys do not expire, can leak, and need manual rotation.

The pipeline authenticates with **OpenID Connect (OIDC) federation** — GitHub Actions requests short-lived credentials from AWS STS for each run.

| Static access keys | OIDC (used here) |
|---|---|
| Long-lived, manually rotated | Valid only for the job run |
| Stored as a secret — can leak | Nothing sensitive stored in GitHub at all |
| Usable from anywhere | Scoped to this repo, branch and environment |
| No built-in expiry | Auto-expires when the workflow ends |

### How it is set up

**1. Identity provider in AWS IAM** (`bootstrap/main.tf`)

```
Provider URL: https://token.actions.githubusercontent.com
Audience:     sts.amazonaws.com
```

**2. Two roles per environment, split by capability**

| Role | Trusted subject | Permissions |
|---|---|---|
| `zayment-gha-terraform-<env>-plan` | `repo:<org>/<repo>:pull_request`, `…:ref:refs/heads/{dev,staging,main}` | `ReadOnlyAccess` + state access |
| `zayment-gha-terraform-<env>-apply` | `repo:<org>/<repo>:environment:<env>` **and** `ref` = that environment's branch | provisioning policy + state access |

This split is what makes plan-on-PR safe. A pull request — including one from a fork-authored branch — can only ever obtain the read-only role. The apply role's trust policy demands an `environment:<env>` subject, and GitHub only puts that claim in the token **after** the environment's protection rules have passed. The prod approval gate is therefore enforced by AWS's trust policy, not merely by GitHub's UI.

Each apply role additionally pins the token's `ref` claim to its own branch, so the prod role is only assumable from a job triggered on `main`, the staging role only from `staging`, and so on. Branch and environment have to agree, in AWS, before an apply can happen.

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

The `modules/iam` module rejects any subject that does not start with `repo:<org>/<repo>`, so a wildcard that would let *any* repository assume the role cannot be introduced by accident.

**3. Permissions policy — least privilege, with guardrails**

The provisioning policy grants what Terraform needs (EC2, RDS, KMS, CloudWatch, service roles) and never `AdministratorAccess`. On top of that it carries explicit `Deny` statements the pipeline cannot escape:

- cannot create IAM users, access keys or login profiles
- cannot create or modify OIDC/SAML providers — the trust chain is out of reach
- cannot modify its own `zayment-gha-terraform-*` roles — no privilege escalation
- cannot delete the state bucket, its policy, its versioning, or the lock table

**4. The workflow requests the token**

```yaml
permissions:
  id-token: write
  contents: read

steps:
  - uses: aws-actions/configure-aws-credentials@v4
    with:
      role-to-assume: ${{ vars.AWS_ROLE_ARN }}
      aws-region: ap-south-1
```

1. GitHub issues a short-lived JWT for the job, signed by its OIDC provider.
2. `configure-aws-credentials` calls STS `AssumeRoleWithWebIdentity` with that token.
3. AWS validates `aud` and `sub` against the trust policy and returns temporary credentials.
4. Terraform uses them for `init`/`plan`/`apply`.
5. They expire when the job ends. Nothing persists, nothing to rotate.

### Application secrets

The database master password is never in Terraform, in state, or in Git. RDS generates it, stores it in Secrets Manager (`manage_master_user_password = true`) and rotates it there. The application reads it at runtime; Terraform only ever outputs the secret's ARN.

```bash
make db-password ENV=prod   # reads it from Secrets Manager on demand
```

## 7. First-time setup

The bootstrap layer creates the things the pipeline itself depends on, so it is applied once, by a human, with elevated credentials.

```bash
cd bootstrap
# set github_repository (and the bucket name, which must be globally unique)
vim terraform.tfvars

terraform init          # local state - the backend does not exist yet
terraform plan
terraform apply

terraform output next_steps
```

Then create the environment branches — `main` already exists and owns prod:

```bash
git switch -c staging main && git push -u origin staging
git switch -c dev staging     && git push -u origin dev
git switch dev                # day-to-day work starts here
```

Then, in GitHub:

1. **Settings → Secrets and variables → Actions → Variables** (repository scope):
   `AWS_PLAN_ROLE_ARN_DEV`, `AWS_PLAN_ROLE_ARN_STAGING`, `AWS_PLAN_ROLE_ARN_PROD` — from the `plan_role_arns` output.
2. **Settings → Environments** → create `dev`, `staging`, `prod`. On each, add an environment variable `AWS_ROLE_ARN` from the `apply_role_arns` output.
3. On the **prod** environment, add **required reviewers**. This is the manual gate.
4. On each environment, set **Deployment branches and tags** to the single branch that owns it: `dev` → `dev`, `staging` → `staging`, `prod` → `main`. The apply roles are pinned to the same branches in their AWS trust policies, so both sides have to agree.
5. Optionally add the `SLACK_WEBHOOK_URL` secret.
6. Uncomment the S3 backend block in `bootstrap/versions.tf` and run `terraform init -migrate-state`, so even the bootstrap layer stops using local state.
7. Protect **all three** branches (`dev`, `staging`, `main`): require a PR, require the `terraform-plan` checks to pass, and disallow direct pushes. A direct push to `main` would apply to production without any plan having been reviewed.

After the first environment apply, copy the `app_ami_id` output into `ami_id` in `environments/prod/terraform.tfvars`. Until it is pinned, prod tracks whatever Ubuntu 24.04 image Canonical published most recently.

## 8. Local development

```bash
make help                 # list targets
make fmt                  # format
make validate             # validate every module and environment (no AWS needed)
make plan ENV=staging     # read-only plan against real state
make ssh ENV=prod         # Session Manager shell on the app instance
make security             # tfsec + checkov, same as CI
```

`make apply` exists for break-glass use only. Routine changes go through a PR — otherwise the environment branch stops being the truth about what exists, and the next pipeline plan will try to undo whatever was done by hand.

## 9. Key principles recap

- Each environment branch always reflects the real, applied state of that environment — and a scheduled drift check proves it every weekday
- The branch a PR targets decides which environment is planned; merging it applies that environment and nothing else
- Changes move forward only: `dev` → `staging` → `main`, so nothing reaches prod that staging has not already run
- No local `terraform apply` — everything goes through the pipeline
- The plan is visible before the apply, with destroys called out — no surprises
- Prod changes require human approval, enforced in the IAM trust policy rather than only in the UI
- CI holds no long-lived credentials; the pipeline cannot escalate its own privileges
- State is centralized, locked, encrypted and versioned — never local, never in Git
- Environments are isolated by branch, directory, state key, IAM role and (ideally) AWS account
- Nothing with data on it lives in a public subnet; there is no SSH and no public database
