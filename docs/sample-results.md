# Sample results

What a successful run looks like. Outputs are trimmed and sanitized: account
IDs, IPs, instance IDs, bucket names and emails are replaced by placeholders.
Your values will differ. Test status per platform is in [testing.md](testing.md).

- [Options and versions you will see](#options-and-versions-you-will-see)
- [Review screen (before anything is created)](#review-screen)
- [Docker: CNPG with 3 workers](#docker-cnpg-with-3-workers)
- [EC2: PG4K with 3 workers and Barman plugin backups](#ec2-pg4k-with-3-workers)
- [OpenShift CRC: PG4K through OperatorHub](#openshift-crc-pg4k-through-operatorhub)
- [ROSA and PGD4K](#rosa-and-pgd4k)

## Options and versions you will see

Version lists are read live from the registries each time, so they change as new
releases appear. The values below are from runs in October 2026.

### Step 1: token and repository access

| Choice | Meaning |
| :-- | :-- |
| 1] Company token | Normally has access to every EDB repository |
| 2] Individual token | Access depends on your own subscription |

The token is pasted hidden and shown masked. Then each repository is checked one by one:

```
  REPOSITORY                                     ACCESS
  PG4K operator                                  accessible   k8s/edb-postgres-for-cloudnativepg
  PGD4K operator                                 accessible   k8s/edb-postgres-for-cloudnativepg-global-cluster
  EDB Postgres Advanced Server (EPAS)            accessible   k8s/edb-postgres-advanced
  EDB Postgres Advanced Server (EPAS) for PGD    accessible   k8s/edb-postgres-advanced-pgd
  PostgreSQL (EDB build)                         accessible   k8s/postgresql
  PostgreSQL (EDB build) for PGD                 accessible   k8s/postgresql-pgd
  EDB Postgres Extended Server (PGE)             accessible   k8s/edb-postgres-extended
  EDB Postgres Extended Server (PGE) for PGD     accessible   k8s/edb-postgres-extended-pgd
  CloudNativePG operator (community)             accessible
  PostgreSQL (community operand)                 accessible
This token can access 10 of 10 repositories (public community repos are always reachable).
```

### Step 2: platform and worker nodes

| Choice | Platform |
| :-- | :-- |
| 1] | Docker (Kubernetes), a local kind cluster |
| 2] | EC2 (Kubernetes), RHEL nodes with kubeadm |
| 3] | OpenShift (CRC) |
| 4] | OpenShift (ROSA) |

Worker nodes: 1 to 7 (default 1). CRC is single-node, so extra workers are ignored.
kind uses node image `kindest/node:v1.35.0`.

### EC2 choices

| Question | Options seen |
| :-- | :-- |
| Region | `eu-west-2` (London, default) or another region |
| RHEL version | 10.2, 10.1, 10.0, 9.8, 9.7, 9.6, 9.5, 9.4 (live AMI list) |
| Instance type | t2.small, t2.medium, t2.large, t3.medium, t3.large, t3.xlarge, m5.large, m5.xlarge, or any type you type |
| Allowed IP | your detected public IP as `/32`, or a CIDR you type |
| Key pair | create new (saved to `~/.ssh`) or pick an existing one (searchable) |
| Security group | create new or pick an existing one (searchable) |
| Root disk | 10, 20 (default), 30, 50, 100 GB or custom |
| Tags | office hours (`india-office-hours`, `aus-office-hours`, `emea-office-hours`), `OWNER`, `UserName` |
| Kubernetes | latest stable minor, e.g. `v1.37.x`, or set `K8S_MINOR` |

### Step 3: operator and version

| Choice | Operator | Default namespace |
| :-- | :-- | :-- |
| 1] | PG4K: EDB Postgres® AI for CloudNativePG™ Cluster | `postgresql-operator-system` |
| 2] | CNPG: CloudNativePG™ | `cnpg-system` |
| 3] | PGD4K: EDB Postgres® AI for CloudNativePG™ Global Cluster | `pgd-operator-system` |

On OpenShift, PG4K installs through OperatorHub into `openshift-operators`.

Versions listed (October 2026), newest first:

| Operator | Versions |
| :-- | :-- |
| PG4K | 1.30.1, 1.30.0, 1.29.3 to 1.29.0, 1.28.5 to 1.28.0, 1.27.4 to 1.27.0, 1.26.3 to 1.26.0, 1.25.9 to 1.25.0, 1.22.8, 1.22.2 |
| CNPG | 1.30.1, 1.30.0, 1.29.3 to 1.29.0, 1.28.4 to 1.28.0, 1.27.4 to 1.27.0, 1.26.3 to 1.26.0, 1.25.4 to 1.25.0, 1.24.4 to 1.24.0, 1.23.6 to 1.23.0, 1.22.5 to 1.22.3 |

