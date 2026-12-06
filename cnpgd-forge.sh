#!/usr/bin/env bash
# ============================================================================
# EDB / CloudNativePG interactive installer  (cnpgd-forge)
#
# Installs one of:
#   1] EDB Postgres(R) AI for CloudNativePG(TM) Cluster          (PG4K)
#   2] CloudNativePG(TM)                                          (CNPG)
#   3] EDB Postgres(R) AI for CloudNativePG(TM) Global Cluster    (PGD4K)
#
# Flow:
#   Step 1  EDB Repos 2.0 token  (company / individual) -> masked entry ->
#           list of repositories the token can actually access
#   Step 2  target platform:
#             1] Docker (Kubernetes)   - local kind cluster
#             2] EC2 (Kubernetes)      - RHEL EC2 nodes in eu-west-2 (London) by default or your own region,
#                                        kubeadm cluster built for you
#             3] OpenShift (CRC)       - local OpenShift; CRC must be running
#             4] OpenShift (ROSA)      - Red Hat OpenShift Service on AWS
#           ...and how many worker nodes (default 1, up to 7)
#   Step 3+ operator / operand / namespaces / cluster / backups / kubectl plugin
#   Review -> provision platform -> install operator -> deploy cluster
#
# Tested with: bash 3.2 (macOS default). Requires: kubectl, curl, python3,
# skopeo, jq. Per platform: kind+docker | aws+ssh | crc+oc | rosa+oc+aws.
# Missing tools are installed through Homebrew when it is available.
#
# Test results for every platform are in docs/testing.md. Update the script
# itself with: cnpgd-forge --update (or --check-update to only look).
# ============================================================================

set -u -o pipefail

CNPGD_FORGE_VERSION="1.1.0"
CNPGD_FORGE_RELEASED="2026-12-06"
FORGE_REPO="erswapnil/cnpgd-forge"

# ---------------------------------------------------------------------------
# Self-update (only runs with --update / --check-update; never automatic)
# ---------------------------------------------------------------------------

# forge_ver_gt A B: success when version A is newer than version B (x.y.z).
forge_ver_gt() {
  local IFS=. i x y
  local -a A B
  A=($1); B=($2)
  for i in 0 1 2; do
    x="${A[$i]:-0}"; y="${B[$i]:-0}"
    x="${x%%[!0-9]*}"; y="${y%%[!0-9]*}"
    x="${x:-0}"; y="${y:-0}"
    if [ "$x" -gt "$y" ]; then return 0; fi
    if [ "$x" -lt "$y" ]; then return 1; fi
  done
  return 1
}

# Prints the tag of the latest GitHub release (for example v1.1.0).
forge_latest_tag() {
  local json tag
  json="$(curl -fsSL --connect-timeout 10 --max-time 20 \
          "https://api.github.com/repos/$FORGE_REPO/releases/latest" 2>/dev/null)" || return 1
  tag="$(printf '%s\n' "$json" | sed -nE 's/.*"tag_name"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' | head -1)"
  [ -n "$tag" ] || return 1
  printf '%s' "$tag"
}

# forge_fetch_ref REF DEST: download cnpgd-forge.sh at a tag, falling back to git clone
# because some corporate proxies stall raw.githubusercontent.com.
forge_fetch_ref() {
  local ref="$1" dest="$2" tmp
  if curl -fsSL --connect-timeout 10 --max-time 60 -o "$dest" \
       "https://raw.githubusercontent.com/$FORGE_REPO/$ref/cnpgd-forge.sh" 2>/dev/null; then
    return 0
  fi
  command -v git >/dev/null 2>&1 || return 1
  tmp="$(mktemp -d)" || return 1
  if git clone --depth 1 --quiet --branch "$ref" "https://github.com/$FORGE_REPO.git" "$tmp/r" 2>/dev/null \
     && cp "$tmp/r/cnpgd-forge.sh" "$dest"; then
    rm -rf "$tmp"; return 0
  fi
  rm -rf "$tmp"; return 1
}

