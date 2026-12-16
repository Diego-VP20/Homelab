# Day-to-day commands. Secrets are loaded by scripts/with-secrets.
RUN   := bash $(CURDIR)/scripts/with-secrets
STACK ?= base
TOFU  := $(RUN) tofu -chdir=tofu/stacks/$(STACK)

.PHONY: init plan apply check deploy lint

init:    ## download providers for STACK
	$(TOFU) init

plan:    ## show what OpenTofu would change in STACK (default: base)
	$(TOFU) plan

apply:   ## apply STACK (commit tofu/stacks/$(STACK)/terraform.tfstate after)
	$(TOFU) apply

check:   ## dry-run Ansible against the host and VMs
	cd ansible && $(RUN) ansible-playbook site.yml --check --diff

deploy:  ## configure the host and VMs
	cd ansible && $(RUN) ansible-playbook site.yml

lint:    ## offline checks (also run in CI)
	mise exec -- tofu fmt -check -recursive tofu
	for s in tofu/stacks/*/; do [ "$$s" = tofu/stacks/_common/ ] && continue; \
	  mise exec -- tofu -chdir=$$s init -backend=false -input=false >/dev/null && \
	  mise exec -- tofu -chdir=$$s validate -no-color || exit 1; done
	cd ansible && mise exec -- ansible-playbook site.yml --syntax-check