Both lists also offer "Enter a version/tag manually".

### Step 4: Postgres flavor and version

| Choice | Flavor | Major versions seen |
| :-- | :-- | :-- |
| 1] | EDB Postgres® Advanced Server (EPAS) | 18, 17, 16, 15, 14 |
| 2] | Postgres (community) | 19 (beta), 18, 17, 16, 15, 14, 13, 12, 11, 10 |
| 3] | EDB Postgres® Extended Server (PGE) | listed live from the registry |

After the major version you pick an image tag. Examples (EPAS 18):

```
18.6-standard-ubi9    18.6-standard-ubi8    18.6-minimal-ubi9
18.6-vector-ubi9      18.6-postgis36-ubi9   18.4-standard-ubi9
```

Community Postgres tags look like `19beta4-system-trixie` or `18-standard-bookworm`.
The chosen image is shown as the "Selected operand image" line.

### Steps 5 to 8: namespaces, cluster, backups, plugin

| Step | Question | Options |
| :-- | :-- | :-- |
| 5 | Operator namespace | documented default or your own (`--operator-namespace`) |
| 6 | Cluster name | default `my-cluster` |
| 6 | Instances | default 3 |
| 6 | Cluster namespace / project | default `default` on Docker/EC2; `postgres-cluster` on OpenShift (system projects are warned about) |
| 7 | Backups | yes or no |
| 7 | Backup method | `barmanObjectStore` (in-tree) or Barman Cloud Plugin (v0.15.1 in the runs above) |
| 7 | S3 credentials | local AWS CLI default, the EC2 credentials, or typed key and secret (masked) |
| 8 | kubectl plugin | `kubectl cnp` (PG4K) or `kubectl cnpg` (CNPG), yes or no |

Then the review screen lets you change any single setting before anything is created.

Flags: `--dry-run`, `--operator-namespace <ns>`, `--version`, `--help`.

## Review screen

Shown after all questions, for example on EC2. With `--dry-run` it says nothing
has been created yet; option 1 then sets it up with the same answers.

```
==================================================================
 Review
==================================================================
Token:              company  (64a3************************b4ce)
Platform:           EC2 (Kubernetes)
  Region:           eu-west-2 (London), AWS account <aws-account-id>
  Nodes:            1 control-plane + 3 worker(s)  = 4 x t2.medium
  OS image:         RHEL 9.4 (ami-xxxxxxxxxxxxxxxxx)
  Root volume:      20 GB gp3 per node
  Key pair:         <key-name> (existing) -> ~/.ssh/<key-name>.pem
  Security group:   existing sg-xxxxxxxxxxxxxxxxx  <name> (add rules: yes)
  SSH/API allowed:  <your-public-ip>/32
  Tags:             india-office-hours = true
                    OWNER = <you>@<company>.com
                    UserName = <you>
  Node name prefix: edb-k8s-<you>
  Kubernetes:       v1.37.x via kubeadm (+ containerd, docker, kubectl, helm)
Operator:           EDB Postgres® AI for CloudNativePG™ Cluster (PG4K)
                    version 1.30.1 -> namespace postgresql-operator-system
Operand:            docker.enterprisedb.com/k8s/edb-postgres-advanced:18.6-vector-ubi9
Cluster:            my-cluster x3 in namespace default
Backups:            plugin -> s3://<your-bucket>/<path>/my-cluster

(--dry-run: nothing has been created or changed so far.)

What would you like to do?
  1] Yes, set it up now with these settings
  2] Change a setting
  3] Quit (nothing will be created)
```

## Docker: CNPG with 3 workers

Platform Docker (kind), operator CloudNativePG 1.30.1, in-tree `barmanObjectStore`
backups. The three pods land on three different worker nodes.

```
$ kubectl get pods
NAME     READY   STATUS    RESTARTS   AGE
cnpg-1   1/1     Running   0          27m
cnpg-2   1/1     Running   0          25m
cnpg-3   1/1     Running   0          24m

$ kubectl cnpg status cnpg
Cluster Summary
Name                     default/cnpg
PostgreSQL Image:        ghcr.io/cloudnative-pg/postgresql:19beta4-system-trixie
Primary instance:        cnpg-1
Status:                  Cluster in healthy state
Instances:               3
Ready instances:         3
...
Working WAL archiving:          OK
WALs waiting to be archived:    0

Instances status
Name    Current LSN  Replication role  Status  QoS         Manager Version  Node
cnpg-1  0/07000060   Primary           OK      BestEffort  1.30.1           edb-lab-worker2
cnpg-2  0/07000060   Standby (async)   OK      BestEffort  1.30.1           edb-lab-worker
cnpg-3  0/07000060   Standby (async)   OK      BestEffort  1.30.1           edb-lab-worker3

$ kubectl cnpg backup cnpg -n default --method=barmanObjectStore
backup/cnpg-20261008130022 created

$ kubectl get backup -n default
NAME                  AGE   CLUSTER   METHOD              PHASE       ERROR
cnpg-20261008130022   34s   cnpg      barmanObjectStore   completed
```

