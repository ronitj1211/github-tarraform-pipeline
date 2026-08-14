SHELL := /bin/bash

# Local helpers. These mirror what CI does, so you can catch problems before
# opening a PR. Applies still belong to the pipeline - `make apply` is here for
# break-glass use with a human at the keyboard, not for routine changes.

ENV ?= dev
ENV_DIR := environments/$(ENV)
LAYERS := $(wildcard modules/*/) $(wildcard environments/*/) bootstrap/

.DEFAULT_GOAL := help

.PHONY: help
help: ## Show this help
	@grep -hE '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'
	@echo
	@echo "  Target an environment with ENV=dev|staging|prod (default: dev)"

.PHONY: fmt
fmt: ## Format all Terraform files
	terraform fmt -recursive

.PHONY: fmt-check
fmt-check: ## Fail if anything is unformatted (what CI runs)
	terraform fmt -check -recursive -diff

.PHONY: validate
validate: ## Validate every module and environment without touching AWS
	@set -euo pipefail; \
	for dir in $(LAYERS); do \
		echo "--- $$dir"; \
		terraform -chdir=$$dir init -backend=false -input=false > /dev/null; \
		terraform -chdir=$$dir validate; \
	done

.PHONY: init
init: ## terraform init for ENV
	terraform -chdir=$(ENV_DIR) init -lock-timeout=5m

.PHONY: plan
plan: ## terraform plan for ENV (read-only, safe to run anytime)
	terraform -chdir=$(ENV_DIR) plan -lock-timeout=5m

.PHONY: apply
apply: ## Break-glass apply for ENV. Routine changes go through the pipeline.
	@echo "Applies belong in CI. Continuing only because you asked explicitly."
	terraform -chdir=$(ENV_DIR) apply -lock-timeout=10m

.PHONY: output
output: ## Show outputs for ENV
	terraform -chdir=$(ENV_DIR) output

.PHONY: state-list
state-list: ## List resources tracked in ENV state
	terraform -chdir=$(ENV_DIR) state list

.PHONY: ssh
ssh: ## Open a Session Manager shell on the ENV app instance (no SSH keys involved)
	@$$(terraform -chdir=$(ENV_DIR) output -raw session_manager_command)

.PHONY: db-password
db-password: ## Print the ENV database master password from Secrets Manager
	@aws secretsmanager get-secret-value \
		--secret-id $$(terraform -chdir=$(ENV_DIR) output -raw db_master_user_secret_arn) \
		--query SecretString --output text | jq -r .password

.PHONY: security
security: ## Run tfsec and checkov locally (same tools as CI)
	tfsec .
	checkov -d . --framework terraform --quiet

.PHONY: clean
clean: ## Remove local .terraform directories and plan files
	find . -type d -name .terraform -prune -exec rm -rf {} +
	find . -type f \( -name 'tfplan' -o -name 'plan.txt' -o -name 'plan.json' \) -delete