# forge_self_update check|apply
forge_self_update() {
  local mode="$1" tag latest self new notes answer
  echo "cnpgd-forge $CNPGD_FORGE_VERSION: checking GitHub for the latest release..."
  if ! tag="$(forge_latest_tag)"; then
    echo "Could not reach GitHub to look up the latest release (network, proxy or rate limit)."
    echo "You can still update by hand:"
    echo "  curl -sSfL https://github.com/$FORGE_REPO/raw/main/install.sh | sh"
    return 1
  fi
  latest="${tag#v}"
  if ! forge_ver_gt "$latest" "$CNPGD_FORGE_VERSION"; then
    echo "You are up to date (latest release is $latest)."
    return 0
  fi
  echo "A newer release is available: $latest (you have $CNPGD_FORGE_VERSION)."
  notes="$(curl -fsSL --connect-timeout 10 --max-time 20 \
           "https://raw.githubusercontent.com/$FORGE_REPO/$tag/CHANGELOG.md" 2>/dev/null \
           | awk -v v="$latest" '$0 ~ "^## \\["v"\\]" {f=1; next} /^## \[/ {f=0} f' \
           | sed '/./,$!d')" || notes=""
  if [ -n "$notes" ]; then
    echo ""
    echo "What is new in $latest:"
    printf '%s\n' "$notes" | sed 's/^/  /'
  fi
  echo ""
  echo "Full history: https://github.com/$FORGE_REPO/blob/main/CHANGELOG.md"
  [ "$mode" = "apply" ] || { echo "Run 'cnpgd-forge --update' to install it."; return 0; }

  self="$0"
  case "$self" in */*) ;; *) self="$(command -v "$self" 2>/dev/null || echo "$self")" ;; esac
  if [ ! -f "$self" ] || [ ! -w "$(dirname "$self")" ]; then
    echo "Cannot replace $self (not a file, or the folder is not writable)."
    echo "Reinstall instead: curl -sSfL https://github.com/$FORGE_REPO/raw/main/install.sh | sh"
    return 1
  fi
  printf 'Replace %s with version %s? [y/N]: ' "$self" "$latest"
  read -r answer || answer=""
  case "$answer" in y|Y|yes|YES) ;; *) echo "Not updated."; return 0 ;; esac

  new="$(mktemp)" || return 1
  if ! forge_fetch_ref "$tag" "$new"; then
    rm -f "$new"; echo "Download failed; nothing was changed."; return 1
  fi
  if ! bash -n "$new" 2>/dev/null \
     || ! grep -q "^CNPGD_FORGE_VERSION=\"$latest\"" "$new"; then
    rm -f "$new"; echo "The downloaded file did not look like release $latest; nothing was changed."; return 1
  fi
  chmod +x "$new"
  if cp "$new" "$self.new" && mv "$self.new" "$self"; then
    rm -f "$new"
    echo "Updated to $latest."
    "$self" --version
    return 0
  fi
  rm -f "$new" "$self.new"
  echo "Could not write $self; nothing was changed."
  return 1
}

# ---------------------------------------------------------------------------
# Official product names
# ---------------------------------------------------------------------------

NAME_PG4K="EDB Postgres® AI for CloudNativePG™ Cluster (PG4K)"
NAME_CNPG="CloudNativePG™ (CNPG)"
NAME_PGD4K="EDB Postgres® AI for CloudNativePG™ Global Cluster (PGD4K)"

# ---------------------------------------------------------------------------
# Command-line switches
# ---------------------------------------------------------------------------

OPERATOR_NAMESPACE_OVERRIDE=""
DRY_RUN="no"
CONFIG_FILE=""
SAVE_CONFIG="yes"
REPLAY_BACKUP="no"
while [ $# -gt 0 ]; do
  case "$1" in
    --config|--from-config)
      CONFIG_FILE="${2:-}"
      [ -n "$CONFIG_FILE" ] || { echo "--config needs a file name"; exit 1; }
      shift 2
      ;;
    --config=*|--from-config=*)
      CONFIG_FILE="${1#*=}"
      shift
      ;;
    --no-save-config)
      SAVE_CONFIG="no"
      shift
      ;;
    --operator-namespace)
      OPERATOR_NAMESPACE_OVERRIDE="${2:-}"
      shift 2
      ;;
    --operator-namespace=*)
      OPERATOR_NAMESPACE_OVERRIDE="${1#*=}"
      shift
      ;;
    --dry-run)
      DRY_RUN="yes"
      shift
      ;;
    --update|--self-update)
      forge_self_update apply
      exit $?
      ;;
    --check-update)
      forge_self_update check
      exit $?
      ;;
    -v|--version|version)
      echo "cnpgd-forge version $CNPGD_FORGE_VERSION (released $CNPGD_FORGE_RELEASED)"
      if command -v shasum >/dev/null 2>&1; then
        echo "SHA256:  $(shasum -a 256 "$0" | cut -d' ' -f1)"
      elif command -v sha256sum >/dev/null 2>&1; then
        echo "SHA256:  $(sha256sum "$0" | cut -d' ' -f1)"
      fi
      exit 0
      ;;
    -h|--help)
      echo "Usage: $(basename "$0") [--operator-namespace <namespace>] [--dry-run] [--config <file>] [--no-save-config] [--version] [--check-update] [--update]"
      echo "  -v, --version         Print the script version and its SHA-256."
      echo "  -h, --help            Show this help."
      echo "  --check-update        Look up the latest GitHub release and show what is new (changes nothing)."
      echo "  --update              Same, then asks before replacing this script with the latest release."
      echo "  --config <file>       Re-create a setup from a saved configuration file (<cluster>-<platform>.cnpgd,"
      echo "                        written next to where you run this after every setup). Secrets are never"
      echo "                        saved, so you are asked for the token and credentials again, and whether to"
      echo "                        keep the same cluster name and backup location."
      echo "  --no-save-config      Do not write the configuration file."
      echo "  --operator-namespace  Install the operator into this namespace instead of"
      echo "                        the documented default (postgresql-operator-system /"
      echo "                        cnpg-system / pgd-operator-system). You'll be asked"
      echo "                        interactively if this isn't passed."
      echo "  --dry-run             Same questions and review, but the final prompt says nothing has"
      echo "                        been created yet; answer 1] to set it up with the same answers."
      echo ""
      echo "Environment overrides:"
      echo "  EC2_TAG_KEY   Use this as the EC2 tag KEY for the office-hours choice"
      echo "                (value = india-office-hours / aus-office-hours / emea-office-hours)."
      echo "                Default: the choice itself is the tag key, value 'true'."
      echo "  K8S_MINOR     Kubernetes minor version for EC2 nodes, e.g. v1.33"
      echo "                (default: latest stable)."
      exit 0
      ;;
    *)
      echo "Unknown argument: $1"
      exit 1
      ;;
  esac
done

# ---------------------------------------------------------------------------
# Preflight
# ---------------------------------------------------------------------------

have() { command -v "$1" >/dev/null 2>&1; }

die() { echo "ERROR: $*" >&2; exit 1; }

brew_install_or_die() {
  local cmd="$1" pkg="$2"
  if have "$cmd"; then return 0; fi
  if have brew; then
    echo "Installing missing dependency: $pkg (via Homebrew)..."
    brew install "$pkg" || { echo "Failed to install $pkg. Install it manually and re-run."; exit 1; }
  else
    echo "Missing required command: $cmd (Homebrew not found to auto-install $pkg)."
    echo "Install it manually, then re-run this script."
    exit 1
  fi
}

echo "== Checking prerequisites =="
brew_install_or_die kubectl kubernetes-cli
brew_install_or_die skopeo skopeo
brew_install_or_die jq jq
brew_install_or_die curl curl
brew_install_or_die python3 python3
python3 -c "import yaml" 2>/dev/null || pip3 install --user pyyaml >/dev/null 2>&1 || pip3 install --break-system-packages pyyaml >/dev/null 2>&1

WORKDIR="$(mktemp -d /tmp/edb-installer.XXXXXX)"
echo "Working directory: $WORKDIR"

# ---------------------------------------------------------------------------
# Small interactive helpers
# ---------------------------------------------------------------------------

banner() {
  echo ""
  echo "=================================================================="
  echo " $1"
  echo "=================================================================="
}

ask() { # ask "prompt" default_value -> echoes result
  local prompt="$1" default="${2:-}" ans
  if [ -n "$default" ]; then
    read -r -p "$prompt [$default]: " ans
    echo "${ans:-$default}"
  else
    read -r -p "$prompt: " ans
    echo "$ans"
  fi
}

# Secrets are read with echo off, so nothing is shown while typing/pasting.
# Callers then print mask_secret / mask_full so the user sees a redacted
# confirmation that something was received.
ask_secret() {
  local prompt="$1"
  echo -n "$prompt: " >&2

  # A plain `read -s` relies on the terminal's canonical-mode line buffer,
  # which macOS/most tty drivers cap around ~1024 bytes per line. Long
  # secrets (AWS STS session tokens especially, often 700-1700+ chars) can
  # blow past that on paste -- the trailing Enter gets silently dropped
  # along with the excess text, and `read` then hangs forever waiting for
  # a newline that never arrives. Reading one raw byte at a time with
  # canonical mode off avoids that per-line cap.
  local ans="" char old_stty=""
  if old_stty="$(stty -g 2>/dev/null)"; then
    stty -echo -icanon time 0 min 1 2>/dev/null
    while IFS= read -r -n 1 char; do
      [ -z "$char" ] && break
      if [ "$char" = $'\x7f' ] || [ "$char" = $'\b' ]; then
        if [ -n "$ans" ]; then
          [ "${#ans}" -le 40 ] && printf '\b \b' >&2
          ans="${ans%?}"        # backspace
        fi
        continue
      fi
      ans="${ans}${char}"
      [ "${#ans}" -le 40 ] && printf '*' >&2   # one * per character (capped at 40 on screen)
    done
    stty "$old_stty" 2>/dev/null
  else
    read -r -s ans
    local shown=${#ans}; [ "$shown" -gt 40 ] && shown=40
    [ "$shown" -gt 0 ] && printf '%*s' "$shown" '' | tr ' ' '*' >&2
  fi
  echo "" >&2

  # Safety net: some terminals wrap a pasted block in invisible "bracketed
  # paste" markers (ESC[200~ ... ESC[201~). Strip them if present.
  ans="${ans//$'\e[200~'/}"
  ans="${ans//$'\e[201~'/}"

  echo "$ans"
}

# mask_secret "value"  -> abcd********wxyz   (first 4 + stars + last 4)
# Used for identifiers / tokens where a hint of the value is useful.
mask_secret() {
  local s="$1" n=${#1} mid
  if [ "$n" -le 8 ]; then
    printf '%*s' "$n" '' | tr ' ' '*'
  else
    mid=$((n-8)); [ "$mid" -gt 24 ] && mid=24
    printf '%s%s%s' "${s:0:4}" "$(printf '%*s' "$mid" '' | tr ' ' '*')" "${s: -4}"
  fi
}

# mask_full "value" -> ******************** (nothing of the value is revealed)
mask_full() {
  local n=${#1}
  [ "$n" -gt 24 ] && n=24
  [ "$n" -lt 8 ] && n=8
  printf '%*s' "$n" '' | tr ' ' '*'
}

# choose_from_menu "Title" opt1 opt2 opt3 ... -> sets CHOSEN_INDEX (1-based) and CHOSEN_LABEL
# Set MENU_DEFAULT=<n> in front of the call to make Enter pick option n.
choose_from_menu() {
  local title="$1"; shift
  local -a opts=("$@")
  local def="${MENU_DEFAULT:-}"
  echo ""
  echo "$title"
  local i=1 o
  for o in "${opts[@]}"; do
    if [ "$i" = "$def" ]; then
      echo "  ${i}] ${o} (default)"
    else
      echo "  ${i}] ${o}"
    fi
    i=$((i+1))
  done
  local sel prompt="Enter choice (1-${#opts[@]})"
  [ -n "$def" ] && prompt="$prompt [$def]"
  while true; do
    read -r -p "$prompt: " sel || die "Input closed."
    if [ -z "$sel" ] && [ -n "$def" ]; then sel="$def"; fi
    if [ "$sel" -ge 1 ] 2>/dev/null && [ "$sel" -le "${#opts[@]}" ] 2>/dev/null; then
      CHOSEN_INDEX="$sel"
      CHOSEN_LABEL="${opts[$((sel-1))]}"
      return 0
    fi
    echo "Invalid choice, try again."
  done
}

# choose_from_list "Title" file_with_one_item_per_line -> sets CHOSEN_ITEM
# The last numbered option lets the user type a value by hand.
choose_from_list() {
  local title="$1" file="$2"
  local -a items=()
  local line
  while IFS= read -r line; do
    [ -n "$line" ] && items+=("$line")
  done < "$file"

  if [ "${#items[@]}" -eq 0 ]; then
    echo "No versions could be listed automatically."
    CHOSEN_ITEM="$(ask "Enter the version/tag manually")"
    return 0
  fi

  local shown=40
  [ "${#items[@]}" -lt "$shown" ] && shown="${#items[@]}"
  local manual=$((shown+1))

  echo ""
  echo "$title"
  local i=1
  for line in "${items[@]}"; do
    [ "$i" -gt "$shown" ] && break
    echo "  ${i}] $line"
    i=$((i+1))
  done
  echo "  ${manual}] Enter a version/tag manually"
  local sel
  while true; do
    read -r -p "Enter choice (1-${manual}): " sel || die "Input closed."
    if [ "$sel" = "$manual" ]; then
      CHOSEN_ITEM="$(ask "Enter the version/tag")"
      return 0
    fi
    if [ "$sel" -ge 1 ] 2>/dev/null && [ "$sel" -le "$shown" ] 2>/dev/null; then
      CHOSEN_ITEM="${items[$((sel-1))]}"
      return 0
    fi
    echo "Invalid choice, try again."
  done
}

# choose_operand_version file_with_all_tags -> sets OPERAND_VERSION
# Operand repos carry many flavor-suffixed tags per major (ubi8/ubi9,
# -minimal, -postgis, plain "14" vs "14.23", etc). Listing all of them
# flat and capping at N hides newer majors entirely. Pick the major
# version first, then show every tag within it.
choose_operand_version() {
  local file="$1"
  local majors_file="$WORKDIR/majors.txt"
  grep -oE '^[0-9]+' "$file" | sort -un -r > "$majors_file"

  if [ ! -s "$majors_file" ]; then
    choose_from_list "Available versions:" "$file"
    OPERAND_VERSION="$CHOSEN_ITEM"
    return 0
  fi

  local -a majors=()
  local m
  while IFS= read -r m; do majors+=("$m"); done < "$majors_file"

  local manual=$(( ${#majors[@]} + 1 ))
  echo ""
  echo "Available major versions:"
  local i=1
  for m in "${majors[@]}"; do
    echo "  ${i}] $m"
    i=$((i+1))
  done
  echo "  ${manual}] Enter a version/tag manually"
  local sel chosen_major=""
  while true; do
    read -r -p "Enter choice (1-${manual}): " sel || die "Input closed."
    if [ "$sel" = "$manual" ]; then
      OPERAND_VERSION="$(ask "Enter the version/tag")"
      return 0
    fi
    if [ "$sel" -ge 1 ] 2>/dev/null && [ "$sel" -le "${#majors[@]}" ] 2>/dev/null; then
      chosen_major="${majors[$((sel-1))]}"
      break
    fi
    echo "Invalid choice, try again."
  done

  grep -E "^${chosen_major}([^0-9]|\$)" "$file" | sort -V -r > "$WORKDIR/major_filtered.txt"
  choose_from_list "Available ${chosen_major}.x tags:" "$WORKDIR/major_filtered.txt"
  OPERAND_VERSION="$CHOSEN_ITEM"
}

# search_pick "title" "what" item... -> sets SEARCH_INDEX (1-based position in the ORIGINAL list)
# Asks for a search text first (case-insensitive, matches anywhere); empty text lists everything.
search_pick() {
  local title="$1" what="$2"; shift 2
  local -a all=("$@") m_idx=() m_lbl=()
  local q i total="${#all[@]}"
  while true; do
    echo ""
    echo "$total $what available."
    q="$(ask "Search $what by text (e.g. swap) -- leave empty to list all")"
    m_idx=(); m_lbl=()
    for ((i=0; i<total; i++)); do
      if [ -z "$q" ] || printf '%s\n' "${all[$i]}" | grep -qiF -- "$q"; then
        m_idx+=("$i"); m_lbl+=("${all[$i]}")
      fi
    done
    if [ "${#m_idx[@]}" -eq 0 ]; then
      echo "Nothing matches '$q'. Try again."
      continue
    fi
    if [ -n "$q" ]; then
      choose_from_menu "${#m_idx[@]} match(es) for '$q':" "${m_lbl[@]}" "Search again"
    else
      choose_from_menu "$title" "${m_lbl[@]}" "Search again"
    fi
    [ "$CHOSEN_INDEX" -gt "${#m_idx[@]}" ] && continue
    SEARCH_INDEX=$(( ${m_idx[$((CHOSEN_INDEX-1))]} + 1 ))
    return 0
  done
}

# choose_worker_nodes -> sets WORKER_NODES (1-7, default 1)
choose_worker_nodes() {
  MENU_DEFAULT=1 choose_from_menu "How many worker nodes do you want?" \
    "1 worker node" "2 worker nodes" "3 worker nodes" "4 worker nodes" \
    "5 worker nodes" "6 worker nodes" "7 worker nodes"
  WORKER_NODES="$CHOSEN_INDEX"
}

list_tags() { # list_tags repo public(yes/no) sort(asc/desc) [semver_only]  -> writes to $WORKDIR/tags.txt
  local repo="$1" public="$2" order="$3" semver_only="${4:-no}"
  local raw="$WORKDIR/raw_tags.json"
  if [ "$public" = "yes" ]; then
    skopeo list-tags "docker://${repo}" >"$raw" 2>"$WORKDIR/tags.err"
  else
    skopeo list-tags --creds="k8s:${EDB_SUBSCRIPTION_TOKEN}" "docker://${repo}" >"$raw" 2>"$WORKDIR/tags.err"
  fi
  local filtered="$WORKDIR/filtered_tags.txt"
  jq -r '.Tags[]' "$raw" 2>/dev/null > "$filtered"
  if [ "$semver_only" = "yes" ]; then
    grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' "$filtered" > "$WORKDIR/semver_tags.txt" || true
    [ -s "$WORKDIR/semver_tags.txt" ] && filtered="$WORKDIR/semver_tags.txt"
  fi
  if [ "$order" = "asc" ]; then
    sort -V "$filtered" > "$WORKDIR/tags.txt"
  else
    sort -V -r "$filtered" > "$WORKDIR/tags.txt"
  fi
  if [ ! -s "$WORKDIR/tags.txt" ]; then
    echo "(could not list tags for ${repo} automatically -- check your token / network)"
    cat "$WORKDIR/tags.err" 2>/dev/null
  fi
}

# ---------------------------------------------------------------------------
# Repository access probing (used by Step 1, and again when choosing the
# operator / operand so an individual token can't walk into a "pull denied")
# ---------------------------------------------------------------------------

TOKEN_CHECK_BYPASS="no"     # set to yes if the user continues despite a failed check
ACCESS_CACHE="$WORKDIR/access.cache"
: > "$ACCESS_CACHE"

# Every image repository this installer can pull from:
#   "Description|repository|public(yes/no)"
KNOWN_REPOS=(
  "PG4K operator|docker.enterprisedb.com/k8s/edb-postgres-for-cloudnativepg|no"
  "PGD4K operator|docker.enterprisedb.com/k8s/edb-postgres-for-cloudnativepg-global-cluster|no"
  "EDB Postgres Advanced Server (EPAS)|docker.enterprisedb.com/k8s/edb-postgres-advanced|no"
  "EDB Postgres Advanced Server (EPAS) for PGD|docker.enterprisedb.com/k8s/edb-postgres-advanced-pgd|no"
  "PostgreSQL (EDB build)|docker.enterprisedb.com/k8s/postgresql|no"
  "PostgreSQL (EDB build) for PGD|docker.enterprisedb.com/k8s/postgresql-pgd|no"
  "EDB Postgres Extended Server (PGE)|docker.enterprisedb.com/k8s/edb-postgres-extended|no"
  "EDB Postgres Extended Server (PGE) for PGD|docker.enterprisedb.com/k8s/edb-postgres-extended-pgd|no"
  "CloudNativePG operator (community)|ghcr.io/cloudnative-pg/cloudnative-pg|yes"
  "PostgreSQL (community operand)|ghcr.io/cloudnative-pg/postgresql|yes"
)

# probe_repo repo public -> 0 if reachable with the current token
probe_repo() {
  local repo="$1" public="$2"
  if [ "$public" = "yes" ]; then
    skopeo --command-timeout 90s list-tags --retry-times 2 "docker://${repo}" >/dev/null 2>&1
  else
    skopeo --command-timeout 90s list-tags --retry-times 2 --creds="k8s:${EDB_SUBSCRIPTION_TOKEN}" "docker://${repo}" >/dev/null 2>&1
  fi
}

# repo_has_access repo public -> 0 if accessible (cached)
repo_has_access() {
  local repo="$1" public="$2" hit
  [ "$TOKEN_CHECK_BYPASS" = "yes" ] && return 0
  hit="$(grep -F "$repo|" "$ACCESS_CACHE" 2>/dev/null | head -1)"
  if [ -z "$hit" ]; then
    if probe_repo "$repo" "$public"; then hit="$repo|ok"; else hit="$repo|no"; fi
    echo "$hit" >> "$ACCESS_CACHE"
  fi
  [ "${hit##*|}" = "ok" ]
}

# list_accessible_repos -> prints a table; sets ACCESS_OK_COUNT / ACCESS_TOTAL
list_accessible_repos() {
  ACCESS_OK_COUNT=0
  ACCESS_TOTAL=0
  : > "$ACCESS_CACHE"
  echo ""
  echo "Checking which repositories this token can access (one by one, this can take a minute)..."
  echo ""
  printf '  %-46s %s\n' "REPOSITORY" "ACCESS"
  printf '  %-46s %s\n' "----------------------------------------------" "-----------"
  local entry desc repo public status
  # One at a time, printing each result as soon as it is known. (Checking them
  # in parallel gave false "NO ACCESS" results when the registries throttled.)
  for entry in "${KNOWN_REPOS[@]}"; do
    desc="${entry%%|*}"
    repo="${entry#*|}"; repo="${repo%%|*}"
    public="${entry##*|}"
    ACCESS_TOTAL=$((ACCESS_TOTAL+1))
    printf '  %-46s ' "$desc"
    if repo_has_access "$repo" "$public"; then
      status="accessible"
      ACCESS_OK_COUNT=$((ACCESS_OK_COUNT+1))
    else
      status="NO ACCESS"
    fi
    printf '%s\n' "$status"
    [ "$public" = "no" ] && printf '      %s\n' "${repo#docker.enterprisedb.com/}"
  done
  echo ""
  echo "This token can access $ACCESS_OK_COUNT of $ACCESS_TOTAL repositories (public community repos are always reachable)."
}

# ---------------------------------------------------------------------------
# Step 1: EDB Repos 2.0 token
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# AWS helpers (EC2 and ROSA flows)
#
# Credentials are kept in shell variables and handed to each aws/rosa call
# through `env`, so they never leak into your normal shell or ~/.aws files.
# ---------------------------------------------------------------------------

AWS_REGION="eu-west-2"        # default: London (changeable at the region prompt)
AWS_REGION_LABEL="eu-west-2 (London)"
AWS_REGION_CHOSEN="no"

pick_aws_region() {
  [ "$AWS_REGION_CHOSEN" = "yes" ] && return 0
  MENU_DEFAULT=1 choose_from_menu "Which AWS region?" \
    "eu-west-2 (London)" \
    "Another region (customer's region)"
  if [ "$CHOSEN_INDEX" = "2" ]; then
    while true; do
      AWS_REGION="$(ask "Region code (e.g. us-east-1, eu-central-1, ap-south-1)")"
      if echo "$AWS_REGION" | grep -Eq '^[a-z]{2}(-[a-z]+)+-[0-9]$'; then break; fi
      echo "That doesn't look like an AWS region code."
    done
    AWS_REGION_LABEL="$AWS_REGION"
  else
    AWS_REGION="eu-west-2"; AWS_REGION_LABEL="eu-west-2 (London)"
  fi
  AWS_REGION_CHOSEN="yes"
  echo "Region: $AWS_REGION_LABEL"
}
AWS_AK=""; AWS_SK=""; AWS_ST=""; AWS_ACCOUNT=""; AWS_ARN=""
AWS_CREDS_SET="no"

awsc() {
  env -u AWS_PROFILE -u AWS_DEFAULT_PROFILE -u AWS_SESSION_TOKEN \
    AWS_ACCESS_KEY_ID="$AWS_AK" AWS_SECRET_ACCESS_KEY="$AWS_SK" \
    ${AWS_ST:+AWS_SESSION_TOKEN="$AWS_ST"} \
    AWS_DEFAULT_REGION="$AWS_REGION" AWS_PAGER="" \
    aws --region "$AWS_REGION" "$@"
}

rosac() {
  env -u AWS_PROFILE -u AWS_DEFAULT_PROFILE -u AWS_SESSION_TOKEN \
    AWS_ACCESS_KEY_ID="$AWS_AK" AWS_SECRET_ACCESS_KEY="$AWS_SK" \
    ${AWS_ST:+AWS_SESSION_TOKEN="$AWS_ST"} \
    AWS_DEFAULT_REGION="$AWS_REGION" AWS_PAGER="" \
    rosa "$@"
}

collect_aws_credentials() {
  local ident
  pick_aws_region
  while true; do
    echo ""
    echo "Enter your AWS credentials for $AWS_REGION_LABEL (pasted text shows as *)."
    AWS_AK="$(ask_secret "AWS access key ID")"
    echo "  Access key ID received:     $(mask_secret "$AWS_AK")"
    AWS_SK="$(ask_secret "AWS secret access key")"
    echo "  Secret access key received: $(mask_full "$AWS_SK")  (${#AWS_SK} characters)"
    AWS_ST="$(ask_secret "AWS session token (leave empty for long-term IAM user keys)")"
    if [ -n "$AWS_ST" ]; then
      echo "  Session token received:     $(mask_secret "$AWS_ST")  (${#AWS_ST} characters)"
    else
      echo "  (no session token entered)"
    fi

    if [ -z "$AWS_AK" ] || [ -z "$AWS_SK" ]; then
      echo "Access key ID and secret access key are both required."
      continue
    fi
    if [ "${AWS_AK#ASIA}" != "$AWS_AK" ] && [ -z "$AWS_ST" ]; then
      echo "This access key starts with ASIA (temporary STS credentials), which always"
      echo "needs a session token. Please enter all three values again."
      continue
    fi

    echo "Verifying credentials with AWS STS..."
    if ident="$(awsc sts get-caller-identity --output json 2>"$WORKDIR/sts.err")"; then
      AWS_ACCOUNT="$(echo "$ident" | jq -r .Account)"
      AWS_ARN="$(echo "$ident" | jq -r .Arn)"
      echo "Login OK -- account $AWS_ACCOUNT as $AWS_ARN"
      AWS_CREDS_SET="yes"
      return 0
    fi
    echo "AWS login failed:"
    sed 's/^/  /' "$WORKDIR/sts.err"
    choose_from_menu "What would you like to do?" "Re-enter the credentials" "Exit"
    [ "$CHOSEN_INDEX" = "2" ] && exit 1
  done
}

# ---------------------------------------------------------------------------
# EC2 (Kubernetes): interactive collection.  Read-only AWS calls only --
# nothing is created until you confirm the review summary.
# ---------------------------------------------------------------------------

EC2_TYPE_LIST="t2.small t2.medium t2.large t3.medium t3.large t3.xlarge m5.large m5.xlarge"

ec2_type_specs() { # echoes "vCPUs memGiB"
  case "$1" in
    t2.small)   echo "1 2" ;;
    t2.medium)  echo "2 4" ;;
    t2.large)   echo "2 8" ;;
    t3.medium)  echo "2 4" ;;
    t3.large)   echo "2 8" ;;
    t3.xlarge)  echo "4 16" ;;
    m5.large)   echo "2 8" ;;
    m5.xlarge)  echo "4 16" ;;
    *)          echo "0 0" ;;
  esac
}

ec2_pick_rhel() {
  echo ""
  echo "Looking up available RHEL images in $AWS_REGION ..."
  local json tsv v id d
  json="$(awsc ec2 describe-images --owners 309956199498 \
      --filters "Name=name,Values=RHEL-*_HVM-*-x86_64-*-Hourly2-GP3" "Name=state,Values=available" \
      --query 'Images[].{n:Name,id:ImageId,d:CreationDate}' --output json 2>"$WORKDIR/ami.err")" \
    || { sed 's/^/  /' "$WORKDIR/ami.err"; die "Could not list RHEL images (check the credentials' EC2 permissions)."; }

  tsv="$(printf '%s' "$json" | jq -r '
      map(select(.n | test("^RHEL-[0-9]+\\.[0-9]+\\.[0-9]+_HVM-")))
    | map(. + {v: (.n | capture("^RHEL-(?<v>[0-9]+\\.[0-9]+)").v)})
    | map(select((.v | split(".")[0] | tonumber) >= 8))
    | group_by(.v) | map(max_by(.d))
    | sort_by(.v | split(".") | map(tonumber)) | reverse
    | .[] | [.v, .id, .d[0:10]] | @tsv')"

  RHEL_VERS=(); RHEL_AMIS=()
  local -a labels=()
  while IFS=$'\t' read -r v id d; do
    [ -z "$v" ] && continue
    RHEL_VERS+=("$v"); RHEL_AMIS+=("$id")
    labels+=("RHEL $v   ($id, built $d)")
    [ "${#RHEL_VERS[@]}" -ge 8 ] && break
  done <<< "$tsv"

  [ "${#RHEL_VERS[@]}" -gt 0 ] || die "No RHEL 8+ images were found in $AWS_REGION."
  choose_from_menu "Which RHEL version do you want to use?" "${labels[@]}"
  EC2_RHEL_VERSION="${RHEL_VERS[$((CHOSEN_INDEX-1))]}"
  EC2_AMI="${RHEL_AMIS[$((CHOSEN_INDEX-1))]}"
  EC2_ROOT_DEV="$(awsc ec2 describe-images --image-ids "$EC2_AMI" --query 'Images[0].RootDeviceName' --output text 2>/dev/null)"
  [ -n "$EC2_ROOT_DEV" ] && [ "$EC2_ROOT_DEV" != "None" ] || EC2_ROOT_DEV="/dev/sda1"
  echo "Selected: RHEL $EC2_RHEL_VERSION ($EC2_AMI)"
}

ec2_pick_type() {
  local offered t specs vc gib
  offered="$(awsc ec2 describe-instance-type-offerings --location-type region \
      --filters "Name=instance-type,Values=$(echo "$EC2_TYPE_LIST" | tr ' ' ',')" \
      --query 'InstanceTypeOfferings[].InstanceType' --output text 2>/dev/null)"
  local -a types=() labels=()
  for t in $EC2_TYPE_LIST; do
    if [ -n "$offered" ] && ! echo " $offered " | tr '\t' ' ' | grep -q " $t "; then continue; fi
    specs="$(ec2_type_specs "$t")"; vc="${specs% *}"; gib="${specs#* }"
    types+=("$t"); labels+=("$t   (${vc} vCPU, ${gib} GiB RAM)")
  done
  labels+=("Other (type an instance type)")

  choose_from_menu "Which instance type should the nodes use?" "${labels[@]}"
  if [ "$CHOSEN_INDEX" -gt "${#types[@]}" ]; then
    while true; do
      EC2_INSTANCE_TYPE="$(ask "Instance type (e.g. m5.2xlarge)")"
      specs="$(awsc ec2 describe-instance-types --instance-types "$EC2_INSTANCE_TYPE" \
          --query 'InstanceTypes[0].[VCpuInfo.DefaultVCpus,MemoryInfo.SizeInMiB]' --output text 2>/dev/null)"
      if [ -n "$specs" ]; then
        EC2_VCPU="$(echo "$specs" | awk '{print $1}')"
        EC2_MEM_MIB="$(echo "$specs" | awk '{print $2}')"
        break
      fi
      echo "'$EC2_INSTANCE_TYPE' is not a valid instance type in $AWS_REGION. Try again."
    done
  else
    EC2_INSTANCE_TYPE="${types[$((CHOSEN_INDEX-1))]}"
    specs="$(ec2_type_specs "$EC2_INSTANCE_TYPE")"
    EC2_VCPU="${specs% *}"
    EC2_MEM_MIB=$(( ${specs#* } * 1024 ))
  fi
  echo "Selected instance type: $EC2_INSTANCE_TYPE (${EC2_VCPU} vCPU, ${EC2_MEM_MIB} MiB)"

  EC2_KUBEADM_IGNORE=""
  if [ "$EC2_VCPU" -lt 2 ] 2>/dev/null; then
    EC2_KUBEADM_IGNORE="NumCPU"
    echo "NOTE: kubeadm wants at least 2 vCPUs. This type has $EC2_VCPU, so the NumCPU pre-flight"
    echo "      check will be skipped. Expect it to be slow; t2.medium or larger is recommended."
  fi
}

ec2_pick_pem_path() { # ec2_pick_pem_path [key-name] -> sets EC2_PEM_PATH (looks in common places first)
  local kn="${1:-}" p c guess=""
  if [ -n "$kn" ]; then
    for c in "$HOME/.ssh/$kn.pem" "$HOME/.ssh/$kn" "$HOME/$kn.pem" "$HOME/Downloads/$kn.pem" \
             "$HOME/Desktop/$kn.pem" "$PWD/$kn.pem" "$HOME/Documents/$kn.pem"; do
      if [ -f "$c" ]; then guess="$c"; break; fi
    done
  fi
  while true; do
    if [ -n "$guess" ]; then
      p="$(ask "Private key file for '$kn' (press Enter to use the one found)" "$guess")"
    else
      [ -n "$kn" ] && echo "Could not find the private key for '$kn' in the usual places."
      p="$(ask "Exact path to the private key file (e.g. ~/.ssh/xxxxx.pem)")"
    fi
    p="${p/#\~/$HOME}"
    if [ -f "$p" ]; then
      EC2_PEM_PATH="$p"
      chmod 400 "$EC2_PEM_PATH" 2>/dev/null || true
      return 0
    fi
    echo "File not found: $p"
    guess=""
  done
}

ec2_pick_key_and_ip() {
  local ip names n
  echo ""
  echo "Detecting this machine's public IP (used to allow SSH / kubectl access only from here)..."
  ip="$(curl -s --max-time 8 https://checkip.amazonaws.com 2>/dev/null | tr -d '[:space:]')"
  if echo "$ip" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "Your public IP: $ip"
    choose_from_menu "Allow SSH (22) and the Kubernetes API (6443) from:" \
      "$ip/32 (this machine only)" \
      "A different CIDR (I'll type it)"
    if [ "$CHOSEN_INDEX" = "1" ]; then EC2_ACCESS_CIDR="$ip/32"; else EC2_ACCESS_CIDR=""; fi
  else
    echo "Could not detect your public IP automatically."
    EC2_ACCESS_CIDR=""
  fi
  while [ -z "$EC2_ACCESS_CIDR" ]; do
    n="$(ask "CIDR to allow (e.g. 203.0.113.7/32)")"
    if echo "$n" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+$'; then
      EC2_ACCESS_CIDR="$n"
    else
      echo "That doesn't look like a CIDR."
    fi
  done
  if [ "$EC2_ACCESS_CIDR" = "0.0.0.0/0" ]; then
    echo "WARNING: 0.0.0.0/0 opens SSH and the Kubernetes API to the whole internet."
  fi

  # --- key pair -----------------------------------------------------------
  choose_from_menu "Key pair for logging in to the nodes:" \
    "Create a new key pair (saved to ~/.ssh)" \
    "Use an existing key pair in $AWS_REGION"
  if [ "$CHOSEN_INDEX" = "2" ]; then
    names="$(awsc ec2 describe-key-pairs --query 'KeyPairs[].KeyName' --output text 2>/dev/null)"
    local -a kp=()
    for n in $names; do kp+=("$n"); done
    if [ "${#kp[@]}" -eq 0 ]; then
      echo "No key pairs exist in $AWS_REGION yet -- a new one will be created."
      EC2_KEY_MODE="new"
    else
      search_pick "Existing key pairs in $AWS_REGION:" "key pairs" "${kp[@]}"
      EC2_KEY_MODE="existing"
      EC2_KEY_NAME="${kp[$((SEARCH_INDEX-1))]}"
      ec2_pick_pem_path "$EC2_KEY_NAME"
    fi
  else
    EC2_KEY_MODE="new"
  fi
  if [ "$EC2_KEY_MODE" = "new" ]; then
    while true; do
      EC2_KEY_NAME="$(ask "Name for the new key pair" "${EC2_PREFIX}-key")"
      if awsc ec2 describe-key-pairs --key-names "$EC2_KEY_NAME" >/dev/null 2>&1; then
        echo "A key pair named '$EC2_KEY_NAME' already exists -- pick another name."
        continue
      fi
      EC2_PEM_PATH="$HOME/.ssh/${EC2_KEY_NAME}.pem"
      if [ -e "$EC2_PEM_PATH" ]; then
        echo "$EC2_PEM_PATH already exists -- pick another name."
        continue
      fi
      break
    done
    echo "The private key will be saved to: $EC2_PEM_PATH"
  fi
}

ec2_pick_sg() {
  EC2_VPC_ID="$(awsc ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text 2>/dev/null)"
  if [ -z "$EC2_VPC_ID" ] || [ "$EC2_VPC_ID" = "None" ]; then
    die "No default VPC in $AWS_REGION. Create one first: aws ec2 create-default-vpc --region $AWS_REGION"
  fi

  local tsv gid gname gdesc
  tsv="$(awsc ec2 describe-security-groups --filters "Name=vpc-id,Values=$EC2_VPC_ID" \
      --query 'SecurityGroups[].[GroupId,GroupName,Description]' --output json 2>/dev/null \
      | jq -r '.[] | @tsv')"
  local -a sg_ids=() sg_labels=()
  while IFS=$'\t' read -r gid gname gdesc; do
    [ -z "$gid" ] && continue
    sg_ids+=("$gid"); sg_labels+=("$gid  $gname  - $gdesc")
  done <<< "$tsv"

  EC2_SG_MODE="new"; EC2_SG_ID=""; EC2_SG_EXTRA_ID=""; EC2_SG_NEW_ID=""; EC2_SG_NEW_NAME=""
  EC2_SG_NAME="${EC2_PREFIX}-sg"
  if [ "${#sg_ids[@]}" -gt 0 ]; then
    choose_from_menu "Security group for the nodes (VPC $EC2_VPC_ID):" \
      "Create a new security group ($EC2_SG_NAME)" \
      "Select an existing security group"
    if [ "$CHOSEN_INDEX" = "2" ]; then
      search_pick "Existing security groups:" "security groups" "${sg_labels[@]}"
      local picked=$((SEARCH_INDEX-1))
      EC2_SG_MODE="existing"
      EC2_SG_ID="${sg_ids[$picked]}"
      EC2_SG_NAME="${sg_labels[$picked]}"

      echo ""
      echo "SSH will use the private key selected above: $EC2_PEM_PATH"

      MENU_DEFAULT=1 choose_from_menu "The nodes need SSH (22) + API (6443) from $EC2_ACCESS_CIDR, and all traffic between members of the group. Add these rules to $EC2_SG_ID?" \
        "Yes, add the missing rules" \
        "No, they're already allowed"
      EC2_SG_ADD_RULES="no"; [ "$CHOSEN_INDEX" = "1" ] && EC2_SG_ADD_RULES="yes"
      if [ "$EC2_SG_ADD_RULES" = "yes" ]; then
        # Security groups have an inbound-rule limit (60 by default). Check there is room for 3 more.
        local rcount rlimit
        rcount="$(awsc ec2 describe-security-group-rules --filters "Name=group-id,Values=$EC2_SG_ID" \
            --query 'length(SecurityGroupRules[?IsEgress==`false`])' --output text 2>/dev/null)"
        rlimit="$(awsc service-quotas get-service-quota --service-code vpc --quota-code L-0EA8095F \
            --query 'Quota.Value' --output text 2>/dev/null | cut -d. -f1)"
        case "$rlimit" in ''|None|*[!0-9]*) rlimit=60 ;; esac
        case "$rcount" in ''|None|*[!0-9]*) rcount="" ;; esac
        if [ -n "$rcount" ]; then
          echo "$EC2_SG_ID currently has $rcount inbound rule(s); the limit is $rlimit (3 more are needed)."
          if [ $((rcount + 3)) -gt "$rlimit" ]; then
            echo "This group is full, so no rules can be added to it."
            echo "A new group (${EC2_PREFIX}-sg) with the required rules will be created automatically and"
            echo "attached to the nodes together with $EC2_SG_ID (nothing is changed on the existing group)."
            EC2_SG_ADD_RULES="extra"
          fi
        fi
      fi
    fi
  else
    echo "No security groups found in $EC2_VPC_ID -- a new one ($EC2_SG_NAME) will be created."
  fi
  [ "$EC2_SG_MODE" = "new" ] && EC2_SG_ADD_RULES="yes"
  return 0
}

ec2_pick_disk() {
  MENU_DEFAULT=2 choose_from_menu "Configure storage -- root volume size per node:" \
    "10 GB  (minimum; tight for Kubernetes + container images)" \
    "20 GB" "30 GB" "50 GB" "100 GB" "Custom size"
  case "$CHOSEN_INDEX" in
    1) EC2_DISK_GB=10 ;;
    2) EC2_DISK_GB=20 ;;
    3) EC2_DISK_GB=30 ;;
    4) EC2_DISK_GB=50 ;;
    5) EC2_DISK_GB=100 ;;
    6)
      while true; do
        EC2_DISK_GB="$(ask "Size in GB (10-1000)")"
        if [ "$EC2_DISK_GB" -ge 10 ] 2>/dev/null && [ "$EC2_DISK_GB" -le 1000 ] 2>/dev/null; then break; fi
        echo "Enter a whole number between 10 and 1000."
      done
      ;;
  esac
}

ec2_pick_tag() {
  choose_from_menu "Tags -- which office-hours (timezone) tag should be added to every instance?" \
    "india-office-hours" "aus-office-hours" "emea-office-hours"
  EC2_OFFICE_TAG="$CHOSEN_LABEL"
  if [ -n "${EC2_TAG_KEY:-}" ]; then
    EC2_TAG_K="$EC2_TAG_KEY"; EC2_TAG_V="$EC2_OFFICE_TAG"
  else
    EC2_TAG_K="$EC2_OFFICE_TAG"; EC2_TAG_V="true"
  fi
}

ec2_pick_owner() {
  # Owner tags: OWNER = email, UserName = the part before the @
  while true; do
    EC2_OWNER_EMAIL="$(ask "Owner email for the OWNER tag (e.g. xyz@enterprisedb.com)")"
    if echo "$EC2_OWNER_EMAIL" | grep -Eq '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'; then break; fi
    echo "That doesn't look like an email address."
  done
  EC2_OWNER_NAME="${EC2_OWNER_EMAIL%%@*}"
}

collect_ec2() {
  echo ""
  echo "EC2 (Kubernetes): RHEL nodes will be created in the AWS region you choose and a"
  echo "kubeadm cluster (1 control-plane + N workers) is built on them."
  brew_install_or_die aws awscli
  have ssh || die "ssh is required for the EC2 flow."

  collect_aws_credentials
  EC2_PREFIX="$(ask "Name prefix for the EC2 nodes" "edb-k8s-${USER:-user}")"
  EC2_PREFIX="$(printf '%s' "$EC2_PREFIX" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9\n-' '-')"

  ec2_pick_rhel
  ec2_pick_type
  choose_worker_nodes
  ec2_pick_key_and_ip
  ec2_pick_sg
  ec2_pick_disk
  ec2_pick_tag
  ec2_pick_owner

  K8S_MINOR="${K8S_MINOR:-}"
  if [ -z "$K8S_MINOR" ]; then
    K8S_MINOR="$(curl -sL --max-time 10 https://dl.k8s.io/release/stable.txt 2>/dev/null | sed -nE 's/^(v[0-9]+\.[0-9]+)\..*/\1/p')"
    [ -n "$K8S_MINOR" ] || K8S_MINOR="v1.33"
  fi
  echo ""
  echo "Kubernetes version for the nodes: $K8S_MINOR.x"
}

