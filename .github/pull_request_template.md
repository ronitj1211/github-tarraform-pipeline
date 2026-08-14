## What changes

<!-- One or two lines: what infrastructure changes and why. -->

## Target branch

The branch this PR targets decides what gets applied on merge:

- [ ] `dev` — applies **environments/dev**
- [ ] `staging` — promotion, applies **environments/staging**
- [ ] `main` — promotion, applies **environments/prod** (manual approval required)

## Reviewer checklist

- [ ] Plan output in the PR comment reviewed — it names the environment this merge will apply to
- [ ] No unexpected `destroy` or `replace` in the plan (the plan comment calls these out explicitly)
- [ ] Cost impact understood (new NAT gateways, instance sizes, storage, Multi-AZ)
- [ ] Security scan findings (tfsec / checkov) resolved or consciously accepted
- [ ] Change is reversible, or a rollback path is written down below

## Rollback plan

<!-- How do we get back if this goes wrong? -->
