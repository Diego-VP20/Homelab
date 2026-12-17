# Day-to-day commands. Secrets are loaded by scripts/with-secrets.
RUN   := bash $(CURDIR)/scripts/with-secrets
STACK ?= base
TOFU  := $(RUN) tofu -chdir=tofu/stacks/$(STACK)

# Shared SSH connection to the bastion (docs/bastion.md). Ansible reaches every Debian VM
# through it, so the TOTP code is typed once per hour, here, not inside Ansible.
# ServerAliveInterval: a connection cut by a firewall reload fails within ~45 s instead of
# leaving a master that looks alive and hangs every jump.
BASTION := ssh -o ControlMaster=auto -o ControlPersist=1h -o StrictHostKeyChecking=accept-new \
    -o ServerAliveInterval=15 -o IdentitiesOnly=yes -i ~/.ssh/id_ed25519 \
    -o ControlPath=~/.ssh/homelab-bastion.sock admin@10.10.10.13

.PHONY: init plan apply deps bastion check deploy lint

init:    ## download providers for STACK
	$(TOFU) init

plan:    ## show what OpenTofu would change in STACK (default: base)
	$(TOFU) plan

apply:   ## apply STACK (commit tofu/stacks/$(STACK)/terraform.tfstate after)
	$(TOFU) apply

deps:    ## Ansible collections (Windows hosts)
	cd ansible && mise exec -- ansible-galaxy collection install -r requirements.yml >/dev/null

bastion: ## open the shared bastion connection (asks for the TOTP code at most once an hour)
	@$(BASTION) -O check 2>/dev/null || $(BASTION) -fN || \
	  echo "Bastion not reachable: the Debian VMs will fail, the host and firewall still run."

check: deps bastion ## dry-run Ansible against the host and VMs
	cd ansible && $(RUN) ansible-playbook site.yml --check --diff

deploy: deps bastion ## configure the host and VMs
	cd ansible && $(RUN) ansible-playbook site.yml

lint: deps ## offline checks (also run in CI)
	mise exec -- tofu fmt -check -recursive tofu
	for s in tofu/stacks/*/; do [ "$$s" = tofu/stacks/_common/ ] && continue; \
	  mise exec -- tofu -chdir=$$s init -backend=false -input=false >/dev/null && \
	  mise exec -- tofu -chdir=$$s validate -no-color || exit 1; done
	cd ansible && mise exec -- ansible-playbook site.yml --syntax-check
