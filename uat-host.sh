#!/usr/bin/env bash
# A customer-like Linux server for UAT: a Lima VM (real systemd, kernel and
# disks) running PostgreSQL 17 with some data. Lasso itself is left for the
# tester to install, configure and enable, as a customer would.
#
#   ./uat-host.sh create rhel9|debian12|ubuntu24 [suffix]
#   ./uat-host.sh create-pgd       three AlmaLinux 9 VMs in one PGD 5 group
#                                  (EDB_SUBSCRIPTION_TOKEN must be set)
#   ./uat-host.sh shell [suffix]
#   ./uat-host.sh delete [suffix]  delete-pgd removes the three PGD VMs
#   ./uat-host.sh list
#
# VMs are named uat-<tester>[-suffix], the tester being UAT_ID or your Mac
# user, so each tester's servers have their own names in CX Platform.
set -euo pipefail

PG_MAJOR=17
TESTER=$(printf '%s' "${UAT_ID:-$(id -un)}" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//; s/-*$//')
DEFAULT_NAME="uat-${TESTER:?set UAT_ID to your name}"
PGD_NODES="$DEFAULT_NAME-pgd1 $DEFAULT_NAME-pgd2 $DEFAULT_NAME-pgd3"
PGD_GROUP="$DEFAULT_NAME-pgd"

# The VM for an optional suffix: uat-<tester> or uat-<tester>-<suffix>.
vm() { echo "$DEFAULT_NAME${1:+-$1}"; }

usage() {
	sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'
	exit 1
}

need_lima() {
	command -v limactl >/dev/null 2>&1 || {
		echo "Lima is not installed. Install it with: brew install lima" >&2
		exit 1
	}
}

template_for() {
	case "$1" in
	rhel9) echo almalinux-9 ;;
	debian12) echo debian-12 ;;
	ubuntu24) echo ubuntu-24.04 ;;
	*)
		echo "Unknown platform '$1': use rhel9, debian12 or ubuntu24" >&2
		exit 1
		;;
	esac
}

# Runs inside the VM as root: PostgreSQL from the PGDG repository, password
# logins on localhost (what Lasso's lasso role uses), and a pgbench database.
provision() {
	cat <<EOF
set -euo pipefail
PG_MAJOR=$PG_MAJOR
PG_RPM_VERSION=${PG_RPM_VERSION:-}
EOF
	cat <<'EOF'
if command -v dnf >/dev/null 2>&1; then
	dnf install -y -q "https://download.postgresql.org/pub/repos/yum/reporpms/EL-9-$(uname -m)/pgdg-redhat-repo-latest.noarch.rpm"
	dnf -qy module disable postgresql
	V=${PG_RPM_VERSION:+-$PG_RPM_VERSION}
	dnf install -y -q "postgresql${PG_MAJOR}$V" "postgresql${PG_MAJOR}-libs$V" "postgresql${PG_MAJOR}-server$V" "postgresql${PG_MAJOR}-contrib$V"
	"/usr/pgsql-${PG_MAJOR}/bin/postgresql-${PG_MAJOR}-setup" initdb
	HBA="/var/lib/pgsql/${PG_MAJOR}/data/pg_hba.conf"
	SERVICE="postgresql-${PG_MAJOR}"
	BIN="/usr/pgsql-${PG_MAJOR}/bin"
else
	export DEBIAN_FRONTEND=noninteractive
	apt-get update -qq
	apt-get install -y -qq postgresql-common curl ca-certificates >/dev/null
	/usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y >/dev/null
	apt-get install -y -qq "postgresql-${PG_MAJOR}" >/dev/null
	HBA="/etc/postgresql/${PG_MAJOR}/main/pg_hba.conf"
	SERVICE="postgresql"
	BIN="/usr/lib/postgresql/${PG_MAJOR}/bin"
fi

# TCP logins from this host take a password.
sed -ri 's/^(host\s+\S+\s+\S+\s+\S+\s+)\S+\s*$/\1scram-sha-256/' "$HBA"
systemctl enable --now "$SERVICE"
systemctl restart "$SERVICE"

EOF
}

# Some data, so sizes, tables and indexes aren't empty.
sample_data() {
	cat <<'EOF'
sudo -u postgres "$BIN/createdb" app
sudo -u postgres "$BIN/pgbench" -i -s 20 -q app
echo
echo "PostgreSQL ${PG_MAJOR} is running (service ${SERVICE}), with an 'app' database."
EOF
}