# ---------------------------------------------------------------------------
# Docker (Kubernetes) / kind
# ---------------------------------------------------------------------------

collect_docker() {
  brew_install_or_die kind kind
  brew_install_or_die docker docker
  if ! docker info >/dev/null 2>&1; then
    die "The Docker daemon isn't running. Start Docker Desktop / Colima / Rancher Desktop and re-run."
  fi
  local KIND_NAME_INPUT
  KIND_NAME_INPUT="$(ask "kind cluster name" "edb-lab")"
  # kind always names the kubectl context "kind-<name>". If the user already
  # typed that prefix themselves, strip it so we compare/create using the
  # same base name kind itself uses.
  KIND_NAME="${KIND_NAME_INPUT#kind-}"
  KIND_REUSE="no"
  if kind get clusters 2>/dev/null | grep -qx "$KIND_NAME"; then
    KIND_REUSE="yes"
    WORKER_NODES="$(kind get nodes --name "$KIND_NAME" 2>/dev/null | grep -c worker)"
    echo "kind cluster '$KIND_NAME' already exists -- it will be reused as-is ($WORKER_NODES worker node(s))."
  else
    choose_worker_nodes
  fi
}

# ---------------------------------------------------------------------------
# OpenShift (CRC)
# ---------------------------------------------------------------------------

crc_check_running() {
  local out vm os
  while true; do
    have crc || die "'crc' (OpenShift Local) is not installed. Get it from https://console.redhat.com/openshift/create/local"
    echo ""
    echo "Checking CRC status..."
    out="$(crc status 2>&1)"
    vm="$(echo "$out" | sed -nE 's/^CRC VM:[[:space:]]*(.*)$/\1/p' | head -1)"
    os="$(echo "$out" | sed -nE 's/^OpenShift:[[:space:]]*(.*)$/\1/p' | head -1)"
    echo "  CRC VM:    ${vm:-unknown}"
    echo "  OpenShift: ${os:-unknown}"
    if [ "$vm" = "Running" ] && echo "$os" | grep -q '^Running'; then
      echo "CRC is running."
      return 0
    fi
    echo ""
    echo "CRC is not running (status: ${vm:-not created / stopped})."
    echo "Please start it in another terminal:   crc start"
    echo "Then come back here and re-check."
    choose_from_menu "What would you like to do?" \
      "I've started CRC -- check again" \
      "Exit (I'll re-run the installer once CRC is up)"
    [ "$CHOSEN_INDEX" = "2" ] && exit 1
  done
}

collect_crc() {
  brew_install_or_die kubectl kubernetes-cli
  crc_check_running
  have oc || eval "$(crc oc-env 2>/dev/null)"
  brew_install_or_die oc openshift-cli
  choose_worker_nodes
  if [ "$WORKER_NODES" -gt 1 ]; then
    echo "NOTE: CRC runs a single-node OpenShift cluster, so extra worker nodes can't be"
    echo "      added. Continuing with the one CRC node."
    WORKER_NODES=1
  fi
}

# ---------------------------------------------------------------------------
# OpenShift (ROSA)
# ---------------------------------------------------------------------------

collect_rosa() {
  brew_install_or_die rosa rosa-cli
  brew_install_or_die oc openshift-cli
  brew_install_or_die aws awscli
  choose_worker_nodes
  if [ "$WORKER_NODES" -lt 2 ]; then
    echo "NOTE: ROSA needs at least 2 compute nodes -- using 2."
    WORKER_NODES=2
  fi
  echo "ROSA login details and the cluster choice are asked right after you confirm the review."
}

# ---------------------------------------------------------------------------
# Step 2: platform
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Step 3: operator + version
# ---------------------------------------------------------------------------

set_operator_vars() { # uses OPERATOR_INDEX
  case "$OPERATOR_INDEX" in
    1)
      OPERATOR="pg4k"
      OPERATOR_NAME="$NAME_PG4K"
      OPERATOR_REPO="docker.enterprisedb.com/k8s/edb-postgres-for-cloudnativepg"
      OPERATOR_PUBLIC="no"
      OPERATOR_MANIFEST_TEMPLATE="https://get.enterprisedb.io/pg4k/pg4k-%s.yaml"
      OPERATOR_DEFAULT_NS="postgresql-operator-system"
      OPERATOR_DEPLOYMENT="postgresql-operator-controller-manager"
      OPERATOR_SA="postgresql-operator-manager"
      ;;
    2)
      OPERATOR="cnpg"
      OPERATOR_NAME="$NAME_CNPG"
      OPERATOR_REPO="ghcr.io/cloudnative-pg/cloudnative-pg"
      OPERATOR_PUBLIC="yes"
      OPERATOR_MANIFEST_TEMPLATE="https://raw.githubusercontent.com/cloudnative-pg/cloudnative-pg/release-%s/releases/cnpg-%s.yaml"
      OPERATOR_DEFAULT_NS="cnpg-system"
      OPERATOR_DEPLOYMENT="cnpg-controller-manager"
      OPERATOR_SA="cnpg-manager"
      ;;
    3)
      OPERATOR="pgd4k"
      OPERATOR_NAME="$NAME_PGD4K"
      OPERATOR_REPO="docker.enterprisedb.com/k8s/edb-postgres-for-cloudnativepg-global-cluster"
      OPERATOR_PUBLIC="no"
      OPERATOR_MANIFEST_TEMPLATE="https://get.enterprisedb.io/pg4k-pgd/pg4k-pgd-%s.yaml"
      OPERATOR_DEFAULT_NS="pgd-operator-system"
      OPERATOR_DEPLOYMENT="pgd-operator-controller-manager"
      OPERATOR_SA="pgd-operator-controller-manager"
      ;;
  esac
}

# ---------------------------------------------------------------------------
# Step 4: operand (database flavor) + version
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Step 5: operator namespace (always the documented default, unless overridden)
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Step 6: cluster details
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Step 7: backup configuration (pg4k / cnpg only -- pgd4k doesn't use either
# of these backup mechanisms)
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Step 8: kubectl plugin to manage the cluster (pg4k / cnpg only)
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Review
# ---------------------------------------------------------------------------

step_token() {
  TOKEN_CHECK_BYPASS="no"
banner "Step 1: EDB Repos 2.0 token"
echo "Get a token at: https://www.enterprisedb.com/accounts/profile"
choose_from_menu "Which token do you have?" \
  "Company token (normally has access to every EDB repository)" \
  "Individual token (access depends on your own subscription)"
TOKEN_TYPE="$CHOSEN_LABEL"
if [ "$CHOSEN_INDEX" = "1" ]; then
  TOKEN_TYPE_SHORT="company"
else
  TOKEN_TYPE_SHORT="individual"
  echo ""
  echo "An individual token may not cover every repository. After you paste it, the"
  echo "repositories it can reach are listed so you know what you can install."
fi

while true; do
  EDB_SUBSCRIPTION_TOKEN="$(ask_secret "Paste your EDB Repos 2.0 token (input is hidden)")"
  if [ -z "$EDB_SUBSCRIPTION_TOKEN" ]; then
    echo "A token is required."
    continue
  fi
  echo "Token received: $(mask_secret "$EDB_SUBSCRIPTION_TOKEN")  (${#EDB_SUBSCRIPTION_TOKEN} characters, $TOKEN_TYPE_SHORT)"

  list_accessible_repos

  # Only the public community repos reachable => token is almost certainly wrong.
  PRIVATE_OK=0
  for entry in "${KNOWN_REPOS[@]}"; do
    [ "${entry##*|}" = "yes" ] && continue
    repo="${entry#*|}"; repo="${repo%%|*}"
    grep -qxF "$repo|ok" "$ACCESS_CACHE" && PRIVATE_OK=$((PRIVATE_OK+1))
  done
  if [ "$PRIVATE_OK" -gt 0 ]; then
    break
  fi

  echo ""
  echo "WARNING: this token can't reach any EDB repository. It may be mistyped, expired,"
  echo "or the network can't reach docker.enterprisedb.com."
  choose_from_menu "What would you like to do?" \
    "Re-enter the token" \
    "Continue anyway (skip the access checks)" \
    "Exit"
  case "$CHOSEN_INDEX" in
    1) continue ;;
    2) TOKEN_CHECK_BYPASS="yes"; break ;;
    3) exit 1 ;;
  esac
done
}

step_platform() {
  AWS_REGION_CHOSEN="no"
banner "Step 2: target platform"
choose_from_menu "Where should this be installed?" \
  "Docker (Kubernetes)" \
  "EC2 (Kubernetes)" \
  "OpenShift (CRC)" \
  "OpenShift (ROSA)"
PLATFORM_INDEX="$CHOSEN_INDEX"
PLATFORM_LABEL="$CHOSEN_LABEL"

KUBECTL="kubectl"
IS_OPENSHIFT="no"
WORKER_NODES=1
KIND_NAME=""; KIND_REUSE="no"

case "$PLATFORM_INDEX" in
  1) PLATFORM="docker"; collect_docker ;;
  2) PLATFORM="ec2";    collect_ec2 ;;
  3) PLATFORM="crc";    IS_OPENSHIFT="yes"; collect_crc ;;
  4) PLATFORM="rosa";   IS_OPENSHIFT="yes"; collect_rosa ;;
esac
[ "$IS_OPENSHIFT" = "yes" ] && KUBECTL="oc"
}

step_operator() {
banner "Step 3: operator"
while true; do
  choose_from_menu "Which operator do you want to install?" \
    "$NAME_PG4K" \
    "$NAME_CNPG" \
    "$NAME_PGD4K"
  OPERATOR_INDEX="$CHOSEN_INDEX"
  set_operator_vars
  if repo_has_access "$OPERATOR_REPO" "$OPERATOR_PUBLIC"; then break; fi
  echo ""
  echo "Your $TOKEN_TYPE_SHORT token has no access to ${OPERATOR_REPO#docker.enterprisedb.com/}."
  echo "Pick another operator, or exit and re-run with a token that includes it."
done

echo ""
echo "Fetching available versions for $OPERATOR ..."
list_tags "$OPERATOR_REPO" "$OPERATOR_PUBLIC" "desc" "yes"
choose_from_list "Available $OPERATOR versions:" "$WORKDIR/tags.txt"
OPERATOR_VERSION="$CHOSEN_ITEM"
echo "Selected operator version: $OPERATOR_VERSION"
}

set_operand_vars() { # uses OPERAND_INDEX
  case "$OPERAND_INDEX" in
    1)
      OPERAND="epas"
      if [ "$IS_PGD" = "yes" ]; then
        OPERAND_REPO="docker.enterprisedb.com/k8s/edb-postgres-advanced-pgd"
      else
        OPERAND_REPO="docker.enterprisedb.com/k8s/edb-postgres-advanced"
      fi
      OPERAND_PUBLIC="no"
      ;;
    2)
      OPERAND="postgresql"
      if [ "$OPERATOR" = "cnpg" ]; then
        OPERAND_REPO="ghcr.io/cloudnative-pg/postgresql"
        OPERAND_PUBLIC="yes"
      elif [ "$IS_PGD" = "yes" ]; then
        OPERAND_REPO="docker.enterprisedb.com/k8s/postgresql-pgd"
        OPERAND_PUBLIC="no"
      else
        OPERAND_REPO="docker.enterprisedb.com/k8s/postgresql"
        OPERAND_PUBLIC="no"
      fi
      ;;
    3)
      OPERAND="edb-postgres-extended"
      if [ "$IS_PGD" = "yes" ]; then
        OPERAND_REPO="docker.enterprisedb.com/k8s/edb-postgres-extended-pgd"
      else
        OPERAND_REPO="docker.enterprisedb.com/k8s/edb-postgres-extended"
      fi
      OPERAND_PUBLIC="no"
      ;;
  esac
}

step_operand() {
banner "Step 4: database / operand"

IS_PGD="no"
[ "$OPERATOR" = "pgd4k" ] && IS_PGD="yes"

while true; do
  choose_from_menu "Which Postgres flavor do you want to run in the cluster?" \
    "EDB Postgres® Advanced Server (EPAS)" \
    "Postgres (community)" \
    "EDB Postgres® Extended Server (PGE)"
  OPERAND_INDEX="$CHOSEN_INDEX"
  set_operand_vars
  if repo_has_access "$OPERAND_REPO" "$OPERAND_PUBLIC"; then break; fi
  echo ""
  echo "Your $TOKEN_TYPE_SHORT token has no access to ${OPERAND_REPO#docker.enterprisedb.com/}. Pick another flavor."
done

echo ""
echo "Fetching available versions for $OPERAND ..."
list_tags "$OPERAND_REPO" "$OPERAND_PUBLIC" "desc"
choose_operand_version "$WORKDIR/tags.txt"
OPERAND_IMAGE="${OPERAND_REPO}:${OPERAND_VERSION}"
echo "Selected operand image: $OPERAND_IMAGE"
}

step_namespace() {
banner "Step 5: operator namespace"

if [ -n "$OPERATOR_NAMESPACE_OVERRIDE" ]; then
  OPERATOR_NAMESPACE="$OPERATOR_NAMESPACE_OVERRIDE"
  echo "Using --operator-namespace override: $OPERATOR_NAMESPACE"
else
  echo "By default, $OPERATOR installs into its documented namespace: $OPERATOR_DEFAULT_NS"
  choose_from_menu "Install the operator into..." \
    "$OPERATOR_DEFAULT_NS (documented default)" \
    "a specific namespace of my choosing"
  if [ "$CHOSEN_INDEX" = "1" ]; then
    OPERATOR_NAMESPACE="$OPERATOR_DEFAULT_NS"
  else
    OPERATOR_NAMESPACE="$(ask "Operator namespace")"
  fi
fi
}

# Ask for the cluster namespace. On OpenShift the 'default', 'kube-*' and
# 'openshift-*' projects are system projects where the security-context
# constraints are not applied: Postgres pods there fail with
# "exec /controller/manager: Permission denied". Steer users away from them.
ask_cluster_namespace() {
  local def="default" ns
  [ "$IS_OPENSHIFT" = "yes" ] && def="postgres-cluster"
  while true; do
    ns="$(ask "Namespace/project for the cluster (any name you like)" "${CLUSTER_NAMESPACE:-$def}")"
    if [ "$IS_OPENSHIFT" = "yes" ]; then
      case "$ns" in
        default|kube-*|openshift|openshift-*)
          echo ""
          echo "WARNING: '$ns' is an OpenShift system project. Pods started there don't get a security"
          echo "context assigned, and Postgres fails with 'exec /controller/manager: Permission denied'."
          choose_from_menu "What would you like to do?" \
            "Use 'postgres-cluster' instead" \
            "Enter a different name" \
            "Use '$ns' anyway (not recommended)"
          case "$CHOSEN_INDEX" in
            1) ns="postgres-cluster" ;;
            2) CLUSTER_NAMESPACE=""; continue ;;
          esac
          ;;
      esac
    fi
    CLUSTER_NAMESPACE="$ns"
    return 0
  done
}

step_cluster() {
banner "Step 6: cluster details"
CLUSTER_NAME="$(ask "Name for the new cluster" "my-cluster")"
INSTANCES="$(ask "Number of instances/pods" "3")"
CLUSTER_NAMESPACE=""
ask_cluster_namespace
}

