# Contributing

## Branches

- Name branches `<type>/<short-description>` in kebab-case, using the same
  types as the commit messages, e.g. `docs/proxmox-setup`, `feat/gitlab-vm`,
  `fix/backup-schedule`.
- Branch names must not contain `claude` or the name of any other AI tool.
- All changes go into `main` through a pull request.

## Commits

- Use [Conventional Commits](https://www.conventionalcommits.org/):
  `feat:`, `fix:`, `docs:`, `chore:`, `refactor:`, `ci:`, etc.
- No attribution trailers (`Co-Authored-By`, session links or similar) in
  commits, and no attribution lines in pull request descriptions.

## Secrets

Never commit credentials, passwords, tokens or keys (iLO, Proxmox, VMs or
otherwise).
