# Changelog

All notable changes to **cnpgd-forge** are recorded here. The project follows
[Semantic Versioning](https://semver.org/): `MAJOR.MINOR.PATCH`.

- **PATCH**: bug fixes, wording, no change in behaviour you rely on.
- **MINOR**: new options or platforms, backward compatible.
- **MAJOR**: changes that alter existing prompts, flags or defaults.

Check what you run with `./cnpgd-forge.sh --version`.

## [Unreleased]

Nothing yet.

## [1.1.0] - 2026-12-05

### Added
- **Saved configuration.** After you confirm the review, the script writes
  `<cluster>-<platform>.cnpgd` in the directory you run it from (permissions 600, no secrets inside)
  and refreshes it when the setup finishes, so IDs created during the run are recorded too.
- `--config <file>` re-creates a setup from such a file. The token and credentials are asked
  again (they are never saved), and you choose between the same cluster name and a new one, and
  the same backup location and a different one. A warning is shown when both stay the same.
  On EC2 the saved image, key pair and security group are checked and re-picked if they are gone,
  and your public IP is detected again. `--no-save-config` turns the file off.
- Install: repository is public; `install.sh` downloads with short timeouts and falls
  back to `git clone`. README rewritten; `docs/sample-results.md` added.

### Tested
- **OpenShift ROSA (HCP)**: PG4K through OperatorHub with S3 backups, and PGD4K
  from the manifest with a 3-node group, both on an existing cluster. Details in
  `docs/testing.md`.

### Fixed
- **ROSA login no longer ends the run.** A failed login (wrong password, a cluster-admin that
  already exists, an admin that never becomes active) returns to the login menu instead of exiting.
- **ROSA reuses an existing login.** If `oc` is already logged in to the chosen cluster, the script
  offers to use that session first, so a known cluster-admin password is not asked for again.
  When `rosa create admin` says a cluster-admin already exists, the script offers to log in with the
  existing password, or to delete and recreate the user.
- Username prompt defaults to `cluster-admin`.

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
