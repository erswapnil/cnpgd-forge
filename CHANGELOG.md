# Changelog

All notable changes to **cnpgd-forge** are recorded here. The project follows
[Semantic Versioning](https://semver.org/): `MAJOR.MINOR.PATCH`.

- **PATCH**: bug fixes, wording, no change in behaviour you rely on.
- **MINOR**: new options or platforms, backward compatible.
- **MAJOR**: changes that alter existing prompts, flags or defaults.

Check what you run with `./cnpgd-forge.sh --version`.

## [Unreleased]

### Changed
- Docs: workarounds for an install one-liner that hangs behind a proxy: a single
  command with a 30-second timeout and a `git clone` fallback, the clone-and-run
  installer, and a manual download from the Releases page. Added to the README,
  `docs/troubleshooting.md` and the `install.sh` header.

## [1.1.0] - 2026-12-06

### Added
- **Self-update.** `--check-update` looks up the latest GitHub release and shows its
  changelog notes without changing anything. `--update` shows the same, asks for
  confirmation, downloads the release (falling back to `git clone` behind proxies that
  stall `raw.githubusercontent.com`), checks that it parses and carries the expected
  version, and only then replaces the script. Nothing runs automatically.
- MIT license.
- README: a "What it supports" section with the platforms, operators and database
  flavors, an "Upgrading" section, and an opening line about choosing the platform,
  operator version and database flavor and version.

### Changed
- Overview deck: ROSA is marked Tested on its slide.

## [1.0.0] - 2026-12-05

First release.

### What it does
- One interactive installer for **EDB Postgres® AI for CloudNativePG™ Cluster
  (PG4K)**, **CloudNativePG™ (CNPG)** and **EDB Postgres® AI for CloudNativePG™
  Global Cluster (PGD4K)** on four platforms: Docker (kind), EC2 (kubeadm on
  RHEL), OpenShift CRC and OpenShift ROSA.
- Review screen before anything is created, with a "Change a setting" menu,
  `--dry-run`, `--operator-namespace`, and `--version` (prints the script version
  and its SHA-256).

### Token, operator and database
- EDB Repos 2.0 token (company or individual), entered hidden, with a one-by-one
  check of which repositories it can pull.
- Operator, Postgres flavor (EPAS, community, PGE) and image tag are picked from
  live registry lists, or typed in by hand. Operand tags include PGD-specific images.
- 1 to 7 worker nodes on every platform (CRC is single-node), cluster name,
  instance count and namespace or project.
- Image pull secrets are created in the operator and cluster namespaces.

### Backups
- S3 backups with the in-tree `barmanObjectStore` or the Barman Cloud Plugin.
- AWS credentials from the local CLI or typed in (including temporary STS keys
  with a session token), and an S3 access check before anything is installed.
- Each cluster writes to its own folder under the path you give.

### Platforms
- **Docker:** kind cluster with one control-plane node and your chosen workers,
  or reuse of an existing kind cluster of the same name.
- **EC2:** RHEL version and instance type pickers, kubeadm cluster build, region
  choice, SSH and Kubernetes API opened only to your own public IP, office-hours,
  `OWNER` and `UserName` tags, root volume size, and copy-paste commands to SSH
  in and to tear everything down.
  Key pair and security group pickers with text search, key file discovery, and
  rule-limit handling: when the chosen security group is full, a dedicated group
  is created, attached to the nodes and reported for reuse.
- **OpenShift CRC:** detects the running CRC and logs in as `kubeadmin`; PG4K is
  installed through OperatorHub (OLM); project selection with a warning for system
  projects such as `default`.
- **OpenShift ROSA:** use an existing cluster or create a new hosted-control-plane
  cluster, with machine pool scaling to the requested worker count. Reuses an
  existing `oc` login, and a failed login returns to the login menu instead of
  ending the run. When a cluster-admin already exists, it offers to log in with the
  existing password or to delete and recreate the user.
- **PGD4K:** installs cert-manager and the operator from its manifest, filters out
  PG4K objects when PG4K is already on the cluster, binds the SCC the operator
  needs on OpenShift, and creates the `PGDGroup` with its issuers and certificates.
- `kubectl cnp` / `kubectl cnpg` plugin install into `/usr/local/bin`, or into
  `~/.local/bin` when there are no admin rights.
- Copy-paste monitor and connect commands printed at the end of every run.

### Saved configuration
- After you confirm the review, the script writes `<cluster>-<platform>.cnpgd` in
  the directory you run it from (permissions 600, no secrets inside) and refreshes
  it when the setup finishes, so IDs created during the run are recorded too.
- `--config <file>` re-creates a setup from such a file. Token and credentials are
  asked again, and you choose between the same cluster name and a new one, and the
  same backup location and a different one, with a warning when both stay the same.
  On EC2 the saved image, key pair and security group are checked and re-picked if
  they are gone, and your public IP is detected again. `--no-save-config` turns the
  file off.

### Install
- `install.sh` puts the script in `~/.local/bin` without `sudo`, with short
  download timeouts and a `git clone` fallback, and can install a specific tag.

### Tested
- Docker (CNPG), EC2 (PG4K), OpenShift CRC (PG4K) and OpenShift ROSA HCP: PG4K
  through OperatorHub with S3 backups, and PGD4K from the manifest with a 3-node
  group, both on an existing ROSA cluster. Details in `docs/testing.md`.
- `sample-testing/`: redacted session logs of every run above.
