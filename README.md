# CNPGD-Forge

**CNP + CNPG + PGD, forged into one script.**

`cnpgd-forge.sh` is an interactive installer that sets up Postgres on Kubernetes
for testing, demos and support reproduction. One guided run replaces the usual
copy-paste of `kubectl`, `oc`, `aws` and `kind` commands.

| Product | Short name |
| :-- | :-- |
| EDB Postgres® AI for CloudNativePG™ Cluster | PG4K (CNP) |
| CloudNativePG™ | CNPG |
| EDB Postgres® AI for CloudNativePG™ Global Cluster | PGD4K |

Current version: **1.0.0** (see [CHANGELOG.md](CHANGELOG.md)).

## Why use it

- **No copy-paste.** Numbered menus; the script runs every command for you.
- **Checks before it builds.** Shows which EDB repositories your token can pull,
  then lists live operator, Postgres and RHEL image versions.
- **Dry run first.** Review every answer, change any single setting, then deploy.
  Nothing is created until you say go (`--dry-run`).
- **EC2 built for you.** Instances, key pair, security group, tags and the
  Kubernetes cluster on them.
- **One tool, four platforms** with the same questions.
- **Safe by default.** Tokens and keys are hidden and shown redacted; S3 backup
  access is verified before anything installs.

## Platforms

