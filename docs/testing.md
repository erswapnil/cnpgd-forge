# Test results

Results from real runs of `cnpgd-forge.sh` on the maintainer's machine
(macOS, bash 3.2, Apple silicon). Account IDs, IPs, instance IDs and bucket
names are intentionally left out. Dates are when the run was recorded.

| Platform | Operator / flavor | Nodes | Backups | Result |
| :-- | :-- | :-- | :-- | :-- |
| Docker (kind) | CNPG 1.30.1, community PostgreSQL | 1 control-plane + 3 workers | `barmanObjectStore` to S3 | Pass |
| EC2 (kubeadm, RHEL 9.4) | PG4K, EPAS 18.x | 1 control-plane + 3 workers | Barman Cloud Plugin to S3 | Pass |
| OpenShift CRC 4.22 | PG4K 1.30.1 via OperatorHub, EPAS 18.6 | single node | `barmanObjectStore` to S3 | Operator install pass; use a non-default project |
| OpenShift ROSA | n/a | n/a | n/a | **Not yet tested** (planned) |
| PGD4K (all platforms) | n/a | n/a | n/a | Not yet tested (planned) |

## Docker (2026-10-08)

- kind created 1 control-plane and 3 workers; CNPG operator rolled out in `cnpg-system`.
- Cluster `cnpg` came up 3/3 healthy, one instance on each worker node.
- `kubectl cnpg status` reported healthy, WAL archiving OK, replicas streaming.
- On-demand backup (`kubectl cnpg backup ... --method=barmanObjectStore`)
  completed and base backup plus WAL files appeared in S3.
- Clean-up verified: `kind delete cluster`, S3 prefix removed.

## EC2 (2026-10-08)

- Dry run printed the full review without creating anything; running it again
  with option 1 provisioned the nodes.
- Cluster `my-cluster` came up 3/3 healthy, one instance on each worker node.
- Barman Cloud Plugin status reported, WAL archiving OK, last backup successful.
- An on-demand backup through the plugin completed.
- Clean-up verified: instances terminated, S3 prefix removed.
- Follow-up changes since this run (see CHANGELOG): key pair and security group
  search, rule-limit handling, key file discovery, worker nodes asked right after
  the instance type.

## OpenShift CRC (2026-10-15)

- Script detected the running CRC, logged in as `kubeadmin`, and installed PG4K
  1.30.1 through OLM (`cloud-native-postgresql`, channel `stable-v1.30`) into
  `openshift-operators`.
- Deploying the cluster into the `default` project fails (`exec /controller/manager:
  Permission denied`) because system projects get no SCC UID assignment. The
  script now defaults to `postgres-cluster` and warns on system projects; a
  test cluster in a normal project came up healthy.

## What is still to test

- ROSA (existing cluster path first, then create-new).
- PGD4K on Docker, EC2, CRC and ROSA.
- Results will be added here and to `CHANGELOG.md`.
