# CNPGD-Forge

CNP + CNPG + PGD, forged into one script.

This is an interactive installer that sets up Postgres on Kubernetes for testing, demos and reproducing support issues. It covers three products: EDB Postgres® AI for CloudNativePG™ Cluster (PG4K, also called CNP), CloudNativePG™ (CNPG), and EDB Postgres® AI for CloudNativePG™ Global Cluster (PGD4K). It can install them on Docker, on EC2, on OpenShift CRC and on OpenShift ROSA. You choose the platform, any version of the operator, and any flavor of database (EPAS, community Postgres or PGE) in any supported version, and the script does the rest.

I wrote it because setting these up by hand means copying the same long list of `kubectl`, `oc`, `aws` and `kind` commands every time, checking whether an image tag exists, creating EC2 instances, and hoping nothing was missed. The script asks the questions, runs the commands, and lets you review everything before anything is created. The current version is 1.1.0, and the changes are listed in [CHANGELOG.md](CHANGELOG.md).

This is a personal helper script. It is not an official EDB product and it is not supported by EDB. Please use it on test and demo environments, not on anything that matters.

## What it supports

The script can install three operators on four platforms, and run three Postgres flavors in the clusters. I have tested every combination in the tables below.

| Platform | PG4K | CNPG | PGD4K |
| :-- | :-- | :-- | :-- |
| Docker (kind) | Tested | Tested | Tested |
| EC2 (kubeadm on RHEL) | Tested | Tested | Tested |
| OpenShift CRC | Tested | Tested | Tested |
| OpenShift ROSA (existing cluster) | Tested | Tested | Tested |
| OpenShift ROSA (create a new cluster) | Tested | Tested | Tested |

| Database | Status |
| :-- | :-- |
| EDB Postgres® Advanced Server (EPAS) | Tested |
| PostgreSQL (community) | Tested |
| EDB Postgres® Extended Server (PGE) | Tested |

The session logs I have published so far are in the [sample-testing](sample-testing/README.md) folder, and the ones that are not there yet will be added over time.

## What has been tested

I have run the Docker, EC2, OpenShift CRC and ROSA flows end to end. Docker was tested with CNPG on three worker nodes, EC2 with PG4K on three worker nodes with backups to S3, and CRC with PG4K installed through OperatorHub. On ROSA I tested PG4K with S3 backups and a three-node PGD4K group, both on an existing cluster. The details are in [docs/testing.md](docs/testing.md), and what the output looks like is in [docs/sample-results.md](docs/sample-results.md). The full session logs of each run, with tokens, account details, IPs and bucket names replaced by placeholders, are in the [sample-testing](sample-testing/README.md) folder, so you can see every question the script asks before you run it.

The platform itself has to be in place before you run the script, which only installs the operator and the database on top of it. Docker must be running, OpenShift Local must be started, and for ROSA you need a cluster you can log in to, or an AWS account with ROSA quota if you want the script to create one. EC2 only needs AWS credentials, because the script builds the nodes itself.
## Installing it

On macOS or Linux this installs the script into `~/.local/bin`. It does not need `sudo`, and it does not change anything else on your machine:

```
curl -sSfL https://github.com/erswapnil/cnpgd-forge/raw/main/install.sh | sh
cnpgd-forge --version
```

If `~/.local/bin` is not on your PATH, the installer prints the line to add. To install a specific version instead of the latest, set `CNPGD_FORGE_REF`:

```
curl -sSfL https://github.com/erswapnil/cnpgd-forge/raw/main/install.sh | CNPGD_FORGE_REF=v1.0.0 sh
```

### If the install command hangs

Some corporate proxies silently stall downloads from `raw.githubusercontent.com`, which is where the one-liner above is redirected. The command then just sits there. Press Ctrl+C and use one of these instead.

This single command gives up after 30 seconds and switches to `git clone`, which only uses github.com. It installs the script either way:

```
t=$(mktemp) && { curl --connect-timeout 10 --max-time 30 -sSfL -o "$t" https://github.com/erswapnil/cnpgd-forge/raw/main/install.sh && sh "$t"; } || { git clone --depth 1 https://github.com/erswapnil/cnpgd-forge.git && sh cnpgd-forge/install.sh; }
```

