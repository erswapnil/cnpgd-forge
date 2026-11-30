# Troubleshooting

## `kubectl cnp` is missing after the run (download blocked or timed out)

The cluster is fine; only the helper command is missing. The installer uses
`/usr/local/bin` if it can, otherwise `~/.local/bin`, and retries with HTTP/1.1.
Install it by hand:

```sh
mkdir -p ~/.local/bin && curl -sSfL --http1.1 https://github.com/EnterpriseDB/kubectl-cnp/raw/main/install.sh | sh -s -- -b ~/.local/bin
export PATH="$HOME/.local/bin:$PATH"
kubectl cnp status <cluster> -n <namespace>
```

For CNPG use `https://github.com/cloudnative-pg/cloudnative-pg/raw/main/hack/install-cnpg-plugin.sh`.

## "does not have Admin rights" for sudo

Expected on managed laptops. The script falls back to `~/.local/bin`; add it to
your PATH (the script prints the line).

## Cluster stuck on "error while interacting with plugins"

The Barman Cloud Plugin is not installed or not ready. The script installs it
from three sources and fails fast if it cannot. Check:

```sh
kubectl get deployment barman-cloud -n <operator-namespace>
kubectl get objectstore -n <cluster-namespace>
```

## OpenShift: initdb pods fail with `exec /controller/manager: Permission denied`

You deployed into a system project such as `default`. Use a normal project
(the script defaults to `postgres-cluster` on OpenShift).

## AWS `ExpiredToken` / `RequestExpired`

Your session credentials expired. Refresh them (`aws sso login` or new keys) and
re-run. Do not paste keys into chat or tickets.

## EC2: security group is full

If the group reached its inbound-rule limit the script creates a dedicated group
and attaches it to the nodes. Reuse that group next time via "Select an existing
security group" and search for its name.

## Docker and kubectl point to different clusters

The script prints `kubectl config use-context kind-<name>` at the end. Run it in
any new terminal. On EC2 use `export KUBECONFIG=<path printed by the script>`.
