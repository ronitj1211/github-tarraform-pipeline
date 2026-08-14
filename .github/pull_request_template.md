## What changes

<!-- One or two lines: what infrastructure changes and why. -->

## Environments affected

- [ ] dev
- [ ] staging
- [ ] prod

## Reviewer checklist

- [ ] Plan output in the PR comments reviewed for **every** affected environment
- [ ] No unexpected `destroy` or `replace` in the plan (the plan comment calls these out explicitly)
- [ ] Cost impact understood (new NAT gateways, instance sizes, storage, Multi-AZ)
- [ ] Security scan findings (tfsec / checkov) resolved or consciously accepted
- [ ] Change is reversible, or a rollback path is written down below

## Rollback plan

<!-- How do we get back if this goes wrong? -->