step_backup() {
  local replay="$REPLAY_BACKUP" pre_method="${BACKUP_METHOD:-}" pre_dest="${BACKUP_DEST_PATH_INPUT:-}" pre_secret="${BACKUP_SECRET_NAME:-}"
  REPLAY_BACKUP="no"
  BACKUP_DEST_PATH_INPUT=""
BACKUP_ENABLED="no"
BACKUP_METHOD=""          # barmanObjectStore | plugin
BACKUP_DEST_PATH=""
BACKUP_ACCESS_KEY_ID=""
BACKUP_SECRET_ACCESS_KEY=""
BACKUP_SESSION_TOKEN=""
BACKUP_SECRET_NAME=""
BACKUP_OBJECTSTORE_NAME=""

if [ "$OPERATOR" != "pgd4k" ]; then
  banner "Step 7: backup configuration"
  if [ "$replay" = "yes" ]; then CHOSEN_INDEX=1; else choose_from_menu "Configure backups for this cluster?" "Yes" "No"; fi
  if [ "$CHOSEN_INDEX" = "1" ]; then
    BACKUP_ENABLED="yes"

    if [ "$replay" = "yes" ]; then
      CHOSEN_INDEX=1; [ "$pre_method" = "plugin" ] && CHOSEN_INDEX=2
    else
      choose_from_menu "Backup method" \
        "barmanObjectStore (built-in, in-tree)" \
        "Barman Cloud Plugin (https://cloudnative-pg.io/plugin-barman-cloud/)"
    fi
    if [ "$CHOSEN_INDEX" = "1" ]; then
      BACKUP_METHOD="barmanObjectStore"
    else
      BACKUP_METHOD="plugin"
    fi

    if [ "$replay" = "yes" ]; then
      BACKUP_DEST_PATH_INPUT="$pre_dest"
    else
      BACKUP_DEST_PATH_INPUT="$(ask "Destination bucket/path (e.g. s3://my-bucket/path)")"
    fi

    # Retyping/pasting long-lived AWS keys by hand is exactly where things
    # keep going wrong (typos, stale/rotated keys, terminal paste quirks).
    # Offer the credentials already entered for EC2, or the local AWS CLI's
    # default profile, before falling back to manual entry.
    L_EC2="Use the AWS credentials I already entered for EC2"
    L_CLI="Use my local AWS CLI's default credentials"
    L_MAN="Enter Access Key / Secret Key manually"
    CRED_SOURCE="manual"
    SRC_OPTS=()
    [ "$AWS_CREDS_SET" = "yes" ] && SRC_OPTS+=("$L_EC2")
    have aws && SRC_OPTS+=("$L_CLI")
    SRC_OPTS+=("$L_MAN")
    if [ "${#SRC_OPTS[@]}" -gt 1 ]; then
      choose_from_menu "How should this get AWS credentials for S3?" "${SRC_OPTS[@]}"
      case "$CHOSEN_LABEL" in
        "$L_EC2") CRED_SOURCE="ec2" ;;
        "$L_CLI") CRED_SOURCE="cli" ;;
        *)        CRED_SOURCE="manual" ;;
      esac
    fi

    if [ "$CRED_SOURCE" = "ec2" ]; then
      BACKUP_ACCESS_KEY_ID="$AWS_AK"
      BACKUP_SECRET_ACCESS_KEY="$AWS_SK"
      BACKUP_SESSION_TOKEN="$AWS_ST"
      echo "Using the EC2 credentials (ACCESS_KEY_ID: $(mask_secret "$BACKUP_ACCESS_KEY_ID"))."
    elif [ "$CRED_SOURCE" = "cli" ]; then
      CRED_EXPORT="$(aws configure export-credentials --format env-no-export 2>"$WORKDIR/cred_export.err")"
      if [ $? -eq 0 ] && [ -n "$CRED_EXPORT" ]; then
        eval "$CRED_EXPORT"
        BACKUP_ACCESS_KEY_ID="$AWS_ACCESS_KEY_ID"
        BACKUP_SECRET_ACCESS_KEY="$AWS_SECRET_ACCESS_KEY"
        # A temporary/SSO-derived key is simply non-functional without its
        # session token, so grab it automatically too.
        if [ -n "${AWS_SESSION_TOKEN:-}" ]; then
          BACKUP_SESSION_TOKEN="$AWS_SESSION_TOKEN"
          echo "Note: your default AWS CLI profile is temporary -- its session token was captured"
          echo "automatically too. It'll stop working whenever that session expires/rotates; for"
          echo "a backup setup that doesn't need re-doing later, use a permanent IAM user key instead."
        fi
        echo "Pulled credentials from the local AWS CLI's default profile (ACCESS_KEY_ID: $(mask_secret "$BACKUP_ACCESS_KEY_ID"))."
      else
        echo "Could not read credentials via 'aws configure export-credentials':"
        sed 's/^/  /' "$WORKDIR/cred_export.err"
        echo "Falling back to manual entry."
        CRED_SOURCE="manual"
      fi
    fi
    if [ "$CRED_SOURCE" = "manual" ]; then
      BACKUP_ACCESS_KEY_ID="$(ask_secret "AWS ACCESS_KEY_ID")"
      echo "  Received: $(mask_secret "$BACKUP_ACCESS_KEY_ID")"
      BACKUP_SECRET_ACCESS_KEY="$(ask_secret "AWS ACCESS_SECRET_KEY")"
      echo "  Received: $(mask_full "$BACKUP_SECRET_ACCESS_KEY")"
    fi

    # Keys starting with "ASIA" are temporary AWS STS credentials -- these
    # ALWAYS require a session token too, or S3 will reject them.
    if [ -z "$BACKUP_SESSION_TOKEN" ] && [ "${BACKUP_ACCESS_KEY_ID#ASIA}" != "$BACKUP_ACCESS_KEY_ID" ]; then
      echo "This looks like a temporary AWS STS access key (starts with ASIA) -- it also needs a session token."
      BACKUP_SESSION_TOKEN="$(ask_secret "AWS session token (ACCESS_SESSION_TOKEN)")"
      echo "  Received: $(mask_secret "$BACKUP_SESSION_TOKEN")"
    fi

    BACKUP_SECRET_NAME="$(ask "Name for the credentials secret" "${pre_secret:-aws-creds}")"

    # Each cluster gets its own folder under the given path, named after the
    # cluster itself.
    BACKUP_DEST_PATH="${BACKUP_DEST_PATH_INPUT%/}/${CLUSTER_NAME}"
    BACKUP_OBJECTSTORE_NAME="${CLUSTER_NAME}-store"
    echo "Backups for '$CLUSTER_NAME' will be stored under: $BACKUP_DEST_PATH"

    # Pre-flight permission check: barman-cloud's very first move is a
    # ListObjectsV2 call on this exact bucket/prefix, and a 403 there is by
    # far the most common backup failure. Catch it here, in seconds.
    if have aws; then
      echo ""
      echo "Verifying S3 access (ListObjectsV2) with the provided credentials..."
      S3_BUCKET="$(echo "$BACKUP_DEST_PATH" | sed -E 's#^s3://([^/]+)/?.*#\1#')"
      S3_PREFIX="$(echo "$BACKUP_DEST_PATH" | sed -E 's#^s3://[^/]+/?##')"
      S3_CHECK_ERR="$WORKDIR/s3_check.err"
      env -u AWS_SESSION_TOKEN -u AWS_PROFILE -u AWS_DEFAULT_PROFILE \
        AWS_ACCESS_KEY_ID="$BACKUP_ACCESS_KEY_ID" AWS_SECRET_ACCESS_KEY="$BACKUP_SECRET_ACCESS_KEY" \
        ${BACKUP_SESSION_TOKEN:+AWS_SESSION_TOKEN="$BACKUP_SESSION_TOKEN"} \
        aws s3api list-objects-v2 --bucket "$S3_BUCKET" --prefix "$S3_PREFIX" --max-items 1 >/dev/null 2>"$S3_CHECK_ERR"
      if [ $? -eq 0 ]; then
        echo "S3 access check passed -- these credentials can list '$S3_BUCKET'."
      else
        echo "WARNING: these credentials cannot list objects in bucket '$S3_BUCKET':"
        sed 's/^/  /' "$S3_CHECK_ERR"
        echo "This is almost always an IAM/bucket-policy problem (the key is valid, but this"
        echo "identity isn't granted s3:ListBucket/s3:PutObject/s3:GetObject on this bucket) -- not"
        echo "something this script can fix. WAL archiving will keep failing until it's granted."
        choose_from_menu "Continue anyway with these backup settings?" "No, let me fix this and re-run" "Yes, continue anyway"
        if [ "$CHOSEN_INDEX" = "1" ]; then
          echo "Aborting. Fix the IAM policy for this key/role (or the bucket policy) and re-run."
          exit 1
        fi
      fi
    else
      echo "('aws' CLI not found locally -- skipping the S3 permission pre-flight check. Install it"
      echo " (brew install awscli) so future runs can catch bucket-permission problems immediately.)"
    fi
  fi
fi
}

step_plugin() {
INSTALL_PLUGIN="no"
PLUGIN_CMD="kubectl cnp"
PLUGIN_LABEL="kubectl-cnp"
[ "$OPERATOR" = "cnpg" ] && PLUGIN_CMD="kubectl cnpg" && PLUGIN_LABEL="kubectl-cnpg"

# Just record the choice here -- the actual install runs at the very end,
# so a sudo/auth prompt can never block or delay the real work.
if [ "$OPERATOR" != "pgd4k" ]; then
  banner "Step 8: kubectl plugin to manage the cluster"
  choose_from_menu "Install the $PLUGIN_LABEL plugin to manage the cluster?" "Yes" "No"
  [ "$CHOSEN_INDEX" = "1" ] && INSTALL_PLUGIN="yes"
fi
}

show_review() {
banner "Review"
echo "Token:              $TOKEN_TYPE_SHORT  ($(mask_secret "$EDB_SUBSCRIPTION_TOKEN"))"
echo "Platform:           $PLATFORM_LABEL"
case "$PLATFORM" in
  docker)
    if [ "$KIND_REUSE" = "yes" ]; then
      echo "  kind cluster:     $KIND_NAME (existing -- reused, $WORKER_NODES worker node(s))"
    else
      echo "  kind cluster:     $KIND_NAME (new: 1 control-plane + $WORKER_NODES worker node(s))"
    fi
    ;;
  ec2)
    echo "  Region:           $AWS_REGION_LABEL, AWS account $AWS_ACCOUNT"
    echo "  Nodes:            1 control-plane + $WORKER_NODES worker(s)  = $((WORKER_NODES+1)) x $EC2_INSTANCE_TYPE"
    echo "  OS image:         RHEL $EC2_RHEL_VERSION ($EC2_AMI)"
    echo "  Root volume:      ${EC2_DISK_GB} GB gp3 per node"
    echo "  Key pair:         $EC2_KEY_NAME ($EC2_KEY_MODE) -> $EC2_PEM_PATH"
    if [ "$EC2_SG_MODE" = "new" ]; then
      echo "  Security group:   new ($EC2_SG_NAME) in $EC2_VPC_ID"
    else
      echo "  Security group:   existing $EC2_SG_NAME (add rules: $EC2_SG_ADD_RULES)"
      [ "$EC2_SG_ADD_RULES" = "extra" ] && echo "                    + new group ${EC2_PREFIX}-sg attached for SSH/API access (existing group is full)"
    fi
    echo "  SSH/API allowed:  $EC2_ACCESS_CIDR"
    echo "  Tags:             $EC2_TAG_K = $EC2_TAG_V"
    echo "                    OWNER = $EC2_OWNER_EMAIL"
    echo "                    UserName = $EC2_OWNER_NAME"
    echo "  Node name prefix: $EC2_PREFIX"
    echo "  Kubernetes:       $K8S_MINOR.x via kubeadm (+ containerd, docker, kubectl, helm)"
    ;;
  crc)
    echo "  CRC is running. It is a SINGLE-node cluster, so extra worker nodes can't be created and"
    echo "  all $INSTANCES instances will run on the same node (no node-level HA)."
    ;;
  rosa)
    echo "  Compute nodes:    $WORKER_NODES  (login + cluster choice are asked next)"
    ;;
esac
echo "Operator:           $OPERATOR_NAME"
echo "                    version $OPERATOR_VERSION -> namespace $OPERATOR_NAMESPACE"
if [ "$IS_OPENSHIFT" = "yes" ] && [ "$OPERATOR" = "pg4k" ]; then
  echo "                    (on OpenShift: installed via OperatorHub into openshift-operators when available)"
fi
echo "Operand:            $OPERAND_IMAGE"
echo "Cluster:            $CLUSTER_NAME x$INSTANCES in namespace $CLUSTER_NAMESPACE"
if [ "$BACKUP_ENABLED" = "yes" ]; then
  echo "Backups:            $BACKUP_METHOD -> $BACKUP_DEST_PATH"
else
  echo "Backups:            not configured"
fi
}

derive_backup() {
  if [ "$BACKUP_ENABLED" = "yes" ]; then
    BACKUP_DEST_PATH="${BACKUP_DEST_PATH_INPUT%/}/${CLUSTER_NAME}"
    BACKUP_OBJECTSTORE_NAME="${CLUSTER_NAME}-store"
  fi
}

change_operator_version() {
  echo ""
  echo "Fetching available versions for $OPERATOR ..."
  list_tags "$OPERATOR_REPO" "$OPERATOR_PUBLIC" "desc" "yes"
  choose_from_list "Available $OPERATOR versions:" "$WORKDIR/tags.txt"
  OPERATOR_VERSION="$CHOSEN_ITEM"
  echo "Selected operator version: $OPERATOR_VERSION"
}

change_operand_version() {
  echo ""
  echo "Fetching available versions for $OPERAND ..."
  list_tags "$OPERAND_REPO" "$OPERAND_PUBLIC" "desc"
  choose_operand_version "$WORKDIR/tags.txt"
  OPERAND_IMAGE="${OPERAND_REPO}:${OPERAND_VERSION}"
  echo "Selected operand image: $OPERAND_IMAGE"
}

apply_worker_rules() {
  if [ "$PLATFORM" = "rosa" ] && [ "$WORKER_NODES" -lt 2 ]; then
    echo "NOTE: ROSA needs at least 2 compute nodes -- using 2."; WORKER_NODES=2
  fi
}

# Operator change: only re-ask what the new operator actually invalidates.
chain_operator() {
  local old_op="$OPERATOR" old_def="$OPERATOR_DEFAULT_NS" old_ns="$OPERATOR_NAMESPACE" old_operand_repo="$OPERAND_REPO"

  step_operator

  # Database flavor: keep it unless the image repository changes (e.g. to/from
  # PGD4K, or community <-> EDB builds) or the token can't pull it.
  IS_PGD="no"; [ "$OPERATOR" = "pgd4k" ] && IS_PGD="yes"
  set_operand_vars
  if [ "$OPERAND_REPO" != "$old_operand_repo" ] || ! repo_has_access "$OPERAND_REPO" "$OPERAND_PUBLIC"; then
    echo ""
    echo "The new operator uses a different database image repository -- please choose the flavor again."
    step_operand
  else
    echo "Keeping database image: $OPERAND_IMAGE"
  fi

  # Operator namespace: follow the new default unless you chose a custom one.
  if [ -z "$OPERATOR_NAMESPACE_OVERRIDE" ] && [ "$old_ns" = "$old_def" ]; then
    OPERATOR_NAMESPACE="$OPERATOR_DEFAULT_NS"
    echo "Operator namespace updated to the new default: $OPERATOR_NAMESPACE"
  fi

  # Backups / kubectl plugin
  PLUGIN_CMD="kubectl cnp"; PLUGIN_LABEL="kubectl-cnp"
  [ "$OPERATOR" = "cnpg" ] && { PLUGIN_CMD="kubectl cnpg"; PLUGIN_LABEL="kubectl-cnpg"; }
  if [ "$OPERATOR" = "pgd4k" ]; then
    BACKUP_ENABLED="no"; INSTALL_PLUGIN="no"
    echo "PGD4K doesn't use these backup methods or the kubectl plugin -- both are switched off."
  elif [ "$old_op" = "pgd4k" ]; then
    step_backup
    step_plugin
  fi
}

# ---------------------------------------------------------------------------
# Saved configuration: write the (non-secret) answers to <cluster>-<platform>.cnpgd
# next to where you run the script, and re-create a setup from such a file.
# Tokens, AWS keys, passwords and backup credentials are NEVER written.
# ---------------------------------------------------------------------------

CONFIG_KEYS="PLATFORM_INDEX WORKER_NODES OPERATOR_INDEX OPERATOR_VERSION OPERAND_INDEX OPERAND_VERSION \
OPERATOR_NAMESPACE CLUSTER_NAME INSTANCES CLUSTER_NAMESPACE BACKUP_ENABLED BACKUP_METHOD \
BACKUP_DEST_PATH_INPUT BACKUP_SECRET_NAME INSTALL_PLUGIN KIND_NAME AWS_REGION AWS_REGION_LABEL \
EC2_PREFIX EC2_RHEL_VERSION EC2_AMI EC2_ROOT_DEV EC2_INSTANCE_TYPE EC2_VCPU EC2_MEM_MIB \
EC2_KUBEADM_IGNORE EC2_DISK_GB EC2_KEY_NAME EC2_PEM_PATH EC2_SG_ID EC2_SG_NAME \
EC2_ACCESS_CIDR EC2_TAG_K EC2_TAG_V EC2_OFFICE_TAG EC2_OWNER_EMAIL EC2_OWNER_NAME EC2_VPC_ID K8S_MINOR"

SAVED_CONFIG_PATH=""

save_config() { # save_config quiet|final
  [ "$SAVE_CONFIG" = "yes" ] || return 0
  local mode="${1:-quiet}" safe dir f k v
  safe="$(printf '%s' "${CLUSTER_NAME:-cluster}" | tr -c 'A-Za-z0-9._-' '-')"
  dir="$PWD"; [ -w "$dir" ] || dir="$HOME"
  f="$dir/${safe}-${PLATFORM}.cnpgd"
  {
    echo "# cnpgd-forge saved configuration (no secrets are stored in this file)"
    echo "# platform: $PLATFORM_LABEL   operator: $OPERATOR   cluster: ${CLUSTER_NAME:-}"
    echo "# written by cnpgd-forge $CNPGD_FORGE_VERSION on $(date '+%Y-%m-%d %H:%M:%S')"
    echo "# re-create with:  cnpgd-forge --config $(basename "$f")"
    for k in $CONFIG_KEYS; do
      eval "v=\"\${$k:-}\""
      # a security group created by this run exists from now on: remember it as an existing one
      if [ "$k" = "EC2_SG_ID" ] && [ "${EC2_SG_MODE:-}" = "new" ] && [ -n "${EC2_SG_NEW_ID:-}" ]; then v="$EC2_SG_NEW_ID"; fi
      if [ "$k" = "EC2_SG_NAME" ] && [ "${EC2_SG_MODE:-}" = "new" ] && [ -n "${EC2_SG_NEW_NAME:-}" ]; then v="$EC2_SG_NEW_NAME"; fi
      if [ -n "$v" ]; then printf '%s=%s\n' "$k" "$v"; fi
    done
    true
  } > "$f.tmp" 2>/dev/null && mv "$f.tmp" "$f" && chmod 600 "$f" 2>/dev/null
  if [ -f "$f" ]; then
    SAVED_CONFIG_PATH="$f"
    if [ "$mode" = "quiet" ]; then
      echo ""
      echo "Configuration saved: $f"
      echo "(no secrets inside; re-create this setup later with:  cnpgd-forge --config $(basename "$f"))"
    fi
  fi
  return 0
}

load_config() { # load_config file -> sets the saved variables (only known names are accepted)
  local f="$1" line k v
  [ -r "$f" ] || die "Configuration file not found or not readable: $f"
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|\#*) continue ;; esac
    k="${line%%=*}"; v="${line#*=}"
    case " $CONFIG_KEYS " in
      *" $k "*) printf -v "$k" '%s' "$v" ;;
    esac
  done < "$f"
  [ -n "${PLATFORM_INDEX:-}" ] && [ -n "${OPERATOR_INDEX:-}" ] || die "$f does not look like a cnpgd-forge configuration file."
}

