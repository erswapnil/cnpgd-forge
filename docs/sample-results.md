# Sample results

What a successful run looks like. Outputs are trimmed and sanitized: account
IDs, IPs, instance IDs, bucket names and emails are replaced by placeholders.
Your values will differ. Test status per platform is in [testing.md](testing.md).

- [Review screen (before anything is created)](#review-screen)
- [Docker: CNPG with 3 workers](#docker-cnpg-with-3-workers)
- [EC2: PG4K with 3 workers and Barman plugin backups](#ec2-pg4k-with-3-workers)
- [OpenShift CRC: PG4K through OperatorHub](#openshift-crc-pg4k-through-operatorhub)
- [ROSA and PGD4K](#rosa-and-pgd4k)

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

Not yet tested. Samples will be added here once those runs are recorded.
