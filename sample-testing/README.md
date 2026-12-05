# Sample test runs

These are the terminal logs from real runs of `cnpgd-forge`, one per platform, so you can see what the questions and the output look like before you try it yourself. They are lightly edited: anything that identifies a person, an account or a machine was replaced with a placeholder before the files were added here.

| File | Platform | What was installed | Recorded |
| :-- | :-- | :-- | :-- |
| [docker-cnpg.txt](docker-cnpg.txt) | Docker (kind), 3 workers | CNPG, community PostgreSQL, backups to S3 with `barmanObjectStore`, an on-demand backup, and the WAL files in S3 | 2026-10-08 |
| [ec2-pg4k.txt](ec2-pg4k.txt) | EC2 (kubeadm on RHEL 9.4), 3 workers | PG4K with EPAS 18.6, existing key pair and security group, backups through the Barman Cloud Plugin | 2026-10-08 |
| [crc-pg4k.txt](crc-pg4k.txt) | OpenShift CRC | PG4K installed through OperatorHub, EPAS 18.6, backups to S3 | 2026-10-15 |
| [rosa-pg4k.txt](rosa-pg4k.txt) | OpenShift ROSA (HCP) | PG4K 1.30.2 through OperatorHub, EPAS 18.7, three instances, backups to S3, saved configuration | 2026-12-05 |
| [rosa-pg4k-verification.txt](rosa-pg4k-verification.txt) | OpenShift ROSA | The checks run afterwards: cluster state, pod placement, `kubectl cnp status`, a completed backup | 2026-12-05 |
| [rosa-pgd4k.txt](rosa-pgd4k.txt) | OpenShift ROSA (HCP) | PGD4K operator 2.2.0 from its manifest, EPAS 18.7 with PGD 6.5.1, three data nodes, cert-manager | 2026-12-05 |
| [rosa-pgd4k-verification.txt](rosa-pgd4k-verification.txt) | OpenShift ROSA | The checks run afterwards: group health, Raft, node states, and a write on node 1 read back on node 3 | 2026-12-05 |

The Docker, EC2 and CRC logs were recorded in October on builds from before 1.0.0, so a few prompts have changed since (the token link, worker nodes being asked right after the instance type, and the key pair and security group search). The two ROSA runs are from the release build. While I was testing, that build was still labelled 1.1.0, so `rosa-pg4k.txt` starts with a `--version` line that says 1.1.0. It was renumbered 1.0.0 before the first public release, and the version string is the only thing that changed. Each file shows the whole session, from the token prompt to the closing summary, including the review screen.

## What was removed

I replaced the following with placeholders. The placeholders are in angle brackets, for example `<your-bucket>`, so it is clear that something was there.

- The EDB token and the AWS access key, secret key and session token. The script only ever prints them masked, and the masked fragments were replaced too.
- AWS account number, IAM role and session name, and the e-mail address used for the Red Hat login and the OWNER tag.
- The public IP address of the machine I ran it from, and any other public IP address.
- Instance, security group, VPC and subnet IDs, and the names of other people's key pairs and security groups from the long selection lists. Only my own entries and the first two generic ones are kept.
- The S3 bucket name and the path inside it, my key file name, my computer name, my user name and home folder.
- The ROSA cluster name, its API address and the node host names.

Things I kept on purpose because they are not secrets: operator and image versions, public AMI IDs, namespaces, cluster names such as `epas` and `pgd4k`, the Postgres system IDs, WAL file names and timestamps.

## What was not recorded

No cluster-admin password, no `oc login --token` value and no application database password appears in these files. In the PGD4K verification the password is shown as `<app password>`. If you add a log of your own, please read it through once before you share it, because a log copied from a shell can contain more than the script prints.