replay_from_config() {
  load_config "$CONFIG_FILE"
  banner "Re-creating a setup from: $CONFIG_FILE"

  step_token

  # --- platform -------------------------------------------------------------
  KUBECTL="kubectl"; IS_OPENSHIFT="no"; AWS_REGION_CHOSEN="no"
  KIND_REUSE="no"; EC2_SG_MODE="existing"; EC2_KEY_MODE="existing"
  EC2_SG_EXTRA_ID=""; EC2_SG_NEW_ID=""; EC2_SG_NEW_NAME=""; EC2_SG_ADD_RULES="yes"
  case "$PLATFORM_INDEX" in
    1) PLATFORM="docker"; PLATFORM_LABEL="Docker (Kubernetes)" ;;
    2) PLATFORM="ec2";    PLATFORM_LABEL="EC2 (Kubernetes)" ;;
    3) PLATFORM="crc";    PLATFORM_LABEL="OpenShift (CRC)";  IS_OPENSHIFT="yes" ;;
    4) PLATFORM="rosa";   PLATFORM_LABEL="OpenShift (ROSA)"; IS_OPENSHIFT="yes" ;;
    *) die "Unknown platform in $CONFIG_FILE." ;;
  esac
  [ "$IS_OPENSHIFT" = "yes" ] && KUBECTL="oc"
  WORKER_NODES="${WORKER_NODES:-1}"

  # --- operator and database --------------------------------------------------
  set_operator_vars
  IS_PGD="no"; [ "$OPERATOR" = "pgd4k" ] && IS_PGD="yes"
  set_operand_vars
  OPERAND_IMAGE="${OPERAND_REPO}:${OPERAND_VERSION}"
  [ -n "$OPERATOR_NAMESPACE_OVERRIDE" ] && OPERATOR_NAMESPACE="$OPERATOR_NAMESPACE_OVERRIDE"
  [ -n "${OPERATOR_NAMESPACE:-}" ] || OPERATOR_NAMESPACE="$OPERATOR_DEFAULT_NS"
  PLUGIN_CMD="kubectl cnp"; PLUGIN_LABEL="kubectl-cnp"
  [ "$OPERATOR" = "cnpg" ] && { PLUGIN_CMD="kubectl cnpg"; PLUGIN_LABEL="kubectl-cnpg"; }
  INSTALL_PLUGIN="${INSTALL_PLUGIN:-no}"
  [ "$OPERATOR" = "pgd4k" ] && { BACKUP_ENABLED="no"; INSTALL_PLUGIN="no"; }
  BACKUP_ENABLED="${BACKUP_ENABLED:-no}"

  echo ""
  echo "Saved settings: $PLATFORM_LABEL, $OPERATOR_NAME $OPERATOR_VERSION,"
  echo "                $OPERAND_IMAGE, cluster '$CLUSTER_NAME' x$INSTANCES in '$CLUSTER_NAMESPACE'."
  if ! repo_has_access "$OPERATOR_REPO" "$OPERATOR_PUBLIC" || ! repo_has_access "$OPERAND_REPO" "$OPERAND_PUBLIC"; then
    echo ""
    echo "This token can't reach the operator or database image saved in the file -- please pick again."
    chain_operator
  fi

  # --- same cluster name / backup location, or new ----------------------------
  local saved_name="$CLUSTER_NAME" saved_dest="${BACKUP_DEST_PATH_INPUT:-}"
  MENU_DEFAULT=1 choose_from_menu "Cluster name:" \
    "Use the same cluster name ($saved_name)" \
    "Use a new cluster name"
  if [ "$CHOSEN_INDEX" = "2" ]; then
    CLUSTER_NAME="$(ask "New cluster name")"
    [ -n "$CLUSTER_NAME" ] || CLUSTER_NAME="$saved_name"
  fi
  if [ "$BACKUP_ENABLED" = "yes" ]; then
    MENU_DEFAULT=1 choose_from_menu "Backup location:" \
      "Use the same location (${saved_dest%/}/$CLUSTER_NAME)" \
      "Use a different bucket/path"
    if [ "$CHOSEN_INDEX" = "2" ]; then
      BACKUP_DEST_PATH_INPUT="$(ask "Destination bucket/path (e.g. s3://my-bucket/path)")"
      [ -n "$BACKUP_DEST_PATH_INPUT" ] || BACKUP_DEST_PATH_INPUT="$saved_dest"
    elif [ "$CLUSTER_NAME" = "$saved_name" ]; then
      echo "NOTE: same cluster name and same backup location. If the earlier cluster's backups are"
      echo "      still there, the new cluster would write into the same folder. Use a new name or a"
      echo "      different path to keep them apart (you can still change it on the review screen)."
    fi
  fi

  # --- platform-specific preparation (read-only; secrets are asked again) -------
  case "$PLATFORM" in
    docker)
      brew_install_or_die kind kind
      brew_install_or_die docker docker
      docker info >/dev/null 2>&1 || die "The Docker daemon isn't running. Start Docker Desktop / Colima / Rancher Desktop and re-run."
      local kn
      kn="$(ask "kind cluster name" "${KIND_NAME:-edb-lab}")"
      KIND_NAME="${kn#kind-}"
      if kind get clusters 2>/dev/null | grep -qx "$KIND_NAME"; then
        KIND_REUSE="yes"
        WORKER_NODES="$(kind get nodes --name "$KIND_NAME" 2>/dev/null | grep -c worker)"
        echo "kind cluster '$KIND_NAME' already exists -- it will be reused as-is ($WORKER_NODES worker node(s))."
      fi
      ;;
    crc)
      brew_install_or_die kubectl kubernetes-cli
      crc_check_running
      have oc || eval "$(crc oc-env 2>/dev/null)"
      brew_install_or_die oc openshift-cli
      WORKER_NODES=1
      ;;
    rosa)
      brew_install_or_die rosa rosa-cli
      brew_install_or_die oc openshift-cli
      brew_install_or_die aws awscli
      apply_worker_rules
      ;;
    ec2)
      brew_install_or_die aws awscli
      have ssh || die "ssh is required for the EC2 flow."
      [ -n "${AWS_REGION:-}" ] && AWS_REGION_CHOSEN="yes"
      [ -n "${AWS_REGION_LABEL:-}" ] || AWS_REGION_LABEL="${AWS_REGION:-}"
      collect_aws_credentials
      EC2_PREFIX="$(ask "Name prefix for the EC2 nodes" "${EC2_PREFIX:-edb-k8s-${USER:-user}}")"
      EC2_PREFIX="$(printf '%s' "$EC2_PREFIX" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9\n-' '-')"
      # RHEL image
      if [ -z "${EC2_AMI:-}" ] || ! awsc ec2 describe-images --image-ids "$EC2_AMI" >/dev/null 2>&1; then
        echo "The saved RHEL image is not available any more -- please pick again."
        ec2_pick_rhel
      fi
      [ -n "${EC2_ROOT_DEV:-}" ] || EC2_ROOT_DEV="/dev/sda1"
      [ -n "${EC2_INSTANCE_TYPE:-}" ] || ec2_pick_type
      EC2_VCPU="${EC2_VCPU:-2}"; EC2_MEM_MIB="${EC2_MEM_MIB:-4096}"
      # your IP changes between networks: detect it again
      local ip
      ip="$(curl -s --max-time 8 https://checkip.amazonaws.com 2>/dev/null | tr -d '[:space:]')"
      if echo "$ip" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' && [ "${EC2_ACCESS_CIDR:-}" != "$ip/32" ]; then
        echo "Your public IP is now $ip (the file has ${EC2_ACCESS_CIDR:-none})."
        MENU_DEFAULT=1 choose_from_menu "Allow SSH (22) and the Kubernetes API (6443) from:" \
          "$ip/32 (this machine, recommended)" "Keep the saved ${EC2_ACCESS_CIDR:-value}"
        [ "$CHOSEN_INDEX" = "1" ] && EC2_ACCESS_CIDR="$ip/32"
      fi
      [ -n "${EC2_ACCESS_CIDR:-}" ] || ec2_pick_key_and_ip
      # key pair
      if [ -n "${EC2_KEY_NAME:-}" ] && awsc ec2 describe-key-pairs --key-names "$EC2_KEY_NAME" >/dev/null 2>&1; then
        EC2_KEY_MODE="existing"
        [ -f "${EC2_PEM_PATH:-/nonexistent}" ] || ec2_pick_pem_path "$EC2_KEY_NAME"
      else
        echo "The saved key pair '${EC2_KEY_NAME:-}' does not exist in $AWS_REGION -- please pick again."
        ec2_pick_key_and_ip
      fi
      # security group
      EC2_VPC_ID="$(awsc ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text 2>/dev/null)"
      if [ -n "${EC2_SG_ID:-}" ] && awsc ec2 describe-security-groups --group-ids "$EC2_SG_ID" >/dev/null 2>&1; then
        EC2_SG_MODE="existing"; EC2_SG_ADD_RULES="yes"
      else
        echo "The saved security group is not available -- please pick again."
        ec2_pick_sg
      fi
      EC2_DISK_GB="${EC2_DISK_GB:-20}"
      [ -n "${EC2_TAG_K:-}" ] || ec2_pick_tag
      [ -n "${EC2_OWNER_EMAIL:-}" ] || ec2_pick_owner
      EC2_OWNER_NAME="${EC2_OWNER_NAME:-${EC2_OWNER_EMAIL%%@*}}"
      K8S_MINOR="${K8S_MINOR:-v1.33}"
      ;;
  esac

  # --- backup credentials (the only part of the backup setup that is asked again) ---
  if [ "$BACKUP_ENABLED" = "yes" ]; then
    REPLAY_BACKUP="yes"
    step_backup
  else
    BACKUP_METHOD=""; BACKUP_DEST_PATH=""
  fi
}

# ---------------------------------------------------------------------------
# Ask everything once, then review (with the option to change any answer)
# ---------------------------------------------------------------------------

SET_OPERATOR_VARS_DEFINED=yes
if [ -n "$CONFIG_FILE" ]; then
  replay_from_config
else
  step_token
  step_platform
  step_operator
  step_operand
  step_namespace
  step_cluster
  step_backup
  step_plugin
fi

while true; do
  derive_backup
  show_review
  if [ "$DRY_RUN" = "yes" ]; then
    echo ""
    echo "(--dry-run: nothing has been created or changed so far.)"
    GO_LABEL="Yes, set it up now with these settings"
  else
    GO_LABEL="Yes, go ahead with these settings"
  fi
  choose_from_menu "What would you like to do?" "$GO_LABEL" "Change a setting" "Quit (nothing will be created)"
  case "$CHOSEN_INDEX" in
    1) break ;;
    3) echo "Aborted -- nothing was created."; exit 0 ;;
  esac

  # Build the list from what exists on this platform, so each entry asks ONLY
  # about that one setting.
  L_TOK="EDB token"
  L_KIND="kind cluster name"
  L_WRK="Number of worker nodes"
  L_REG="AWS region (also re-asks RHEL image, instance type, key pair, security group)"
  L_CRED="AWS credentials"
  L_RHEL="RHEL version"
  L_TYPE="Instance type"
  L_DISK="Root volume size"
  L_KEY="Key pair and allowed IP (also re-asks security group)"
  L_SG="Security group"
  L_TAG="Office-hours (timezone) tag"
  L_OWN="OWNER tag (email)"
  L_PFX="Node name prefix"
  L_OPR="Operator (also re-asks its version)"
  L_OPV="Operator version only"
  L_OPD="Database flavor (also re-asks its version)"
  L_OPDV="Database version only"
  L_NS="Operator namespace"
  L_CLN="Cluster name"
  L_CLI="Number of instances"
  L_CLNS="Cluster namespace"
  L_BK="Backup configuration"
  L_PL="kubectl plugin (yes/no)"
  L_BACK="Back (change nothing)"
  CHG_OPTS=("$L_TOK")
  case "$PLATFORM" in
    docker) CHG_OPTS+=("$L_KIND"); [ "$KIND_REUSE" != "yes" ] && CHG_OPTS+=("$L_WRK") ;;
    ec2)    CHG_OPTS+=("$L_REG" "$L_CRED" "$L_RHEL" "$L_TYPE" "$L_WRK" "$L_DISK" "$L_KEY" "$L_SG" "$L_TAG" "$L_OWN" "$L_PFX") ;;
    rosa)   CHG_OPTS+=("$L_WRK") ;;
  esac
  CHG_OPTS+=("$L_OPR" "$L_OPV" "$L_OPD" "$L_OPDV" "$L_NS" "$L_CLN" "$L_CLI" "$L_CLNS")
  if [ "$OPERATOR" != "pgd4k" ]; then CHG_OPTS+=("$L_BK" "$L_PL"); fi
  CHG_OPTS+=("$L_BACK")
  choose_from_menu "Which setting do you want to change?" "${CHG_OPTS[@]}"
  case "$CHOSEN_LABEL" in
    "$L_TOK")
      step_token
      if ! repo_has_access "$OPERATOR_REPO" "$OPERATOR_PUBLIC" || ! repo_has_access "$OPERAND_REPO" "$OPERAND_PUBLIC"; then
        echo ""
        echo "The new token can't reach your current operator/database choice -- please pick again."
        chain_operator
      fi
      ;;
    "$L_KIND")
      KIND_NAME_INPUT="$(ask "kind cluster name" "$KIND_NAME")"
      KIND_NAME="${KIND_NAME_INPUT#kind-}"
      if kind get clusters 2>/dev/null | grep -qx "$KIND_NAME"; then
        KIND_REUSE="yes"
        WORKER_NODES="$(kind get nodes --name "$KIND_NAME" 2>/dev/null | grep -c worker)"
        echo "kind cluster '$KIND_NAME' already exists -- it will be reused as-is."
      else
        KIND_REUSE="no"
      fi
      ;;
    "$L_WRK") choose_worker_nodes; apply_worker_rules ;;
    "$L_REG")
      AWS_REGION_CHOSEN="no"; pick_aws_region
      ec2_pick_rhel; ec2_pick_type; ec2_pick_key_and_ip; ec2_pick_sg
      ;;
    "$L_CRED") collect_aws_credentials ;;
    "$L_RHEL") ec2_pick_rhel ;;
    "$L_TYPE") ec2_pick_type ;;
    "$L_DISK") ec2_pick_disk ;;
    "$L_KEY")  ec2_pick_key_and_ip; ec2_pick_sg ;;
    "$L_SG")   ec2_pick_sg ;;
    "$L_TAG")  ec2_pick_tag ;;
    "$L_OWN")  ec2_pick_owner ;;
    "$L_PFX")
      EC2_PREFIX="$(ask "Name prefix for the EC2 nodes" "$EC2_PREFIX")"
      EC2_PREFIX="$(printf '%s' "$EC2_PREFIX" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9\n-' '-')"
      ;;
    "$L_OPR")  chain_operator ;;
    "$L_OPV")  change_operator_version ;;
    "$L_OPD")  step_operand ;;
    "$L_OPDV") change_operand_version ;;
    "$L_NS")   step_namespace ;;
    "$L_CLN")  CLUSTER_NAME="$(ask "Name for the new cluster" "$CLUSTER_NAME")" ;;
    "$L_CLI")  INSTANCES="$(ask "Number of instances/pods" "$INSTANCES")" ;;
    "$L_CLNS") ask_cluster_namespace ;;
    "$L_BK")   step_backup ;;
    "$L_PL")   step_plugin ;;
  esac
done


save_config quiet

# ===========================================================================
# PROVISIONING -- from here on, things are actually created
# ===========================================================================

# ---------------------------------------------------------------------------
# Docker (Kubernetes): kind
# ---------------------------------------------------------------------------

provision_docker() {
  banner "Provisioning: Docker (Kubernetes) -- kind"
  if [ "$KIND_REUSE" = "yes" ]; then
    echo "Reusing existing kind cluster '$KIND_NAME'."
  else
    local cfg="$WORKDIR/kind-config.yaml" i=1
    {
      echo "kind: Cluster"
      echo "apiVersion: kind.x-k8s.io/v1alpha4"
      echo "nodes:"
      echo "- role: control-plane"
      while [ "$i" -le "$WORKER_NODES" ]; do
        echo "- role: worker"
        i=$((i+1))
      done
    } > "$cfg"
    echo "Creating kind cluster '$KIND_NAME' (1 control-plane + $WORKER_NODES worker node(s))..."
    kind create cluster --name "$KIND_NAME" --config "$cfg" || die "kind create cluster failed."
  fi
  kubectl config use-context "kind-${KIND_NAME}" >/dev/null
}

# ---------------------------------------------------------------------------
# OpenShift (CRC)
# ---------------------------------------------------------------------------

provision_crc() {
  banner "Provisioning: OpenShift (CRC)"
  eval "$(crc oc-env 2>/dev/null)" || true
  crc_check_running      # re-check: it may have stopped while you answered questions

  local creds pw url
  creds="$(crc console --credentials 2>/dev/null)"
  pw="$(echo "$creds"  | sed -nE "s/.*oc login -u kubeadmin -p ([^ ']+) (https[^ ']+).*/\1/p" | head -1)"
  url="$(echo "$creds" | sed -nE "s/.*oc login -u kubeadmin -p ([^ ']+) (https[^ ']+).*/\2/p" | head -1)"
  if [ -z "$pw" ] || [ -z "$url" ]; then
    echo "Could not read the kubeadmin credentials from 'crc console --credentials'."
    die "Log in yourself ('oc login -u kubeadmin ...') and re-run."
  fi
  oc login -u kubeadmin -p "$pw" "$url" --insecure-skip-tls-verify=true >/dev/null 2>&1 \
    || die "oc login to CRC failed."
  echo "Logged in to CRC as $(oc whoami) @ $(oc whoami --show-server 2>/dev/null)"
}

# ---------------------------------------------------------------------------
# OpenShift (ROSA)   -- NOT yet exercised against a live ROSA account
# ---------------------------------------------------------------------------

rosa_wait_ready() { # rosa_wait_ready name
  local st n=0
  while [ "$n" -lt 90 ]; do
    st="$(rosa describe cluster -c "$1" -o json 2>/dev/null | jq -r '.state // "unknown"')"
    echo "  [$(date +%H:%M:%S)] cluster state: $st"
    [ "$st" = "ready" ] && return 0
    case "$st" in error|uninstalling) return 1 ;; esac
    n=$((n+1)); sleep 30
  done
  return 1
}

rosa_oc_login() { # rosa_oc_login cluster_name api_url
  local name="$1" api="$2" u p t out host cur_srv cur_host n ok

  # 1) Already logged in to this very cluster (for example from an earlier run or the console)?
  host="${api#*://}"; host="${host%%:*}"
  if oc whoami >/dev/null 2>&1; then
    cur_srv="$(oc whoami --show-server 2>/dev/null)"
    cur_host="${cur_srv#*://}"; cur_host="${cur_host%%:*}"
    if [ "$cur_host" = "$host" ]; then
      echo ""
      echo "You are already logged in to '$name' as '$(oc whoami)'."
      MENU_DEFAULT=1 choose_from_menu "Use this existing login?" \
        "Yes, use it (recommended)" \
        "No, log in another way"
      if [ "$CHOSEN_INDEX" = "1" ]; then
        echo "Logged in as $(oc whoami) @ $(oc whoami --show-server 2>/dev/null)"
        return 0
      fi
    fi
  fi

  # 2) Otherwise pick a way to log in. A failed attempt comes back here instead of ending the run.
  while true; do
    choose_from_menu "How do you want to log in to the cluster?" \
      "Username and password (for example the cluster-admin you already have)" \
      "Token (oc login --token)" \
      "Create a new cluster-admin user with rosa (automatic)" \
      "Use my current oc session"
    case "$CHOSEN_INDEX" in
      1)
        api="$(ask "API URL" "$api")"
        u="$(ask "Username" "cluster-admin")"
        p="$(ask_secret "Password (input is hidden)")"
        echo "  Password received: $(mask_full "$p")"
        if out="$(oc login "$api" -u "$u" -p "$p" 2>&1)"; then break; fi
        echo "oc login failed:"; echo "$out" | sed 's/^/  /'
        echo "Check the user name and password and try again, or choose another way."
        ;;
      2)
        api="$(ask "API URL" "$api")"
        t="$(ask_secret "Token (input is hidden)")"
        echo "  Token received: $(mask_secret "$t")"
        if out="$(oc login "$api" --token="$t" 2>&1)"; then break; fi
        echo "oc login failed:"; echo "$out" | sed 's/^/  /'
        echo "Check the token and try again, or choose another way."
        ;;
      3)
        echo "Creating a cluster-admin user (this can take a few minutes to become usable)..."
        if out="$(rosa create admin -c "$name" -y 2>&1)"; then
          u="cluster-admin"
          p="$(echo "$out" | sed -nE 's/.*--password[ =]([^ ]+).*/\1/p' | head -1)"
          if [ -z "$p" ]; then
            echo "$out"; echo "Could not read the generated password. Choose another way."
            continue
          fi
          n=0; ok="no"
          while [ "$n" -lt 40 ]; do
            if oc login "$api" -u "$u" -p "$p" >/dev/null 2>&1; then ok="yes"; break; fi
            n=$((n+1)); echo "  waiting for cluster-admin to become active ($n/40)..."; sleep 15
          done
          if [ "$ok" = "yes" ]; then
            echo "  cluster-admin password (save it, it cannot be shown again): $(mask_secret "$p")"
            break
          fi
          echo "The new cluster-admin never became active. Choose another way."
        elif echo "$out" | grep -qi "already has"; then
          echo ""
          echo "A cluster-admin user already exists on '$name'. ROSA cannot show its password again,"
          echo "so a new one cannot be created next to it."
          choose_from_menu "What would you like to do?" \
            "Log in with the existing cluster-admin password" \
            "Delete that user and create a new one (new password)" \
            "Back to the login options"
          case "$CHOSEN_INDEX" in
            1)
              p="$(ask_secret "Password for cluster-admin (input is hidden)")"
              echo "  Password received: $(mask_full "$p")"
              if out="$(oc login "$api" -u cluster-admin -p "$p" 2>&1)"; then break; fi
              echo "oc login failed:"; echo "$out" | sed 's/^/  /'
              ;;
            2)
              echo "Deleting the existing cluster-admin and creating a new one..."
              rosa delete admin -c "$name" -y >/dev/null 2>&1 || echo "  (rosa delete admin reported a problem)"
              sleep 5
              if out="$(rosa create admin -c "$name" -y 2>&1)"; then
                u="cluster-admin"
                p="$(echo "$out" | sed -nE 's/.*--password[ =]([^ ]+).*/\1/p' | head -1)"
                n=0; ok="no"
                while [ -n "$p" ] && [ "$n" -lt 40 ]; do
                  if oc login "$api" -u "$u" -p "$p" >/dev/null 2>&1; then ok="yes"; break; fi
                  n=$((n+1)); echo "  waiting for cluster-admin to become active ($n/40)..."; sleep 15
                done
                if [ "$ok" = "yes" ]; then
                  echo "  new cluster-admin password (save it, it cannot be shown again): $(mask_secret "$p")"
                  break
                fi
                echo "The new cluster-admin never became active."
              else
                echo "$out" | sed 's/^/  /'
              fi
              ;;
          esac
        else
          echo "$out" | sed 's/^/  /'
          echo "rosa create admin failed. Choose another way."
        fi
        ;;
      4)
        if oc whoami >/dev/null 2>&1; then break; fi
        echo "There is no active oc session. Log in first (oc login ...) or choose another way."
        ;;
    esac
  done
  echo "Logged in as $(oc whoami) @ $(oc whoami --show-server 2>/dev/null)"
}

