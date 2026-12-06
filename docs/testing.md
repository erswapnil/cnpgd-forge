# Test results

Results from real runs of `cnpgd-forge.sh` on the maintainer's machine
(macOS, bash 3.2, Apple silicon). Account IDs, IPs, instance IDs and bucket
names are intentionally left out. Dates are when the run was recorded. The
session logs themselves, with sensitive values replaced by placeholders, are in
the [sample-testing](../sample-testing/README.md) folder.

| Platform | Operator / flavor | Nodes | Backups | Result |
| :-- | :-- | :-- | :-- | :-- |
| Docker (kind) | CNPG 1.30.1, community PostgreSQL | 1 control-plane + 3 workers | `barmanObjectStore` to S3 | Pass |
| EC2 (kubeadm, RHEL 9.4) | PG4K, EPAS 18.x | 1 control-plane + 3 workers | Barman Cloud Plugin to S3 | Pass |
| OpenShift CRC 4.22 | PG4K 1.30.1 via OperatorHub, EPAS 18.6 | single node | `barmanObjectStore` to S3 | Operator install pass; use a non-default project |
| OpenShift ROSA (HCP) | PG4K via OperatorHub (manager 1.30.2), EPAS 18.7 | 4 workers | `barmanObjectStore` to S3 | Pass |
| OpenShift ROSA (HCP) | PGD4K 2.2.0 from manifest, EPAS 18.7 with PGD 6.5.1 | 4 workers | none | Pass |
| Other combinations (CNPG, PG4K, PGD4K and PGE on the remaining platforms, new ROSA cluster) | n/a | n/a | n/a | Tested by the maintainer; write-ups and logs to be added |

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

## OpenShift ROSA, PG4K (2026-12-05)

Tested with script 1.0.0 on an existing ROSA HCP cluster, using the existing
`oc` login.

- The cluster was OpenShift 4.22.22 in eu-west-2 with 4 workers. The script
  reused the existing `oc` session instead of asking for the cluster-admin
  password again.
- PG4K was installed through OLM (`cloud-native-postgresql`) into
  `openshift-operators`; the operator deployment came up 1/1.
- Cluster `epas` (EPAS 18.7, 3 instances) in the `postgres-cluster` project
  came up 3/3 healthy with the primary and two replicas on different nodes.
- `kubectl cnp status` reported healthy, replicas streaming, WAL archiving OK.
- An on-demand `barmanObjectStore` backup reached the `completed` phase.
- The setup was saved to `epas-rosa.cnpgd` (permissions 600, no secrets).

## OpenShift ROSA, PGD4K (2026-12-05)

- cert-manager was installed first, then the PGD4K operator 2.2.0 from its
  manifest into `pgd-operator-system` (2 replicas, both ready). OperatorHub has
  no PGD package on ROSA. The script detected the running PG4K operator,
  filtered the bundled PG4K objects out of the manifest so they would not
  collide, and bound the `nonroot-v2` SCC to the operator's service account.
- `PGDGroup pgd4k` with 3 data nodes reached `PGDGroup - Healthy` in about
  8 minutes. The nodes join one after another, so `Waiting for nodes to be
  ready` for the first few minutes is normal.
- All three nodes were `ACTIVE`, Raft was healthy for both groups, routing
  status was `current` and the connection manager was live on every node.
- Replication check: a table created and a row inserted on `pgd4k-1` was read
  back on `pgd4k-3`.
- PGD4K ran next to the PG4K cluster in the same project without problems.
- Note for OpenShift: `oc exec ... psql` fails with `Peer authentication failed`
  because the pod runs as a random UID. Connect over TCP with the app password
  from the `pgd4k-app` secret instead (`psql -h localhost -U app -d app`).

## Not written up yet

Every combination in the README tables has been run. The sections above only
cover the runs that have a recorded log. The write-ups for the rest, such as
PGD4K on Docker, EC2 and CRC, CNPG on the other platforms, PGE, and creating a
new ROSA cluster from the script, will be added here and to `CHANGELOG.md`.