Or do the same in two steps. The installer needs no download at all when it runs from a clone:

```
git clone https://github.com/erswapnil/cnpgd-forge.git
cd cnpgd-forge
./install.sh
cnpgd-forge --version
```

If `git clone` is blocked too, open the [Releases page](https://github.com/erswapnil/cnpgd-forge/releases) in your browser and download `cnpgd-forge.sh` from the latest release, together with its `.sha256` file if you want to check it. Then:

```
chmod +x cnpgd-forge.sh
mkdir -p ~/.local/bin && mv cnpgd-forge.sh ~/.local/bin/cnpgd-forge
cnpgd-forge --version
```

Once the script is installed, `--update` also falls back to `git clone` when the direct download stalls.

Each release also has the script and a SHA-256 file attached on the Releases page, if you want to check what you downloaded.

## Upgrading

The script never updates itself in the background. When you want to know whether there is a newer release, run `cnpgd-forge --check-update`. It looks up the latest GitHub release and prints what is new, and it changes nothing. To install it, run `cnpgd-forge --update`. That shows the same notes, asks before replacing the script, downloads the release, checks that it really is that version, and only then swaps it in. Your saved `.cnpgd` files are not touched.

```
cnpgd-forge --check-update
cnpgd-forge --update
```

If `--update` cannot reach GitHub, or the script sits in a folder you cannot write to, it tells you and prints the installer command instead. Running the installer again also upgrades, and `CNPGD_FORGE_REF=v1.1.0` pins a specific version.

## What you need before you start

Everyone needs an EDB Repos 2.0 token. It can be a company token, which normally has access to every EDB repository, or an individual token, whose access depends on your own subscription. You can get yours from your profile page at https://www.enterprisedb.com/accounts/profile. You also need `kubectl`, `skopeo`, `jq`, `curl` and `python3`, and network access to `docker.enterprisedb.com` and `github.com`. If you have Homebrew, the script will install missing command-line tools for you. Administrator rights are not needed: if `sudo` is blocked on your machine, the `kubectl cnp` plugin goes into `~/.local/bin` instead.

For Docker you need Docker running with about 6 to 8 GB of memory. The script installs `kind` itself. For EC2 you need the AWS CLI, `ssh`, and credentials that are allowed to create EC2 instances, key pairs and security groups, plus a default VPC in the region. For OpenShift CRC, OpenShift Local has to be installed and started, so that `crc status` shows it running. For ROSA you need the `rosa`, `oc` and `aws` command-line tools, a Red Hat account, and an AWS account with ROSA quota.

If you want backups, you also need an S3 bucket and a path you can write to. The script checks that it can reach the bucket before it installs anything. The full list, including the AWS permissions the EC2 flow uses, is in [docs/prerequisites.md](docs/prerequisites.md).

## Running it

Just run `cnpgd-forge`, or `./cnpgd-forge.sh` if you cloned the repository. It will ask for the token first, paste it hidden, and then check which EDB repositories that token can actually pull, one by one. Next it asks where to install (Docker, EC2, OpenShift CRC or OpenShift ROSA) and how many worker nodes you want, from 1 to 7. After that it asks which operator and version, which Postgres flavor (EPAS, community Postgres or PGE) and image tag, the namespaces, the cluster name and number of instances, and whether you want backups to S3, using either the in-tree `barmanObjectStore` or the Barman Cloud Plugin. The version lists are read live from the registries, so they are always current.

At the end there is a review screen with everything you chose. From there you can set it up, change any single setting, or quit without creating anything. If you only want to see the questions and the review, use `--dry-run`: the questions are identical, and the final prompt makes clear that nothing has been created yet. You can then answer yes and it will set things up with the same answers.

```
cnpgd-forge --dry-run
cnpgd-forge --config my-cluster-ec2.cnpgd
cnpgd-forge --operator-namespace my-operators
cnpgd-forge --version
cnpgd-forge --check-update
cnpgd-forge --update
cnpgd-forge --help
```

Every time a setup is confirmed, the script also writes a small file next to where you ran it, named after the cluster and the platform, for example `my-cluster-ec2.cnpgd`. It holds the choices you made (platform, versions, namespaces, EC2 settings, backup path and so on) and nothing secret: tokens, AWS keys, passwords and backup credentials are never written. To build the same setup again, pass that file back in:

```
cnpgd-forge --config my-cluster-ec2.cnpgd
```

It asks for your token and credentials again, then asks whether to keep the same cluster name or use a new one, and whether to keep the same backup location or choose another. If you keep both, it warns you, because the new cluster would write into the folder where the old cluster's backups may still be. After that you get the usual review screen, where anything can still be changed. If you do not want the file written, use `--no-save-config`.

When it finishes, it prints commands you can copy and paste to connect to the cluster, check the pods, take a backup, and, on EC2, to SSH into the nodes and to tear everything down again.

## Notes on each platform

On Docker, it creates a kind cluster with one control-plane node and the number of workers you asked for, or reuses a cluster of the same name. Pods spread across the workers. When you are finished, `kind delete cluster --name <name>` removes it.

On EC2, it creates RHEL instances and builds a kubeadm cluster on them. The region defaults to eu-west-2 (London) but you can type another one. Key pairs and security groups can be searched by text, so you do not have to scroll through a list of hundreds. If the security group you choose is already full, which happens because AWS limits the number of inbound rules, the script creates a new group with the rules it needs, attaches it to the nodes and tells you its ID and name so you can reuse it later. SSH and the Kubernetes API are only opened to your own public IP, and every instance gets the office-hours tag plus `OWNER` and `UserName` tags. Public IPs change when you stop and start instances, so your kubeconfig will stop working after that. Please terminate the instances when you finish testing; the command is printed at the end of the run.

On OpenShift CRC, PG4K is installed through OperatorHub, which is the method EDB documents for OpenShift. CNPG and PGD4K are installed from their manifests. CRC runs a single node, so asking for more workers has no effect and all instances share that node. Please do not deploy the cluster into the `default` project. Pods fail there with `Permission denied`, because OpenShift does not assign a UID range in its system projects. The script defaults to a project called `postgres-cluster` and warns you if you pick a system project.

On ROSA, the script can use an existing cluster or create a new one with a hosted control plane. It needs at least two compute nodes. If your terminal is already logged in to the cluster with `oc`, the script offers to use that login first, so you are not asked for the cluster-admin password again. If a login fails, it goes back to the login options instead of stopping. PGD4K is installed from its manifest here, because the ROSA catalog has no PGD package. On OpenShift, `oc exec ... psql` fails with `Peer authentication failed` because the pod runs as a random UID, so connect over TCP with the app password instead, for example `psql -h localhost -U app -d app`.

## If something goes wrong

The most common problems, such as the `kubectl cnp` download being blocked, `sudo` not being available, the Barman Cloud Plugin not being ready, and expired AWS credentials, are described with their fixes in [docs/troubleshooting.md](docs/troubleshooting.md). If you hit something that is not there, please open an issue and include the part of the output where it failed. Please do not paste tokens or AWS keys into an issue. The script never prints them in clear text, but anything you copy from your own shell history might contain them.

## Versions and changes

I try to follow [Semantic Versioning](https://semver.org/). A fix bumps the last number, a new option or platform bumps the middle one, and anything that changes existing prompts or flags bumps the first. Every release has an entry in the changelog and a GitHub Release with the script attached. `cnpgd-forge --version` prints the version together with the SHA-256 of the file you are running, so you can compare it with the one on the Releases page. How a release is made is described in [docs/RELEASING.md](docs/RELEASING.md).

## Scope

I am not trying to build a production deployment tool. The clusters it creates are meant for learning, demos and reproducing problems, which is why the defaults favor simplicity over hardening. It does not manage clusters after they are created, and it does not upgrade them. There is also no support yet for platforms other than the four above. Suggestions and pull requests are welcome, but I may say no to things that make the script harder to follow.

The project is released under the [MIT License](LICENSE).

There is an overview deck in [docs/CNPGD-Forge-overview.pptx](docs/CNPGD-Forge-overview.pptx) if you want to show someone what the tool does in a few slides.