provision_rosa() {
  banner "Provisioning: OpenShift (ROSA)"
  local tok name api acct

  # --- Red Hat login --------------------------------------------------------
  if ! rosa whoami >/dev/null 2>&1; then
    choose_from_menu "You're not logged in to Red Hat (rosa). How do you want to log in?" \
      "Offline token (https://console.redhat.com/openshift/token/rosa)" \
      "Browser / SSO"
    if [ "$CHOSEN_INDEX" = "1" ]; then
      tok="$(ask_secret "Red Hat offline token (input is hidden)")"
      echo "  Token received: $(mask_secret "$tok")"
      rosa login --token="$tok" >/dev/null 2>&1 || die "rosa login failed."
    else
      rosa login --use-auth-code || die "rosa login failed."
    fi
  fi
  echo "Red Hat login OK: $(rosa whoami 2>/dev/null | sed -nE 's/^OCM Account Email:[[:space:]]*//p' | head -1)"

  choose_from_menu "Which ROSA cluster should be used?" \
    "Use an existing ROSA cluster" \
    "Create a new ROSA cluster (hosted control plane)"

  if [ "$CHOSEN_INDEX" = "1" ]; then
    # --- existing cluster ---------------------------------------------------
    local tsv n name_ id region ver
    tsv="$(rosa list clusters -o json 2>/dev/null \
        | jq -r '.[] | select(.state=="ready") | [.name, (.region.id // ""), (.openshift_version // "")] | @tsv')"
    local -a cn=() cl=()
    while IFS=$'\t' read -r name_ region ver; do
      [ -z "$name_" ] && continue
      cn+=("$name_"); cl+=("$name_   ($region, OpenShift $ver)")
    done <<< "$tsv"
    [ "${#cn[@]}" -gt 0 ] || die "No ready ROSA clusters found for this account. Re-run and choose 'Create a new ROSA cluster'."
    choose_from_menu "Ready ROSA clusters:" "${cl[@]}"
    name="${cn[$((CHOSEN_INDEX-1))]}"

    # scale the machine pool to the requested worker count?
    local pools pid cur
    pools="$(rosa list machinepools -c "$name" -o json 2>/dev/null)"
    pid="$(echo "$pools" | jq -r '.[0].id // empty')"
    cur="$(echo "$pools" | jq -r '.[0].replicas // empty')"
    if [ -n "$pid" ] && [ -n "$cur" ] && [ "$cur" != "$WORKER_NODES" ]; then
      echo "Machine pool '$pid' currently has $cur node(s); you asked for $WORKER_NODES."
      choose_from_menu "Scale it?" "Yes, scale '$pid' to $WORKER_NODES" "No, keep $cur"
      if [ "$CHOSEN_INDEX" = "1" ]; then
        rosa edit machinepool -c "$name" --replicas "$WORKER_NODES" "$pid" || die "Scaling the machine pool failed."
      fi
    fi
  else
    # --- create a new HCP cluster ---------------------------------------------
    collect_aws_credentials
    name="$(ask "ROSA cluster name (max 15 chars)" "edb-rosa")"
    local subnets
    subnets="$(ask "Subnet IDs for the cluster, comma-separated (public + private, in $AWS_REGION)")"
    [ -n "$subnets" ] || die "Subnet IDs are required for a hosted-control-plane cluster."

    echo "Verifying quota and permissions..."
    rosac verify quota || echo "WARNING: quota check reported a problem."
    rosac verify permissions || echo "WARNING: permissions check reported a problem."

    echo "Creating account roles (skipped by rosa if they already exist)..."
    rosac create account-roles --hosted-cp --mode auto --yes || die "Creating account roles failed."

    local oidc
    oidc="$(rosa list oidc-config -o json 2>/dev/null | jq -r '.[0].id // empty')"
    if [ -z "$oidc" ]; then
      echo "Creating an OIDC config..."
      rosac create oidc-config --mode auto --yes || die "Creating the OIDC config failed."
      oidc="$(rosa list oidc-config -o json 2>/dev/null | jq -r '.[0].id // empty')"
    fi
    [ -n "$oidc" ] || die "Could not determine the OIDC config id."

    echo "Creating operator roles with prefix '$name'..."
    rosac create operator-roles --hosted-cp --prefix "$name" --oidc-config-id "$oidc" \
      --installer-role-arn "arn:aws:iam::${AWS_ACCOUNT}:role/ManagedOpenShift-HCP-ROSA-Installer-Role" \
      --mode auto --yes || die "Creating operator roles failed."

    echo "Creating cluster '$name' with $WORKER_NODES compute node(s) (this takes ~15-20 minutes)..."
    rosac create cluster --cluster-name "$name" --sts --mode auto --hosted-cp \
      --region "$AWS_REGION" --oidc-config-id "$oidc" --operator-roles-prefix "$name" \
      --subnet-ids "$subnets" --replicas "$WORKER_NODES" --billing-account "$AWS_ACCOUNT" --yes \
      || die "rosa create cluster failed."
    rosa_wait_ready "$name" || die "The cluster did not become ready."
  fi

  api="$(rosa describe cluster -c "$name" -o json 2>/dev/null | jq -r '.api.url // empty')"
  rosa_oc_login "$name" "$api"
}

# ---------------------------------------------------------------------------
# EC2 (Kubernetes): RHEL nodes + kubeadm cluster
# ---------------------------------------------------------------------------

ssh_node() { # ssh_node ip command...
  local ip="$1"; shift
  ssh -i "$EC2_PEM_PATH" -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$WORKDIR/known_hosts" \
      -o ServerAliveInterval=30 -o LogLevel=ERROR "ec2-user@${ip}" "$@"
}

ec2_wait_ssh() {
  local ip="$1" n=0
  while [ "$n" -lt 60 ]; do
    if ssh -i "$EC2_PEM_PATH" -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$WORKDIR/known_hosts" \
         -o BatchMode=yes -o ConnectTimeout=5 -o LogLevel=ERROR "ec2-user@${ip}" true </dev/null 2>/dev/null; then
      return 0
    fi
    n=$((n+1)); sleep 5
  done
  return 1
}

ec2_authorize() { # ec2_authorize "<ip-permissions spec>"
  local out
  if out="$(awsc ec2 authorize-security-group-ingress --group-id "$EC2_SG_ID" --ip-permissions "$1" 2>&1)"; then
    return 0
  fi
  echo "$out" | grep -q 'InvalidPermission.Duplicate' && return 0
  if echo "$out" | grep -q 'RulesPerSecurityGroupLimitExceeded'; then
    EC2_SG_LIMIT_HIT="yes"
    return 1
  fi
  echo "$out" >&2
  return 1
}

ec2_create_sg() {
  local out
  echo "Creating security group '$EC2_SG_NAME'..."
  if out="$(awsc ec2 create-security-group --group-name "$EC2_SG_NAME" \
        --description "EDB Kubernetes nodes (cnpgd-forge)" --vpc-id "$EC2_VPC_ID" \
        --tag-specifications "ResourceType=security-group,Tags=[{Key=Name,Value=${EC2_SG_NAME}},{Key=${EC2_TAG_K},Value=${EC2_TAG_V}},{Key=OWNER,Value=${EC2_OWNER_EMAIL}},{Key=UserName,Value=${EC2_OWNER_NAME}}]" \
        --query GroupId --output text 2>"$WORKDIR/sg.err")"; then
    EC2_SG_ID="$out"
  elif grep -q 'InvalidGroup.Duplicate' "$WORKDIR/sg.err"; then
    EC2_SG_ID="$(awsc ec2 describe-security-groups --filters "Name=group-name,Values=$EC2_SG_NAME" "Name=vpc-id,Values=$EC2_VPC_ID" \
        --query 'SecurityGroups[0].GroupId' --output text)"
    echo "  a group with that name already exists -- reusing $EC2_SG_ID"
  else
    sed 's/^/  /' "$WORKDIR/sg.err"; die "create-security-group failed."
  fi
  EC2_SG_NEW_ID="$EC2_SG_ID"; EC2_SG_NEW_NAME="$EC2_SG_NAME"
  echo "  security group ready: $EC2_SG_NEW_ID ($EC2_SG_NEW_NAME) -- you can reuse it for future clusters"
}

ec2_apply_rules() { # returns 1 if the group's rule limit was hit
  EC2_SG_LIMIT_HIT="no"
  echo "Adding rules to $EC2_SG_ID: SSH + Kubernetes API from $EC2_ACCESS_CIDR, all traffic within the group..."
  ec2_authorize "IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=${EC2_ACCESS_CIDR},Description=cnpgd-forge-ssh}]"   || { [ "$EC2_SG_LIMIT_HIT" = "yes" ] && return 1; die "Could not add the SSH rule."; }
  ec2_authorize "IpProtocol=tcp,FromPort=6443,ToPort=6443,IpRanges=[{CidrIp=${EC2_ACCESS_CIDR},Description=cnpgd-forge-k8s-api}]" || { [ "$EC2_SG_LIMIT_HIT" = "yes" ] && return 1; die "Could not add the API rule."; }
  ec2_authorize "IpProtocol=-1,UserIdGroupPairs=[{GroupId=${EC2_SG_ID},Description=cnpgd-forge-intra-cluster}]"                  || { [ "$EC2_SG_LIMIT_HIT" = "yes" ] && return 1; die "Could not add the intra-cluster rule."; }
  return 0
}

ec2_launch_node() { # ec2_launch_node name subnet -> echoes instance id
  local name="$1" subnet="$2" id
  id="$(awsc ec2 run-instances \
      --image-id "$EC2_AMI" --instance-type "$EC2_INSTANCE_TYPE" --count 1 \
      --key-name "$EC2_KEY_NAME" --security-group-ids "$EC2_SG_ID" $EC2_SG_EXTRA_ID \
      --subnet-id "$subnet" --associate-public-ip-address \
      --block-device-mappings "DeviceName=${EC2_ROOT_DEV},Ebs={VolumeSize=${EC2_DISK_GB},VolumeType=gp3,DeleteOnTermination=true}" \
      --metadata-options "HttpTokens=required,HttpEndpoint=enabled" \
      --tag-specifications \
        "ResourceType=instance,Tags=[{Key=Name,Value=${name}},{Key=${EC2_TAG_K},Value=${EC2_TAG_V}},{Key=OWNER,Value=${EC2_OWNER_EMAIL}},{Key=UserName,Value=${EC2_OWNER_NAME}},{Key=created-by,Value=cnpgd-forge}]" \
        "ResourceType=volume,Tags=[{Key=Name,Value=${name}},{Key=${EC2_TAG_K},Value=${EC2_TAG_V}},{Key=OWNER,Value=${EC2_OWNER_EMAIL}},{Key=UserName,Value=${EC2_OWNER_NAME}},{Key=created-by,Value=cnpgd-forge}]" \
      --query 'Instances[0].InstanceId' --output text 2>"$WORKDIR/run.err")" || return 1
  echo "$id"
}

# Remote scripts ------------------------------------------------------------

write_node_prep_script() {
  cat > "$WORKDIR/node-prep.sh" <<'NODEPREP_EOF'
#!/usr/bin/env bash
# Runs as root on every node: OS prep + containerd + docker + kubeadm/kubelet/kubectl + helm
set -euo pipefail
: "${K8S_MINOR:?K8S_MINOR not set}"

echo "[prep] swap off, SELinux permissive, firewalld off"
swapoff -a || true
sed -i '/\sswap\s/ s/^/#/' /etc/fstab || true
setenforce 0 || true
sed -i 's/^SELINUX=enforcing/SELINUX=permissive/' /etc/selinux/config || true
systemctl disable --now firewalld 2>/dev/null || true

echo "[prep] kernel modules + sysctl"
cat >/etc/modules-load.d/k8s.conf <<EOT
overlay
br_netfilter
EOT
modprobe overlay
modprobe br_netfilter
cat >/etc/sysctl.d/99-k8s.conf <<EOT
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOT
sysctl --system >/dev/null

echo "[prep] base packages"
dnf -y install wget tar git jq python3 bash-completion
dnf -y install iproute-tc socat conntrack-tools || true

echo "[prep] docker + containerd"
curl -fsSL https://download.docker.com/linux/rhel/docker-ce.repo -o /etc/yum.repos.d/docker-ce.repo
dnf -y install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
mkdir -p /etc/containerd
containerd config default > /etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
systemctl enable --now containerd
systemctl restart containerd
systemctl enable --now docker
usermod -aG docker ec2-user || true

echo "[prep] kubeadm, kubelet, kubectl (${K8S_MINOR})"
cat >/etc/yum.repos.d/kubernetes.repo <<EOT
[kubernetes]
name=Kubernetes
baseurl=https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/rpm/
enabled=1
gpgcheck=1
gpgkey=https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/rpm/repodata/repomd.xml.key
exclude=kubelet kubeadm kubectl cri-tools kubernetes-cni
EOT
dnf -y install kubelet kubeadm kubectl --disableexcludes=kubernetes
systemctl enable --now kubelet

echo "[prep] helm"
curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash || echo "[prep] helm install failed (non-fatal)"

echo "[prep] done"
NODEPREP_EOF
}

write_cp_init_script() {
  cat > "$WORKDIR/cp-init.sh" <<'CPINIT_EOF'
#!/usr/bin/env bash
# Runs as root on the control-plane node.
set -euo pipefail
: "${CP_PRIVATE:?}" "${CP_PUBLIC:?}"

IGNORE_ARGS=()
if [ -n "${KUBEADM_IGNORE:-}" ]; then IGNORE_ARGS=(--ignore-preflight-errors="$KUBEADM_IGNORE"); fi

kubeadm init \
  --pod-network-cidr=10.244.0.0/16 \
  --apiserver-advertise-address="$CP_PRIVATE" \
  --apiserver-cert-extra-sans="$CP_PUBLIC" \
  --cri-socket unix:///run/containerd/containerd.sock \
  ${IGNORE_ARGS[@]+"${IGNORE_ARGS[@]}"}

mkdir -p /home/ec2-user/.kube
cp -f /etc/kubernetes/admin.conf /home/ec2-user/.kube/config
chown -R ec2-user:ec2-user /home/ec2-user/.kube

export KUBECONFIG=/etc/kubernetes/admin.conf
echo "[cp] installing flannel CNI"
kubectl apply -f https://github.com/flannel-io/flannel/releases/latest/download/kube-flannel.yml
echo "[cp] installing local-path-provisioner (default StorageClass for Postgres volumes)"
kubectl apply -f https://raw.githubusercontent.com/rancher/local-path-provisioner/v0.0.30/deploy/local-path-storage.yaml
kubectl patch storageclass local-path -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'
echo "[cp] done"
CPINIT_EOF
}

