# Platform guide

All four platforms ask the same questions after the platform step. This page
lists what is different.

## Docker (kind)

1. Checks Docker is running and installs `kind` if missing.
2. Asks for a cluster name and 1 to 7 worker nodes.
3. Creates 1 control-plane plus your workers, or reuses an existing cluster.
4. Installs the operator, the Postgres flavor and the version you chose.
5. Prints copy-paste commands to connect and check.

Tips: give Docker 6 to 8 GB of memory. Pods spread across the worker nodes.
Remove it with `kind delete cluster --name <name>`.

## EC2 (Kubernetes)

1. Asks for the region (default `eu-west-2`) and AWS credentials, then verifies the login.
2. You pick RHEL version, instance type, worker count, key pair, your IP, security group and disk size.
3. Creates 1 control-plane plus N workers, tagged with office hours, `OWNER` and `UserName`.
4. Installs containerd, docker, kubeadm, kubectl and helm, and joins the workers.
5. Saves a kubeconfig, then installs the operator and your cluster.

Tips: SSH and the API are open only to your IP. Public IPs change on stop/start.
Terminate the instances when you finish testing.

## OpenShift CRC

1. Runs `crc status`; if CRC is stopped, asks you to `crc start` and checks again.
2. Logs in as `kubeadmin` automatically.
3. PG4K installs through OperatorHub (OLM); CNPG and PGD4K use their manifests.
4. Deploys Postgres in a project you name.
5. Prints the `oc login` and check commands.

Tips: CRC is single-node, so all instances share it. Do **not** deploy into the
`default` project: pods fail there with `Permission denied` because system
projects do not get an SCC UID assignment. Free disk space matters.

## OpenShift ROSA (testing in progress)

1. Checks `rosa`, `oc` and `aws`, then your Red Hat login (token or browser).
2. Uses an existing ROSA cluster, or creates a hosted-control-plane one.
3. Logs in with user and password, a token, or a cluster-admin created by `rosa`.
4. PG4K via OperatorHub; PGD4K adds cert-manager and an OperatorGroup check.
5. Deploys Postgres and prints the connect commands.

Needs at least 2 compute nodes. Not yet verified on a live ROSA account; test
results will be added to [testing.md](testing.md) and the changelog.