# Runs inside a PGD VM as root, after provision: the PGD 5 packages, the
# settings BDR needs, trust between the nodes on Lima's network, and this node
# created in database bdrdb.
provision_pgd() {
	cat <<EOF
EDB_SUBSCRIPTION_TOKEN='$EDB_SUBSCRIPTION_TOKEN'
EOF
	cat <<'EOF'
curl -1sLf "https://downloads.enterprisedb.com/$EDB_SUBSCRIPTION_TOKEN/postgres_distributed/setup.rpm.sh" | bash >/dev/null
dnf install -y -q "edb-bdr5-pg${PG_MAJOR}" edb-pgd5-cli
DATA="/var/lib/pgsql/${PG_MAJOR}/data"
cat >>"$DATA/postgresql.conf" <<CONF
listen_addresses = '*'
shared_preload_libraries = 'bdr'
wal_level = logical
track_commit_timestamp = on
max_worker_processes = 16
max_replication_slots = 16
max_wal_senders = 16
CONF
cat >>"$DATA/pg_hba.conf" <<CONF
host all postgres 192.168.104.0/24 trust
host replication postgres 192.168.104.0/24 trust
CONF
systemctl restart "$SERVICE"
sudo -u postgres "$BIN/createdb" bdrdb
sudo -u postgres "$BIN/psql" -q -d bdrdb -c "CREATE EXTENSION bdr" \
	-c "SELECT bdr.create_node('$(hostname -s | sed 's/^lima-//' | tr - _)', 'host=$(hostname -s).internal dbname=bdrdb user=postgres')"
EOF
}

pgd_sql() {
	limactl shell --workdir / "$1" sudo -u postgres "/usr/pgsql-${PG_MAJOR}/bin/psql" -q -d bdrdb -c "$2"
}

cmd="${1:-}"
case "$cmd" in
create)
	[ $# -ge 2 ] || usage
	need_lima
	template=$(template_for "$2")
	name=$(vm "${3:-}")
	# PostgreSQL stays inside the VM: forwarded, it would take the Mac's localhost:5432.
	limactl start --name="$name" --cpus=2 --memory=4 --disk=20 --tty=false \
		--set '.portForwards = [{"guestPort": 5432, "ignore": true}]' "template:$template"
	{ provision; sample_data; } | limactl shell --workdir / "$name" sudo bash -s
	echo "Open a shell on it with: $0 shell${3:+ $3}"
	;;
create-pgd)
	need_lima
	[ -n "${EDB_SUBSCRIPTION_TOKEN:-}" ] || {
		echo "Set EDB_SUBSCRIPTION_TOKEN to your EDB subscription token first." >&2
		exit 1
	}
	# PostgreSQL 17.11 breaks PGD 5.9.5's group creation ("library bdr may not be used as an output plugin").
	PG_RPM_VERSION=17.10
	# Lima's shared network lets the nodes reach each other as lima-<name>.internal.
	for name in $PGD_NODES; do
		limactl start --name="$name" --cpus=2 --memory=3 --disk=15 --tty=false --network=lima:user-v2 \
			--set '.portForwards = [{"guestPort": 5432, "ignore": true}]' template:almalinux-9
		{ provision; provision_pgd; } | limactl shell --workdir / "$name" sudo bash -s
	done
	set -- $PGD_NODES
	pgd_sql "$1" "SELECT bdr.create_node_group('$PGD_GROUP')"
	for name in "$2" "$3"; do
		pgd_sql "$name" "SELECT bdr.join_node_group('host=lima-$1.internal dbname=bdrdb user=postgres')"
		pgd_sql "$name" "SELECT bdr.wait_for_join_completion()"
	done
	limactl shell --workdir / "$1" sudo -u postgres "/usr/pgsql-${PG_MAJOR}/bin/pgbench" -i -s 5 -q bdrdb
	echo
	echo "PGD group $PGD_GROUP is running on $PGD_NODES (database bdrdb)."
	echo "Open a shell on a node with: $0 shell pgd1"
	;;
delete-pgd)
	need_lima
	limactl delete --force $PGD_NODES
	;;
shell)
	need_lima
	name=$(vm "${2:-}")
	# Start in the VM's home: the Mac's folders are mounted read-only.
	limactl shell --workdir "$(limactl shell --workdir / "$name" printenv HOME)" "$name"
	;;
delete)
	need_lima
	limactl delete --force "$(vm "${2:-}")"
	;;
list)
	need_lima
	limactl list
	;;
*) usage ;;
esac