provision_ec2() {
  banner "Provisioning: EC2 (Kubernetes) in $AWS_REGION"
  local i n id out

  # --- key pair --------------------------------------------------------------
  if [ "$EC2_KEY_MODE" = "new" ]; then
    echo "Creating key pair '$EC2_KEY_NAME'..."
    mkdir -p "$HOME/.ssh"
    ( umask 077; awsc ec2 create-key-pair --key-name "$EC2_KEY_NAME" --key-type rsa --key-format pem \
        --query KeyMaterial --output text > "$EC2_PEM_PATH" ) || { rm -f "$EC2_PEM_PATH"; die "create-key-pair failed."; }
    chmod 400 "$EC2_PEM_PATH"
    echo "  private key saved: $EC2_PEM_PATH"
  fi

  # --- security group ---------------------------------------------------------
  if [ "$EC2_SG_MODE" = "new" ]; then
    ec2_create_sg
  fi
  if [ "$EC2_SG_ADD_RULES" = "yes" ] || [ "$EC2_SG_ADD_RULES" = "extra" ]; then
    if [ "$EC2_SG_ADD_RULES" = "yes" ] && ec2_apply_rules; then
      :
    else
      if [ "$EC2_SG_ADD_RULES" = "yes" ]; then
        echo ""
        echo "NOTE: $EC2_SG_ID has reached its inbound-rule limit, so the rules could not be added to it."
      fi
      echo "Creating an additional security group (${EC2_PREFIX}-sg) with the SSH / API / intra-cluster rules"
      echo "and attaching it to the nodes along with $EC2_SG_ID (the existing group is not modified)."
      EC2_BASE_SG_ID="$EC2_SG_ID"; EC2_BASE_SG_NAME="$EC2_SG_NAME"
      EC2_SG_NAME="${EC2_PREFIX}-sg"
      ec2_create_sg
      EC2_SG_EXTRA_ID="$EC2_SG_ID"
      ec2_apply_rules || die "Could not add rules to the new security group."
      EC2_SG_ID="$EC2_BASE_SG_ID"; EC2_SG_NAME="$EC2_BASE_SG_NAME"
      echo "  attached groups: $EC2_SG_ID + $EC2_SG_EXTRA_ID"
    fi
  fi

  # --- instances --------------------------------------------------------------
  local -a subnets=()
  for n in $(awsc ec2 describe-subnets --filters "Name=vpc-id,Values=$EC2_VPC_ID" "Name=default-for-az,Values=true" \
              --query 'Subnets[].SubnetId' --output text 2>/dev/null); do subnets+=("$n"); done
  [ "${#subnets[@]}" -gt 0 ] || die "No default subnets found in $EC2_VPC_ID."

  NODE_NAMES=(); NODE_IDS=(); NODE_PUB=(); NODE_PRIV=()
  EC2_SUBNET_ID=""
  echo "Launching the control-plane node..."
  for n in "${subnets[@]}"; do
    if id="$(ec2_launch_node "${EC2_PREFIX}-cp" "$n")"; then
      EC2_SUBNET_ID="$n"; NODE_NAMES+=("${EC2_PREFIX}-cp"); NODE_IDS+=("$id")
      break
    fi
    echo "  (subnet $n could not host $EC2_INSTANCE_TYPE, trying the next one)"
  done
  if [ -z "$EC2_SUBNET_ID" ]; then
    sed 's/^/  /' "$WORKDIR/run.err"
    die "Could not launch the control-plane instance."
  fi
  echo "  ${NODE_NAMES[0]} -> ${NODE_IDS[0]}"

  i=1
  while [ "$i" -le "$WORKER_NODES" ]; do
    if id="$(ec2_launch_node "${EC2_PREFIX}-worker-${i}" "$EC2_SUBNET_ID")"; then
      NODE_NAMES+=("${EC2_PREFIX}-worker-${i}"); NODE_IDS+=("$id")
      echo "  ${EC2_PREFIX}-worker-${i} -> $id"
    else
      sed 's/^/  /' "$WORKDIR/run.err"
      echo "Instances created so far: ${NODE_IDS[*]}"
      die "Could not launch worker $i."
    fi
    i=$((i+1))
  done

  echo "Waiting for the instances to reach 'running'..."
  awsc ec2 wait instance-running --instance-ids "${NODE_IDS[@]}" || die "Instances did not reach running: ${NODE_IDS[*]}"

  for ((i=0; i<${#NODE_IDS[@]}; i++)); do
    local tries=0 pair pub priv
    while [ "$tries" -lt 12 ]; do
      pair="$(awsc ec2 describe-instances --instance-ids "${NODE_IDS[$i]}" \
          --query 'Reservations[0].Instances[0].[PublicIpAddress,PrivateIpAddress]' --output text 2>/dev/null)"
      pub="$(echo "$pair" | awk '{print $1}')"; priv="$(echo "$pair" | awk '{print $2}')"
      [ -n "$pub" ] && [ "$pub" != "None" ] && break
      tries=$((tries+1)); sleep 5
    done
    [ -n "$pub" ] && [ "$pub" != "None" ] || die "Instance ${NODE_IDS[$i]} has no public IP (is the subnet public?)."
    NODE_PUB+=("$pub"); NODE_PRIV+=("$priv")
    echo "  ${NODE_NAMES[$i]}: public $pub / private $priv"
  done

  echo "Waiting for SSH on every node..."
  for ((i=0; i<${#NODE_PUB[@]}; i++)); do
    ec2_wait_ssh "${NODE_PUB[$i]}" || die "SSH to ${NODE_NAMES[$i]} (${NODE_PUB[$i]}) never came up. Check the security group allows $EC2_ACCESS_CIDR on port 22 and that your IP hasn't changed."
  done

  # --- install tools on every node (in parallel) --------------------------------
  write_node_prep_script
  write_cp_init_script
  echo ""
  echo "Installing containerd, docker, kubeadm, kubelet, kubectl and helm on all nodes (a few minutes)..."
  local -a pids=()
  for ((i=0; i<${#NODE_PUB[@]}; i++)); do
    ( ssh_node "${NODE_PUB[$i]}" "sudo env K8S_MINOR=$K8S_MINOR bash -s" < "$WORKDIR/node-prep.sh" \
        > "$WORKDIR/prep-${NODE_NAMES[$i]}.log" 2>&1 ) &
    pids+=($!)
  done
  local failed=0
  for ((i=0; i<${#pids[@]}; i++)); do
    if wait "${pids[$i]}"; then
      echo "  ${NODE_NAMES[$i]}: ready"
    else
      echo "  ${NODE_NAMES[$i]}: FAILED -- last log lines:"
      tail -15 "$WORKDIR/prep-${NODE_NAMES[$i]}.log" | sed 's/^/    /'
      failed=1
    fi
  done
  [ "$failed" = "0" ] || die "Node preparation failed (full logs: $WORKDIR/prep-*.log). The instances are still running: ${NODE_IDS[*]}"

  # --- control plane -----------------------------------------------------------
  echo ""
  echo "Initialising the Kubernetes control plane on ${NODE_NAMES[0]}..."
  ssh_node "${NODE_PUB[0]}" "sudo env CP_PRIVATE=${NODE_PRIV[0]} CP_PUBLIC=${NODE_PUB[0]} KUBEADM_IGNORE='${EC2_KUBEADM_IGNORE}' bash -s" \
      < "$WORKDIR/cp-init.sh" 2>&1 | tee "$WORKDIR/cp-init.log" | sed 's/^/  /'
  [ "${PIPESTATUS[0]}" = "0" ] || die "kubeadm init failed (log: $WORKDIR/cp-init.log)."

  # --- workers -------------------------------------------------------------------
  local join_cmd ignore_arg=""
  join_cmd="$(ssh_node "${NODE_PUB[0]}" "sudo kubeadm token create --print-join-command" </dev/null)"
  [ -n "$join_cmd" ] || die "Could not get the kubeadm join command."
  [ -n "$EC2_KUBEADM_IGNORE" ] && ignore_arg="--ignore-preflight-errors=$EC2_KUBEADM_IGNORE"
  for ((i=1; i<${#NODE_PUB[@]}; i++)); do
    echo "Joining ${NODE_NAMES[$i]}..."
    ssh_node "${NODE_PUB[$i]}" "sudo $join_cmd --cri-socket unix:///run/containerd/containerd.sock $ignore_arg" </dev/null 2>&1 \
      | sed 's/^/  /'
    [ "${PIPESTATUS[0]}" = "0" ] || die "${NODE_NAMES[$i]} failed to join the cluster."
  done

  # --- kubeconfig for this machine -----------------------------------------------
  mkdir -p "$HOME/.kube"
  EC2_KUBECONFIG="$HOME/.kube/${EC2_PREFIX}.kubeconfig"
  ssh_node "${NODE_PUB[0]}" "sudo cat /etc/kubernetes/admin.conf" </dev/null > "$EC2_KUBECONFIG.tmp" \
    || die "Could not fetch admin.conf."
  sed "s#server: https://.*:6443#server: https://${NODE_PUB[0]}:6443#" "$EC2_KUBECONFIG.tmp" > "$EC2_KUBECONFIG"
  rm -f "$EC2_KUBECONFIG.tmp"
  chmod 600 "$EC2_KUBECONFIG"
  export KUBECONFIG="$EC2_KUBECONFIG"
  echo "Kubeconfig saved: $EC2_KUBECONFIG"

  echo "Waiting for all nodes to be Ready..."
  kubectl wait --for=condition=Ready node --all --timeout=300s || die "Nodes did not become Ready."
  kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o name 2>/dev/null \
    | xargs -I{} kubectl label {} node-role.kubernetes.io/worker= --overwrite >/dev/null 2>&1 || true
  kubectl get nodes
}

# ---------------------------------------------------------------------------
# Provision the chosen platform
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# PGD4K on OpenShift: make sure an OLM-installed PG4K can see the PGD namespace
# (runbook phase 8). PGD4K creates Cluster objects in the cluster namespace; a
# PG4K operator whose OperatorGroup only targets its own namespace never
# reconciles them -> PGDGroups sit on "Waiting for nodes to be ready" forever.
# ---------------------------------------------------------------------------

ensure_pg4k_watches_cluster_ns() {
  [ "$IS_OPENSHIFT" = "yes" ] || return 0
  [ "$OPERATOR" = "pgd4k" ] || return 0

  echo ""
  echo "== Checking the existing PG4K operator (needed by PGD4K) =="
  local hub
  hub="$(oc get packagemanifests -n openshift-marketplace 2>/dev/null | grep -i -E 'global-cluster|pgd' | head -3)"
  if [ -n "$hub" ]; then
    echo "NOTE: OperatorHub lists a PGD package on this cluster:"
    echo "$hub" | sed 's/^/  /'
    echo "      This installer still uses EDB's manifest for PGD4K (the documented CLI path)."
  fi

  local line csv_ns csv_name csv_ver og_json og_name targets multi
  line="$(oc get csv -A -o json 2>/dev/null | jq -r '.items[]
      | select(.metadata.name | startswith("cloud-native-postgresql"))
      | select((.status.reason // "") != "Copied")
      | [.metadata.namespace, .metadata.name, .spec.version] | @tsv' | head -1)"
  if [ -z "$line" ]; then
    echo "No OLM-installed PG4K found -- PGD4K's bundled PG4K operator will be used."
    return 0
  fi
  IFS=$'\t' read -r csv_ns csv_name csv_ver <<< "$line"
  echo "Found PG4K $csv_ver ($csv_name) in namespace '$csv_ns'."

  # PGD v6 needs PG4K >= 1.28.0
  if [ "$(printf '%s\n%s\n' "1.28.0" "$csv_ver" | sort -V | head -1)" != "1.28.0" ]; then
    echo "WARNING: PGD4K needs PG4K >= 1.28.0, but $csv_ver is installed. Upgrade PG4K first."
    choose_from_menu "Continue anyway?" "No, stop here" "Yes, continue"
    [ "$CHOSEN_INDEX" = "1" ] && exit 1
  fi

  og_json="$(oc get operatorgroup -n "$csv_ns" -o json 2>/dev/null | jq -c '.items[0] // empty')"
  [ -n "$og_json" ] || return 0
  og_name="$(echo "$og_json" | jq -r '.metadata.name')"
  targets="$(echo "$og_json" | jq -r '(.spec.targetNamespaces // []) | join(",")')"
  if [ -z "$targets" ]; then
    echo "PG4K watches all namespaces -- nothing to change."
    return 0
  fi
  if echo ",$targets," | grep -q ",${CLUSTER_NAMESPACE},"; then
    echo "PG4K already watches '$CLUSTER_NAMESPACE' (targets: $targets)."
    return 0
  fi

  multi="$(oc get csv "$csv_name" -n "$csv_ns" -o json 2>/dev/null | jq -r '[.spec.installModes[] | select(.type=="MultiNamespace") | .supported][0] // false')"
  echo "PG4K's OperatorGroup '$og_name' only watches: $targets"
  echo "The PGD cluster lives in '$CLUSTER_NAMESPACE', so PG4K would never create its pods."
  if [ "$multi" != "true" ]; then
    echo "This PG4K install does not support watching several namespaces (MultiNamespace)."
    echo "Reinstall PG4K cluster-wide, or deploy PGD in one of: $targets"
    choose_from_menu "Continue anyway?" "No, stop here" "Yes, continue"
    [ "$CHOSEN_INDEX" = "1" ] && exit 1
    return 0
  fi
  choose_from_menu "Add '$CLUSTER_NAMESPACE' to the OperatorGroup '$og_name' in '$csv_ns'? (PG4K's operator restarts briefly; running Postgres pods are not touched.)" \
    "Yes, add it" \
    "No, I'll handle it myself"
  if [ "$CHOSEN_INDEX" = "1" ]; then
    local new
    new="$(echo "$og_json" | jq -c --arg ns "$CLUSTER_NAMESPACE" '(.spec.targetNamespaces // []) + [$ns] | unique')"
    oc patch operatorgroup "$og_name" -n "$csv_ns" --type merge -p "{\"spec\":{\"targetNamespaces\":$new}}" \
      || die "Could not patch the OperatorGroup."
    echo "Waiting for the PG4K operator to restart..."
    sleep 5
    oc rollout status deployment postgresql-operator-controller-manager -n "$csv_ns" --timeout=180s || true
  else
    echo "Skipped. Without this, PGDGroups stay on 'Waiting for nodes to be ready'."
  fi
}

case "$PLATFORM" in
  docker) provision_docker ;;
  ec2)    provision_ec2 ;;
  crc)    provision_crc ;;
  rosa)   provision_rosa ;;
esac
echo ""
echo "Using Kubernetes context: $($KUBECTL config current-context 2>/dev/null || echo unknown)"

# On OpenShift, EDB documents installing PG4K through OperatorHub / OLM
# (Subscription to cloud-native-postgresql in openshift-operators). Use that
# whenever the package is available; otherwise fall back to the plain manifest.
OLM_MODE="no"
if [ "$IS_OPENSHIFT" = "yes" ] && [ "$OPERATOR" = "pg4k" ]; then
  if oc get packagemanifests -n openshift-marketplace cloud-native-postgresql >/dev/null 2>&1; then
    OLM_MODE="yes"
    [ "$OPERATOR_NAMESPACE" != "openshift-operators" ] && \
      echo "NOTE: the OperatorHub install always uses 'openshift-operators' -- ignoring operator namespace '$OPERATOR_NAMESPACE'."
    OPERATOR_NAMESPACE="openshift-operators"
    OPERATOR_DEPLOYMENT="postgresql-operator-controller-manager"
    echo "OperatorHub package 'cloud-native-postgresql' found -- installing the operator via OLM (EDB's documented OpenShift method)."
  else
    echo "OperatorHub package 'cloud-native-postgresql' not found -- falling back to the plain manifest install."
  fi
fi

# ---------------------------------------------------------------------------
# Namespaces + pull secrets
# ---------------------------------------------------------------------------

echo ""
echo "== Setting up namespace '$OPERATOR_NAMESPACE' (operator) =="
$KUBECTL get namespace "$OPERATOR_NAMESPACE" >/dev/null 2>&1 || $KUBECTL create namespace "$OPERATOR_NAMESPACE"

$KUBECTL create secret docker-registry edb-pull-secret \
  -n "$OPERATOR_NAMESPACE" \
  --docker-server=docker.enterprisedb.com \
  --docker-username=k8s \
  --docker-password="$EDB_SUBSCRIPTION_TOKEN" \
  --dry-run=client -o yaml | $KUBECTL apply -f -

if [ "$CLUSTER_NAMESPACE" != "$OPERATOR_NAMESPACE" ]; then
  echo ""
  echo "== Setting up namespace '$CLUSTER_NAMESPACE' (cluster) =="
  $KUBECTL get namespace "$CLUSTER_NAMESPACE" >/dev/null 2>&1 || $KUBECTL create namespace "$CLUSTER_NAMESPACE"

  $KUBECTL create secret docker-registry edb-pull-secret \
    -n "$CLUSTER_NAMESPACE" \
    --docker-server=docker.enterprisedb.com \
    --docker-username=k8s \
    --docker-password="$EDB_SUBSCRIPTION_TOKEN" \
    --dry-run=client -o yaml | $KUBECTL apply -f -
fi

if [ "$BACKUP_ENABLED" = "yes" ]; then
  echo ""
  echo "== Creating backup credentials secret '$BACKUP_SECRET_NAME' in '$CLUSTER_NAMESPACE' =="
  if [ -n "$BACKUP_SESSION_TOKEN" ]; then
    $KUBECTL create secret generic "$BACKUP_SECRET_NAME" \
      --from-literal=ACCESS_KEY_ID="$BACKUP_ACCESS_KEY_ID" \
      --from-literal=ACCESS_SECRET_KEY="$BACKUP_SECRET_ACCESS_KEY" \
      --from-literal=ACCESS_SESSION_TOKEN="$BACKUP_SESSION_TOKEN" \
      -n "$CLUSTER_NAMESPACE" \
      --dry-run=client -o yaml | $KUBECTL apply -f -
  else
    $KUBECTL create secret generic "$BACKUP_SECRET_NAME" \
      --from-literal=ACCESS_KEY_ID="$BACKUP_ACCESS_KEY_ID" \
      --from-literal=ACCESS_SECRET_KEY="$BACKUP_SECRET_ACCESS_KEY" \
      -n "$CLUSTER_NAMESPACE" \
      --dry-run=client -o yaml | $KUBECTL apply -f -
  fi
fi

# ---------------------------------------------------------------------------
# cert-manager (required by pgd4k, and by the Barman Cloud Plugin)
# ---------------------------------------------------------------------------

ensure_cert_manager() {
  if $KUBECTL get pods -A 2>/dev/null | grep -qi cert-manager; then
    echo "cert-manager already present -- skipping install."
  else
    $KUBECTL apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.16.2/cert-manager.yaml
    echo "Waiting for cert-manager..."
    $KUBECTL rollout status deployment -n cert-manager cert-manager --timeout=180s || true
    $KUBECTL rollout status deployment -n cert-manager cert-manager-webhook --timeout=180s || true
    $KUBECTL rollout status deployment -n cert-manager cert-manager-cainjector --timeout=180s || true
  fi
}

if [ "$OPERATOR" = "pgd4k" ] || { [ "$BACKUP_ENABLED" = "yes" ] && [ "$BACKUP_METHOD" = "plugin" ]; }; then
  echo ""
  echo "== cert-manager =="
  ensure_cert_manager
fi

# ---------------------------------------------------------------------------
# Operator manifest: download, rename namespace, (pgd4k) auto-filter if PG4K
# is already installed elsewhere to avoid cluster-scoped object collisions.
# ---------------------------------------------------------------------------

echo ""
echo "== Installing $OPERATOR_NAME (version $OPERATOR_VERSION) into namespace '$OPERATOR_NAMESPACE' =="

if [ "$OLM_MODE" = "yes" ]; then
  # --- OpenShift: OperatorHub / OLM ---------------------------------------
  oc create secret docker-registry postgresql-operator-pull-secret \
    -n openshift-operators \
    --docker-server=docker.enterprisedb.com \
    --docker-username=k8s \
    --docker-password="$EDB_SUBSCRIPTION_TOKEN" \
    --dry-run=client -o yaml | oc apply -f -

  OLM_MINOR="$(echo "$OPERATOR_VERSION" | cut -d. -f1,2)"
  OLM_CHANNELS="$(oc get packagemanifest cloud-native-postgresql -n openshift-marketplace -o jsonpath='{.status.channels[*].name}' 2>/dev/null)"
  if echo " $OLM_CHANNELS " | grep -q " stable-v${OLM_MINOR} "; then
    OLM_CHANNEL="stable-v${OLM_MINOR}"
  else
    OLM_CHANNEL="fast"
    echo "NOTE: channel stable-v${OLM_MINOR} isn't offered here -- using 'fast' (latest release)."
  fi
  echo "Subscribing to channel '$OLM_CHANNEL' (OLM installs the newest patch release of that channel)."
  cat > "$WORKDIR/subscription.yaml" <<EOF
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: cloud-native-postgresql
  namespace: openshift-operators
spec:
  channel: ${OLM_CHANNEL}
  name: cloud-native-postgresql
  source: certified-operators
  sourceNamespace: openshift-marketplace
EOF
  oc apply -f "$WORKDIR/subscription.yaml" || die "Could not create the Subscription."

  echo "Waiting for OLM to install the operator (this can take a few minutes)..."
  OLM_N=0; OLM_CSV=""; OLM_PHASE=""
  while [ "$OLM_N" -lt 60 ]; do
    OLM_CSV="$(oc get subscription cloud-native-postgresql -n openshift-operators -o jsonpath='{.status.installedCSV}' 2>/dev/null)"
    if [ -n "$OLM_CSV" ]; then
      OLM_PHASE="$(oc get csv "$OLM_CSV" -n openshift-operators -o jsonpath='{.status.phase}' 2>/dev/null)"
      echo "  [$(date +%H:%M:%S)] $OLM_CSV: ${OLM_PHASE:-pending}"
      [ "$OLM_PHASE" = "Succeeded" ] && break
      [ "$OLM_PHASE" = "Failed" ] && break
    else
      echo "  [$(date +%H:%M:%S)] waiting for OLM to pick a version..."
    fi
    OLM_N=$((OLM_N+1)); sleep 10
  done
  [ "$OLM_PHASE" = "Succeeded" ] || die "The operator did not install (last phase: ${OLM_PHASE:-none}). Check: oc get csv,installplan,pods -n openshift-operators"
  echo "Installed operator: $OLM_CSV"
  OPERATOR_VERSION_INSTALLED="$OLM_CSV"
  echo "Waiting for the operator deployment to become ready..."
  $KUBECTL rollout status deployment -n "$OPERATOR_NAMESPACE" "$OPERATOR_DEPLOYMENT" --timeout=300s
else
RAW_MANIFEST="$WORKDIR/operator-raw.yaml"
case "$OPERATOR" in
  pg4k)
    curl -sL "$(printf "$OPERATOR_MANIFEST_TEMPLATE" "$OPERATOR_VERSION")" -o "$RAW_MANIFEST"
    ;;
  cnpg)
    MINOR="$(echo "$OPERATOR_VERSION" | cut -d. -f1,2)"
    curl -sL "$(printf "$OPERATOR_MANIFEST_TEMPLATE" "$MINOR" "$OPERATOR_VERSION")" -o "$RAW_MANIFEST"
    ;;
  pgd4k)
    curl -sL "$(printf "$OPERATOR_MANIFEST_TEMPLATE" "$OPERATOR_VERSION")" -o "$RAW_MANIFEST"
    ;;
esac

if [ ! -s "$RAW_MANIFEST" ]; then
  echo "Could not download the operator manifest for version $OPERATOR_VERSION. Check the version number and try again."
  exit 1
fi

FINAL_MANIFEST="$WORKDIR/operator-final.yaml"
if [ "$OPERATOR_NAMESPACE" = "$OPERATOR_DEFAULT_NS" ]; then
  cp "$RAW_MANIFEST" "$FINAL_MANIFEST"
else
  sed "s/${OPERATOR_DEFAULT_NS}/${OPERATOR_NAMESPACE}/g" "$RAW_MANIFEST" > "$FINAL_MANIFEST"
fi

if [ "$OPERATOR" = "pgd4k" ]; then
  if $KUBECTL get crd clusters.postgresql.k8s.enterprisedb.io >/dev/null 2>&1; then
    echo "An existing PG4K install was detected on this cluster -- filtering the bundled"
    echo "PG4K objects out of the pgd4k manifest to avoid colliding with it."
    python3 - "$FINAL_MANIFEST" "$WORKDIR/operator-filtered.yaml" <<'PYEOF'
import sys, yaml
src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    docs = list(yaml.safe_load_all(f))
keep = []
for d in docs:
    if not d:
        continue
    name = d.get('metadata', {}).get('name', '')
    if name.startswith('postgresql-operator') or 'postgresql.k8s.enterprisedb.io' in name:
        continue
    keep.append(d)
with open(dst, 'w') as f:
    yaml.dump_all(keep, f, default_flow_style=False, sort_keys=False)
print("wrote", len(keep), "objects")
PYEOF
    FINAL_MANIFEST="$WORKDIR/operator-filtered.yaml"
  fi
fi

$KUBECTL apply --server-side -f "$FINAL_MANIFEST"

if [ "$IS_OPENSHIFT" = "yes" ]; then
  echo "Binding the 'nonroot-v2' SCC to service account '$OPERATOR_SA' (OpenShift default SCC rejects this operator's fixed UID)."
  oc adm policy add-scc-to-user nonroot-v2 -z "$OPERATOR_SA" -n "$OPERATOR_NAMESPACE" >/dev/null 2>&1 || true
  [ "$OPERATOR" = "pgd4k" ] && oc adm policy add-scc-to-user nonroot-v2 -z postgresql-operator-manager -n "$OPERATOR_NAMESPACE" >/dev/null 2>&1 || true
  $KUBECTL rollout restart deployment/"$OPERATOR_DEPLOYMENT" -n "$OPERATOR_NAMESPACE" >/dev/null 2>&1 || true
fi

echo "Waiting for the operator deployment to become ready..."
$KUBECTL rollout status deployment -n "$OPERATOR_NAMESPACE" "$OPERATOR_DEPLOYMENT" --timeout=300s
fi

# ---------------------------------------------------------------------------
# Barman Cloud Plugin (only when backups were configured with that method)
# Must be installed into the SAME namespace as the operator.
# https://cloudnative-pg.io/plugin-barman-cloud/docs/installation/
# ---------------------------------------------------------------------------

if [ "$BACKUP_ENABLED" = "yes" ] && [ "$BACKUP_METHOD" = "plugin" ]; then
  echo ""
  echo "== Installing the Barman Cloud Plugin into '$OPERATOR_NAMESPACE' =="
  PLUGIN_RAW="$WORKDIR/barman-plugin-raw.yaml"
  PLUGIN_TAG="$(curl -fsSL --retry 3 https://api.github.com/repos/cloudnative-pg/plugin-barman-cloud/releases/latest 2>/dev/null | jq -r .tag_name 2>/dev/null)"
  PLUGIN_OK="no"
  # Try: latest tag, the 'latest' redirect, then a known-good pinned version.
  for PLUGIN_URL in \
      "${PLUGIN_TAG:+https://github.com/cloudnative-pg/plugin-barman-cloud/releases/download/${PLUGIN_TAG}/manifest.yaml}" \
      "https://github.com/cloudnative-pg/plugin-barman-cloud/releases/latest/download/manifest.yaml" \
      "https://github.com/cloudnative-pg/plugin-barman-cloud/releases/download/v0.15.0/manifest.yaml"; do
    [ -z "$PLUGIN_URL" ] && continue
    echo "Downloading the Barman Cloud Plugin manifest: $PLUGIN_URL"
    rm -f "$PLUGIN_RAW"
    if curl -fsSL --retry 3 --retry-delay 2 -o "$PLUGIN_RAW" "$PLUGIN_URL" && grep -q 'kind: CustomResourceDefinition' "$PLUGIN_RAW" 2>/dev/null; then
      PLUGIN_OK="yes"; break
    fi
    echo "  ...failed, trying the next source."
  done
  PLUGIN_APPLIED="no"
  if [ "$PLUGIN_OK" != "yes" ] && [ "$PLATFORM" = "ec2" ]; then
    echo ""
    echo "Could not download from this machine -- trying through the control-plane node (${NODE_NAMES[0]})..."
    if ssh_node "${NODE_PUB[0]}" "curl -fsSL --retry 3 https://github.com/cloudnative-pg/plugin-barman-cloud/releases/latest/download/manifest.yaml | sed 's/cnpg-system/${OPERATOR_NAMESPACE}/g' | kubectl apply -f -" </dev/null; then
      PLUGIN_OK="yes"; PLUGIN_APPLIED="yes"
      echo "Barman Cloud Plugin applied via the control-plane node."
    fi
  fi
  if [ "$PLUGIN_OK" != "yes" ]; then
    echo ""
    echo "ERROR: could not download the Barman Cloud Plugin manifest from GitHub."
    echo "Check network/proxy access to github.com, then install it by hand and re-run the cluster step:"
    echo "  curl -fsSL https://github.com/cloudnative-pg/plugin-barman-cloud/releases/latest/download/manifest.yaml \\"
    echo "    | sed 's/cnpg-system/${OPERATOR_NAMESPACE}/g' | $KUBECTL apply -f -"
    echo "The operator is installed; the cluster was NOT deployed (it needs the plugin)."
    exit 1
  fi
  if [ "$PLUGIN_APPLIED" != "yes" ]; then
    echo "Using plugin manifest from: $PLUGIN_URL"
    PLUGIN_FINAL="$WORKDIR/barman-plugin-final.yaml"
    if [ "$OPERATOR_NAMESPACE" = "cnpg-system" ]; then
      cp "$PLUGIN_RAW" "$PLUGIN_FINAL"
    else
      sed "s/cnpg-system/${OPERATOR_NAMESPACE}/g" "$PLUGIN_RAW" > "$PLUGIN_FINAL"
    fi
    $KUBECTL apply -f "$PLUGIN_FINAL" || { echo "ERROR: applying the Barman Cloud Plugin failed."; exit 1; }
  fi
  echo "Waiting for the Barman Cloud Plugin deployment to become ready..."
  $KUBECTL rollout status deployment -n "$OPERATOR_NAMESPACE" barman-cloud --timeout=300s \
    || { echo "ERROR: the Barman Cloud Plugin did not become ready."; exit 1; }
fi

# ---------------------------------------------------------------------------
# Deploy the cluster
# ---------------------------------------------------------------------------

echo ""
echo "== Deploying '$CLUSTER_NAME' ($INSTANCES instance(s)) in '$CLUSTER_NAMESPACE' =="

CLUSTER_MANIFEST="$WORKDIR/cluster.yaml"

if [ "$OPERATOR" = "pgd4k" ]; then
  ensure_pg4k_watches_cluster_ns
  $KUBECTL apply -n "$CLUSTER_NAMESPACE" -f \
    https://raw.githubusercontent.com/EnterpriseDB/edb-postgres-for-kubernetes-charts/main/hack/samples/issuer-selfsigned.yaml

  cat > "$CLUSTER_MANIFEST" <<EOF
apiVersion: pgd.k8s.enterprisedb.io/v1beta1
kind: PGDGroup
metadata:
  name: ${CLUSTER_NAME}
  namespace: ${CLUSTER_NAMESPACE}
spec:
  instances: ${INSTANCES}
  witnessInstances: 0
  imageName: ${OPERAND_IMAGE}
  imagePullSecrets:
  - name: edb-pull-secret
  pgd:
    parentGroup:
      name: world
      create: true
  cnp:
    storage:
      size: 1Gi
  connectivity:
    tls:
      mode: verify-ca
      clientCert:
        caCertSecret: client-ca-key-pair
        certManager:
          spec:
            issuerRef:
              name: client-ca-issuer
              kind: Issuer
              group: cert-manager.io
      serverCert:
        caCertSecret: server-ca-key-pair
        certManager:
          spec:
            issuerRef:
              name: server-ca-issuer
              kind: Issuer
              group: cert-manager.io
EOF
  $KUBECTL apply -n "$CLUSTER_NAMESPACE" -f "$CLUSTER_MANIFEST"
  echo ""
  echo "Watch it come up with: $KUBECTL get pgdgroups -n $CLUSTER_NAMESPACE -w"

else
  API_GROUP="postgresql.k8s.enterprisedb.io"
  PLUGIN_NAME="barman-cloud.cloudnative-pg.io"
  [ "$OPERATOR" = "cnpg" ] && API_GROUP="postgresql.cnpg.io"

  if [ "$BACKUP_ENABLED" = "yes" ] && [ "$BACKUP_METHOD" = "plugin" ]; then
    echo ""
    echo "== Creating ObjectStore '$BACKUP_OBJECTSTORE_NAME' in '$CLUSTER_NAMESPACE' =="
    OBJECTSTORE_MANIFEST="$WORKDIR/objectstore.yaml"
    cat > "$OBJECTSTORE_MANIFEST" <<EOF
apiVersion: barmancloud.cnpg.io/v1
kind: ObjectStore
metadata:
  name: ${BACKUP_OBJECTSTORE_NAME}
  namespace: ${CLUSTER_NAMESPACE}
spec:
  configuration:
    destinationPath: ${BACKUP_DEST_PATH}
    s3Credentials:
      accessKeyId:
        name: ${BACKUP_SECRET_NAME}
        key: ACCESS_KEY_ID
      secretAccessKey:
        name: ${BACKUP_SECRET_NAME}
        key: ACCESS_SECRET_KEY
EOF
    if [ -n "$BACKUP_SESSION_TOKEN" ]; then
      cat >> "$OBJECTSTORE_MANIFEST" <<EOF
      sessionToken:
        name: ${BACKUP_SECRET_NAME}
        key: ACCESS_SESSION_TOKEN
EOF
    fi
    cat >> "$OBJECTSTORE_MANIFEST" <<EOF
    wal:
      compression: gzip
EOF
    $KUBECTL apply -n "$CLUSTER_NAMESPACE" -f "$OBJECTSTORE_MANIFEST"
  fi

  cat > "$CLUSTER_MANIFEST" <<EOF
apiVersion: ${API_GROUP}/v1
kind: Cluster
metadata:
  name: ${CLUSTER_NAME}
  namespace: ${CLUSTER_NAMESPACE}
spec:
  instances: ${INSTANCES}
  imageName: ${OPERAND_IMAGE}
  imagePullSecrets:
  - name: edb-pull-secret
  storage:
    size: 1Gi
EOF

  if [ "$BACKUP_ENABLED" = "yes" ] && [ "$BACKUP_METHOD" = "barmanObjectStore" ]; then
    cat >> "$CLUSTER_MANIFEST" <<EOF
  backup:
    barmanObjectStore:
      destinationPath: ${BACKUP_DEST_PATH}
      s3Credentials:
        accessKeyId:
          name: ${BACKUP_SECRET_NAME}
          key: ACCESS_KEY_ID
        secretAccessKey:
          name: ${BACKUP_SECRET_NAME}
          key: ACCESS_SECRET_KEY
EOF
    if [ -n "$BACKUP_SESSION_TOKEN" ]; then
      cat >> "$CLUSTER_MANIFEST" <<EOF
        sessionToken:
          name: ${BACKUP_SECRET_NAME}
          key: ACCESS_SESSION_TOKEN
EOF
    fi
  elif [ "$BACKUP_ENABLED" = "yes" ] && [ "$BACKUP_METHOD" = "plugin" ]; then
    cat >> "$CLUSTER_MANIFEST" <<EOF
  plugins:
  - name: ${PLUGIN_NAME}
    isWALArchiver: true
    parameters:
      barmanObjectName: ${BACKUP_OBJECTSTORE_NAME}
EOF
  fi

  $KUBECTL apply -n "$CLUSTER_NAMESPACE" -f "$CLUSTER_MANIFEST"
  echo ""
  echo "Watch it come up with: $KUBECTL get cluster -n $CLUSTER_NAMESPACE -w"
fi

banner "Monitor and check your cluster"
echo "-- Connect to this cluster (copy & paste in any new terminal) --"
case "$PLATFORM" in
  docker)
    echo "  kubectl config use-context kind-${KIND_NAME}"
    echo "  kubectl get nodes"
    ;;
  ec2)
    echo "  export KUBECONFIG=$EC2_KUBECONFIG"
    echo "  kubectl get nodes"
    echo "  (works only from the IP you allowed: $EC2_ACCESS_CIDR)"
    ;;
  crc)
    echo "  eval \$(crc oc-env)"
    echo "  crc console --credentials      # shows the kubeadmin login command"
    echo "  oc login -u kubeadmin $(oc whoami --show-server 2>/dev/null || echo https://api.crc.testing:6443)"
    echo "  oc get nodes"
    ;;
  rosa)
    echo "  oc login $(oc whoami --show-server 2>/dev/null || echo '<your ROSA API URL>')"
    echo "  oc get nodes"
    ;;
esac
echo ""
echo "-- Operator --"
echo "  $KUBECTL get deployment -n $OPERATOR_NAMESPACE $OPERATOR_DEPLOYMENT"
echo "  $KUBECTL get pods -n $OPERATOR_NAMESPACE"
echo "  $KUBECTL logs -n $OPERATOR_NAMESPACE deployment/$OPERATOR_DEPLOYMENT -f"
echo ""
echo "-- Cluster / pods --"
if [ "$OPERATOR" = "pgd4k" ]; then
  echo "  $KUBECTL get pgdgroups -n $CLUSTER_NAMESPACE"
  echo "  $KUBECTL get pgdgroup $CLUSTER_NAME -n $CLUSTER_NAMESPACE -o yaml"
  echo "  $KUBECTL get cluster -n $CLUSTER_NAMESPACE"
  echo "  $KUBECTL get pods -n $CLUSTER_NAMESPACE"
  echo "  $KUBECTL describe pgdgroup $CLUSTER_NAME -n $CLUSTER_NAMESPACE"
else
  echo "  $KUBECTL get cluster $CLUSTER_NAME -n $CLUSTER_NAMESPACE"
  echo "  $KUBECTL get pods -n $CLUSTER_NAMESPACE -L role"
  echo "  $KUBECTL get pods -n $CLUSTER_NAMESPACE -L role -o wide     # NODE column = where each pod runs"
  echo "  $KUBECTL describe cluster $CLUSTER_NAME -n $CLUSTER_NAMESPACE"
  echo "  $PLUGIN_CMD status $CLUSTER_NAME -n $CLUSTER_NAMESPACE"
  echo "  $PLUGIN_CMD status $CLUSTER_NAME -n $CLUSTER_NAMESPACE --verbose"
  if [ "$INSTALL_PLUGIN" != "yes" ]; then
    echo "  (plugin not installed -- install it with:"
    if [ "$OPERATOR" = "pg4k" ]; then
      echo "   curl -sSfL https://github.com/EnterpriseDB/kubectl-cnp/raw/main/install.sh | sudo sh -s -- -b /usr/local/bin )"
    else
      echo "   curl -sSfL https://github.com/cloudnative-pg/cloudnative-pg/raw/main/hack/install-cnpg-plugin.sh | sudo sh -s -- -b /usr/local/bin )"
    fi
  fi
fi
if [ "$BACKUP_ENABLED" = "yes" ]; then
  echo ""
  echo "-- Backups --"
  echo "  $KUBECTL get backup -n $CLUSTER_NAMESPACE"
  if [ "$BACKUP_METHOD" = "plugin" ]; then
    echo "  $KUBECTL get objectstore -n $CLUSTER_NAMESPACE"
    echo "  $PLUGIN_CMD backup $CLUSTER_NAME -n $CLUSTER_NAMESPACE --method=plugin --plugin-name=barman-cloud.cloudnative-pg.io"
  else
    echo "  $PLUGIN_CMD backup $CLUSTER_NAME -n $CLUSTER_NAMESPACE --method=barmanObjectStore"
  fi
fi
if [ "$PLATFORM" = "ec2" ]; then
  echo ""
  echo "-- EC2 nodes --"
  echo "  export KUBECONFIG=$EC2_KUBECONFIG"
  for ((i=0; i<${#NODE_NAMES[@]}; i++)); do
    echo "  ssh -i $EC2_PEM_PATH ec2-user@${NODE_PUB[$i]}     # ${NODE_NAMES[$i]}"
  done
  echo "  NOTE: if you stop/start the instances their public IPs change and this kubeconfig will no longer"
  echo "        connect. For a cluster you keep, attach Elastic IPs (or SSH in and use kubectl on the control plane)."
  echo "  Tear down: aws ec2 terminate-instances --region $AWS_REGION --instance-ids ${NODE_IDS[*]}"
  if [ -n "${EC2_SG_NEW_ID:-}" ]; then
    echo "  Security group created for you: $EC2_SG_NEW_ID  ($EC2_SG_NEW_NAME)"
    echo "    Reuse it next time: choose 'Select an existing security group' and search '$EC2_SG_NEW_NAME'."
    echo "    It allows SSH + Kubernetes API from $EC2_ACCESS_CIDR and all traffic inside the group."
  fi
  [ -n "${EC2_SG_EXTRA_ID:-}" ] && echo "  Optional, only if you do not want to reuse the new group, delete it once the instances are gone: aws ec2 delete-security-group --region $AWS_REGION --group-id $EC2_SG_EXTRA_ID"
fi

# ---------------------------------------------------------------------------
# kubectl plugin install (runs last, on purpose -- after the operator and
# cluster are fully installed and configured, so a sudo/auth prompt here
# never blocks or delays the actual Postgres install above).
# ---------------------------------------------------------------------------

if [ "$INSTALL_PLUGIN" = "yes" ]; then
  banner "Installing $PLUGIN_LABEL"
  echo "You may be prompted for your sudo password..."
  if [ "$OPERATOR" = "pg4k" ]; then
    PLUGIN_INSTALL_URL="https://github.com/EnterpriseDB/kubectl-cnp/raw/main/install.sh"
    PLUGIN_BIN="/usr/local/bin/kubectl-cnp"
  else
    PLUGIN_INSTALL_URL="https://github.com/cloudnative-pg/cloudnative-pg/raw/main/hack/install-cnpg-plugin.sh"
    PLUGIN_BIN="/usr/local/bin/kubectl-cnpg"
  fi
  PLUGIN_TRY=1
  PLUGIN_INSTALLED="no"
  PLUGIN_SCRIPT="$WORKDIR/install-plugin.sh"
  # Choose where to install. /usr/local/bin needs admin rights; if this user has none
  # (or sudo is blocked), fall back to ~/.local/bin, which needs no sudo at all.
  PLUGIN_DIR="/usr/local/bin"; PLUGIN_SUDO=""
  if [ -w "$PLUGIN_DIR" ]; then
    :
  elif sudo -v 2>/dev/null; then
    PLUGIN_SUDO="sudo"
  else
    PLUGIN_DIR="$HOME/.local/bin"
    mkdir -p "$PLUGIN_DIR"
    echo "No admin (sudo) rights here -- installing $PLUGIN_LABEL into $PLUGIN_DIR instead."
  fi
  PLUGIN_BIN="$PLUGIN_DIR/$(basename "$PLUGIN_BIN")"
  while [ "$PLUGIN_TRY" -le 3 ]; do
    # Download the installer to a file first (the installer re-launches itself, which
    # misbehaves when piped on stdin). --http1.1 avoids the HTTP/2 framing errors seen
    # on some corporate networks; short timeouts so a stall doesn't hang for minutes.
    if curl -sSfL --http1.1 --connect-timeout 20 --retry 2 --retry-delay 2 --max-time 90 \
         -o "$PLUGIN_SCRIPT" "$PLUGIN_INSTALL_URL"; then
      $PLUGIN_SUDO sh "$PLUGIN_SCRIPT" -b "$PLUGIN_DIR" || true
    fi
    if [ -x "$PLUGIN_BIN" ] && [ "$(find "$PLUGIN_BIN" -mmin -10 2>/dev/null)" ]; then
      PLUGIN_INSTALLED="yes"; break
    fi
    echo "  ($PLUGIN_LABEL install attempt $PLUGIN_TRY of 3 did not complete)"
    PLUGIN_TRY=$((PLUGIN_TRY+1))
    sleep 3
  done
  if [ "$PLUGIN_INSTALLED" != "yes" ] && [ -x "$PLUGIN_BIN" ]; then
    echo "An existing $PLUGIN_LABEL was found ($PLUGIN_BIN) -- keeping it."
    PLUGIN_INSTALLED="yes"
  fi
  if [ "$PLUGIN_INSTALLED" = "yes" ]; then
    case ":$PATH:" in
      *":$PLUGIN_DIR:"*) ;;
      *) echo ""
         echo "NOTE: $PLUGIN_DIR is not on your PATH. Add it so 'kubectl ${PLUGIN_LABEL#kubectl-}' works:"
         echo "  export PATH=\"$PLUGIN_DIR:\$PATH\"        # add this line to ~/.zshrc to keep it"
         ;;
    esac
  fi
  if [ "$PLUGIN_INSTALLED" = "yes" ]; then
    echo "$PLUGIN_LABEL installed: $PLUGIN_BIN"
  else
    echo ""
    echo "WARNING: $PLUGIN_LABEL could not be installed (GitHub downloads may be slow or blocked from here)."
    echo "Your cluster is fine -- only the helper command is missing. Install it later with:"
    echo "  mkdir -p ~/.local/bin && curl -sSfL --http1.1 $PLUGIN_INSTALL_URL | sh -s -- -b ~/.local/bin"
    echo "  export PATH=\"\$HOME/.local/bin:\$PATH\""
    echo "Until then use plain kubectl, e.g.  $KUBECTL get cluster -n $CLUSTER_NAMESPACE"
    INSTALL_PLUGIN="failed"
  fi
fi

save_config final
banner "Summary"
echo "Platform:           $PLATFORM_LABEL$([ "$PLATFORM" = "docker" ] && echo " (kind: $KIND_NAME)")"
if [ "$PLATFORM" = "crc" ]; then
  echo "Worker nodes:       1 (CRC is single-node; all instances share it)"
else
  echo "Worker nodes:       $WORKER_NODES"
fi
echo "Operator:           $OPERATOR_NAME $OPERATOR_VERSION"
echo "Operand:            $OPERAND ($OPERAND_IMAGE)"
echo "Operator namespace: $OPERATOR_NAMESPACE"
echo "Cluster namespace:  $CLUSTER_NAMESPACE"
echo "Cluster name:       $CLUSTER_NAME"
echo "Instances:          $INSTANCES"
if [ "$BACKUP_ENABLED" = "yes" ]; then
  echo "Backups:            enabled ($BACKUP_METHOD, secret: $BACKUP_SECRET_NAME, dest: $BACKUP_DEST_PATH)"
else
  echo "Backups:            not configured"
fi
if [ "$OPERATOR" != "pgd4k" ]; then
  if [ "$INSTALL_PLUGIN" = "yes" ]; then
    PLUGIN_SUMMARY="installed ($PLUGIN_CMD)"
  elif [ "$INSTALL_PLUGIN" = "failed" ]; then
    PLUGIN_SUMMARY="install FAILED -- see the warning above"
  else
    PLUGIN_SUMMARY="not installed"
  fi
  echo "Plugin:             $PLUGIN_SUMMARY"
fi
[ -n "${EC2_SG_NEW_ID:-}" ] && echo "Security group:     $EC2_SG_NEW_ID ($EC2_SG_NEW_NAME) -- new, reusable for future clusters"
[ -n "${SAVED_CONFIG_PATH:-}" ] && echo "Saved config:       $SAVED_CONFIG_PATH   (re-create with: cnpgd-forge --config $SAVED_CONFIG_PATH)"
echo "Generated files:    ${CLUSTER_MANIFEST:-}"
[ -n "${FINAL_MANIFEST:-}" ] && echo "                    $FINAL_MANIFEST"
