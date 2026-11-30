# Prerequisites

Check these before you run `cnpgd-forge.sh`. Missing command-line tools are
installed through Homebrew when it is available; everything else you must have.

## For every platform

| Need | Details |
| :-- | :-- |
| Shell | `bash` 3.2 or newer (the macOS default works) on macOS or Linux |
| EDB Repos 2.0 token | Company token (normally all repositories) or individual token (depends on your subscription). Get it from <https://www.enterprisedb.com/accounts/profile> |
| CLI tools | `kubectl`, `skopeo`, `jq`, `curl`, `python3` |
| Network | `docker.enterprisedb.com` (images), `get.enterprisedb.io` (PG4K manifests), `github.com` (CNPG manifest, kubectl plugins, Barman Cloud Plugin), `ghcr.io` (community images) |
| Admin rights | **Not required.** The `kubectl cnp` plugin goes to `~/.local/bin` when `sudo` is blocked |

The token check lists which EDB repositories your token can pull. If a
repository you need shows `NO ACCESS`, ask for the right subscription or use
another token before continuing.

## Optional: backups to S3

| Need | Details |
| :-- | :-- |
| Bucket | An existing S3 bucket and a path you may write to |
| Credentials | Access key and secret (or your local AWS CLI default profile) |
| Permissions | `s3:ListBucket` on the bucket, `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` on the path |

The script checks access with a list call before it installs anything.
Backups use either the in-tree `barmanObjectStore` or the
[Barman Cloud Plugin](https://cloudnative-pg.io/plugin-barman-cloud/)
(installs cert-manager and the plugin for you).

## Docker (kind)

- Docker Desktop, Colima or Rancher Desktop **running**, with 6 to 8 GB memory
  (more for more workers).
- `kind` is installed for you.

## EC2 (Kubernetes)

- AWS CLI v2 and `ssh`.
- AWS access key, secret and (for SSO or temporary roles) session token, valid
  for the whole run. `ExpiredToken` means the session timed out.
- The account must be allowed to call these EC2 and related APIs:
  `sts:GetCallerIdentity`, `ec2:DescribeImages`, `DescribeInstanceTypes`,
  `DescribeInstanceTypeOfferings`, `DescribeVpcs`, `DescribeSubnets`,
  `DescribeSecurityGroups`, `DescribeSecurityGroupRules`, `DescribeKeyPairs`,
  `DescribeInstances`, `CreateKeyPair`, `CreateSecurityGroup`,
  `AuthorizeSecurityGroupIngress`, `RunInstances`, `CreateTags`,
  `TerminateInstances`; optionally `servicequotas:GetServiceQuota`.
- A **default VPC** in the region.
- Outbound internet from the nodes (to pull Kubernetes packages and images).
- Your tags policy: you are asked for an office-hours tag and an `OWNER` email;
  `UserName` is derived from it.
- Instance size: `t2.medium` (2 vCPU, 4 GiB) or larger per node.

## OpenShift CRC

- OpenShift Local installed and **started** (`crc status` shows OpenShift
  `Running`) with enough memory and disk for Postgres (free disk space matters).
- `oc` (`eval $(crc oc-env)`); the script logs in as `kubeadmin`.
- CRC is single-node: extra worker nodes cannot be added, and all instances
  share the node.
- Use a normal project, not `default` (see [troubleshooting](troubleshooting.md)).

## OpenShift ROSA (being validated)

- `rosa`, `oc` and `aws` CLIs.
- A Red Hat account (token or browser login) and an AWS account with ROSA
  quota; the script runs `rosa verify quota` and `rosa verify permissions`.
- At least 2 compute nodes.
- To create a new cluster the script also creates account roles, an OIDC
  config and operator roles.
