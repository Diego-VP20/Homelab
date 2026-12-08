# Day-to-day commands. Secrets are loaded by scripts/with-secrets.
RUN := bash $(CURDIR)/scripts/with-secrets

.PHONY: init plan apply check deploy lint

init:    ## download providers
	$(RUN) tofu -chdir=tofu init

plan:    ## show what OpenTofu would change
	$(RUN) tofu -chdir=tofu plan

apply:   ## create/change Proxmox containers (commit tofu/terraform.tfstate after)
	$(RUN) tofu -chdir=tofu apply

check:   ## dry-run Ansible against the host and containers
	cd ansible && $(RUN) ansible-playbook site.yml --check --diff

deploy:  ## configure the host and containers
	cd ansible && $(RUN) ansible-playbook site.yml

lint:    ## offline checks (also run in CI)
	mise exec -- tofu fmt -check -recursive tofu
	mise exec -- tofu -chdir=tofu init -backend=false -input=false >/dev/null
	mise exec -- tofu -chdir=tofu validate
	cd ansible && mise exec -- ansible-playbook site.yml --syntax-check