## EC2: PG4K with 3 workers

Platform EC2 (RHEL 9.4, kubeadm), PG4K with EPAS 18, backups through the
Barman Cloud Plugin.

```
$ kubectl cnp status my-cluster -n default
Cluster Summary
Name                     default/my-cluster
PostgreSQL Image:        docker.enterprisedb.com/k8s/edb-postgres-advanced:18.6-vector-ubi9
Primary instance:        my-cluster-1
Status:                  Cluster in healthy state
Instances:               3
Ready instances:         3

Continuous Backup status (Barman Cloud Plugin)
ObjectStore / Server name:      my-cluster-store/my-cluster
Last Failed Backup:             -
Working WAL archiving:          OK
WALs waiting to be archived:    0

Streaming Replication status
Name          State      Sync State  Replication Slot
my-cluster-2  streaming  async       active
my-cluster-3  streaming  async       active

Instances status
Name          Replication role  Status  Node
my-cluster-1  Primary           OK      ip-172-31-x-x.eu-west-2.compute.internal
my-cluster-2  Standby (async)   OK      ip-172-31-x-x.eu-west-2.compute.internal
my-cluster-3  Standby (async)   OK      ip-172-31-x-x.eu-west-2.compute.internal

Plugins status
Name                            Version  Status  Reported Operator Capabilities
barman-cloud.cloudnative-pg.io  0.15.1   N/A     Reconciler Hooks, Lifecycle Service, TYPE_INSTANCE_SIDECAR_INJECTION

$ kubectl cnp backup my-cluster -n default --method=plugin --plugin-name=barman-cloud.cloudnative-pg.io
backup/my-cluster-20261008100101 created

$ kubectl get backup -n default
NAME                        AGE     CLUSTER      METHOD   PHASE       ERROR
my-cluster-20261008095914   113s    my-cluster   plugin   completed
my-cluster-20261008100101   7s      my-cluster   plugin   started
my-cluster-backup-1         2m45s   my-cluster   plugin   completed
```

## OpenShift CRC: PG4K through OperatorHub

On OpenShift the script installs PG4K the way EDB documents it: an OLM
Subscription to `cloud-native-postgresql` in `openshift-operators`.

```
Checking CRC status...
  CRC VM:    Running
  OpenShift: Running (v4.22.14)
CRC is running.
Logged in to CRC as kubeadmin @ https://api.crc.testing:6443

OperatorHub package 'cloud-native-postgresql' found -- installing the operator via OLM (EDB's documented OpenShift method).
Subscribing to channel 'stable-v1.30' (OLM installs the newest patch release of that channel).
subscription.operators.coreos.com/cloud-native-postgresql created
Waiting for OLM to install the operator (this can take a few minutes)...
  [..:..:21] waiting for OLM to pick a version...
  [..:..:31] cloud-native-postgresql.v1.30.1: Installing
  [..:..:41] cloud-native-postgresql.v1.30.1: Succeeded
Installed operator: cloud-native-postgresql.v1.30.1
```

Use a normal project for the cluster, not `default`; see
[troubleshooting](troubleshooting.md).

## ROSA and PGD4K

Both were run on an existing ROSA HCP cluster with script 1.0.0 (2026-12-05).

PG4K, installed through OperatorHub, three instances spread over three nodes:

```
$ oc get cluster epas -n postgres-cluster
NAME   AGE    INSTANCES   READY   STATUS                     PRIMARY
epas   4m5s   3           3       Cluster in healthy state   epas-1

$ oc get backup -A
NAMESPACE          NAME                  CLUSTER   METHOD              PHASE
postgres-cluster   epas-20261205153628   epas      barmanObjectStore   completed
```

PGD4K, three data nodes, installed from the manifest:

```
$ oc get pgdgroups -n postgres-cluster
NAME    DATA INSTANCES   WITNESS INSTANCES   PHASE
pgd4k   3                0                   PGDGroup - Healthy

$ oc get cluster -n postgres-cluster
NAME      INSTANCES   READY   STATUS
epas      3           3       Cluster in healthy state
pgd4k-1   1           1       Cluster in healthy state
pgd4k-2   1           1       Cluster in healthy state
pgd4k-3   1           1       Cluster in healthy state
```

PGD4K on Docker, EC2 and CRC has not been run yet.