| Platform | What you get | Status |
| :-- | :-- | :-- |
| Docker | Local [kind](https://kind.sigs.k8s.io/) cluster, 1 to 7 workers | Tested |
| EC2 | RHEL nodes on AWS with a kubeadm cluster, 1 to 7 workers | Tested |
| OpenShift CRC | Local single-node OpenShift, PG4K via OperatorHub | Tested |
| OpenShift ROSA | Red Hat OpenShift Service on AWS | Testing in progress |

> **ROSA and PGD4K:** the flows are implemented but have not yet been run on a
> live ROSA account or a live PGD4K setup. Treat them as preview until results
> are recorded in [docs/testing.md](docs/testing.md) and [CHANGELOG.md](CHANGELOG.md).
> Details per platform: [docs/platforms.md](docs/platforms.md).

## Prerequisites

For everyone:

- A terminal with `bash` (macOS or Linux). Homebrew installs missing tools.
- An **EDB Repos 2.0 token** (company or individual). Get it from your profile:
  <https://www.enterprisedb.com/accounts/profile>
- `kubectl`, `skopeo`, `jq`, `curl`, `python3`.
- Network access to `docker.enterprisedb.com` and `github.com`.
- Optional: an S3 bucket and AWS keys, only if you want backups.

Per platform:

| Platform | Needs |
| :-- | :-- |
| Docker | Docker running with 6 to 8 GB memory; `kind` is installed for you |
| EC2 | AWS CLI, `ssh`; access key, secret and session token with EC2 rights; a default VPC |
| CRC | OpenShift Local installed and started (`crc status` shows Running); `oc` |
| ROSA | `rosa`, `oc`, `aws` CLIs; a Red Hat account and an AWS account with ROSA quota |

Full list, tool by tool, including AWS permissions and per-platform limits:
[docs/prerequisites.md](docs/prerequisites.md).

## Test status

Docker, EC2 and CRC runs are recorded in [docs/testing.md](docs/testing.md).
ROSA and PGD4K are still to be tested; results will be added there.

**Sample output:** healthy cluster status, backups and the review screen are in
[docs/sample-results.md](docs/sample-results.md). Example of a healthy cluster:

```
$ kubectl cnp status my-cluster -n default
Status:                  Cluster in healthy state
Instances:               3
Ready instances:         3
Working WAL archiving:          OK
```

## Install

One line (macOS and Linux, no `sudo`; installs to `~/.local/bin` and adds nothing else):

```sh
curl -sSfL https://github.com/erswapnil/cnpgd-forge/raw/main/install.sh | sh
cnpgd-forge --version
```

Install an exact version:

```sh
curl -sSfL https://github.com/erswapnil/cnpgd-forge/raw/main/install.sh | CNPGD_FORGE_REF=v1.0.0 sh
```

Or clone and run it in place:

```sh
git clone https://github.com/erswapnil/cnpgd-forge.git
cd cnpgd-forge
./cnpgd-forge.sh --version
```

Or download a release asset and verify it:

```sh
curl -sSfLO https://github.com/erswapnil/cnpgd-forge/releases/download/v1.0.0/cnpgd-forge.sh
curl -sSfLO https://github.com/erswapnil/cnpgd-forge/releases/download/v1.0.0/cnpgd-forge.sh.sha256
shasum -a 256 -c cnpgd-forge.sh.sha256
chmod +x cnpgd-forge.sh
```

If `curl` stalls on a corporate proxy, use the `git clone` option instead.

## Usage

```sh
./cnpgd-forge.sh                 # interactive
./cnpgd-forge.sh --dry-run       # same questions and review, nothing created until you confirm
./cnpgd-forge.sh --operator-namespace my-ns
./cnpgd-forge.sh --version
./cnpgd-forge.sh --help
```

### What it asks, in order

1. **Token:** company or individual, pasted hidden; then a one-by-one check of
   which repositories it can access.
2. **Platform:** Docker, EC2, OpenShift CRC or OpenShift ROSA, and the number of
   worker nodes (1 to 7).
3. **Operator** (PG4K, CNPG or PGD4K) and its version.
4. **Postgres flavor** (EPAS, community, PGE), major version and image tag.
5. **Operator namespace**, then **cluster name, instances and namespace/project**.
6. **Backups** (optional): in-tree `barmanObjectStore` or the
   [Barman Cloud Plugin](https://cloudnative-pg.io/plugin-barman-cloud/), S3 path and credentials.
7. **kubectl plugin** (`kubectl cnp` / `kubectl cnpg`), optional.
8. **Review**: set it up, change any single setting, or quit.

When it finishes it prints copy-paste commands to connect to the cluster, check
pods, run backups, and (on EC2) SSH to the nodes and tear everything down.

### Environment overrides

| Variable | Purpose |
| :-- | :-- |
| `EC2_TAG_KEY` | Use this as the tag key for the office-hours choice (default: the choice is the key, value `true`) |
| `K8S_MINOR` | Kubernetes minor version for EC2 nodes, e.g. `v1.33` (default: latest stable) |

## EC2 notes

- Region defaults to `eu-west-2` (London) or any region you enter.
- Key pairs and security groups can be **searched by text** instead of scrolling a list.
- If the chosen security group has reached its inbound-rule limit, a dedicated
  group is created and attached automatically; its ID and name are printed so
  you can reuse it.
- Every instance gets the office-hours tag, `OWNER` and `UserName`.
- Tear down with the `aws ec2 terminate-instances ...` command printed at the end.

## Versioning and upgrades

The project follows [Semantic Versioning](https://semver.org/). Every change that
alters behaviour bumps the version in the script and adds a
[CHANGELOG.md](CHANGELOG.md) entry; a pushed tag `vX.Y.Z` publishes a GitHub Release.

```sh
./cnpgd-forge.sh --version      # version + SHA-256 of your local copy
git pull --tags                  # get the latest
```

Maintainers: see [docs/RELEASING.md](docs/RELEASING.md).

## Troubleshooting

See [docs/troubleshooting.md](docs/troubleshooting.md) for the common issues
(kubectl-cnp download blocked, no admin rights, OpenShift `default` project,
Barman plugin, expired AWS session).

## Slides

An overview deck is in [docs/CNPGD-Forge-overview.pptx](docs/CNPGD-Forge-overview.pptx).

## Support and scope

This is a personal, unofficial helper script and is **not** an EDB-supported
product. Use it on test and demo environments. It never prints your tokens or
keys in clear text, and it does not send them anywhere other than the EDB
registry and the AWS / Red Hat endpoints you chose.
