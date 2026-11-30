# Changelog

All notable changes to **cnpgd-forge** are recorded here. The project follows
[Semantic Versioning](https://semver.org/): `MAJOR.MINOR.PATCH`.

- **PATCH**: bug fixes, wording, no change in behaviour you rely on.
- **MINOR**: new options or platforms, backward compatible.
- **MAJOR**: changes that alter existing prompts, flags or defaults.

Check what you run with `./cnpgd-forge.sh --version`.

## [Unreleased]

- Install: repository is now public; `install.sh` downloads with short timeouts and falls
  back to `git clone`. README updated with the one-line install.
- Docs: added `docs/sample-results.md` (sanitized sample outputs) and linked it from the README.
- ROSA: validation on a live ROSA account is in progress. Results and any fixes
  will be listed here.

## [1.0.0] - 2026-11-30

First tagged release.

### Added
- Interactive installer for **EDB Postgres® AI for CloudNativePG™ Cluster
  (PG4K)**, **CloudNativePG™ (CNPG)** and **EDB Postgres® AI for CloudNativePG™
  Global Cluster (PGD4K)**.
- Platforms: Docker (kind), EC2 (kubeadm on RHEL), OpenShift CRC, OpenShift ROSA.
- Step 1: EDB Repos 2.0 token (company or individual), masked entry, and a
  one-by-one check of which repositories the token can pull.
- Live operator, Postgres flavor (EPAS, community, PGE) and version pickers.
- 1 to 7 worker nodes on every platform (CRC is single-node).
- Review screen with a per-setting "Change a setting" menu, `--dry-run`, and
  `--operator-namespace`.
- Backups to S3 with the in-tree `barmanObjectStore` or the Barman Cloud Plugin,
  with an S3 access check before anything is installed.
- `kubectl cnp` / `kubectl cnpg` plugin install into `/usr/local/bin`, or
  `~/.local/bin` when there are no admin rights.
- OpenShift: PG4K installed through OperatorHub (OLM), project selection with a
  warning for system projects, PGD4K OperatorGroup handling.
- EC2: RHEL version and instance type, key pair and security group pickers with
  text search, rule-limit handling (a dedicated group is created and attached
  when the chosen group is full), disk size, office-hours and OWNER / UserName
  tags, copy-paste connect commands.
- `--version` prints the script version and its SHA-256.
