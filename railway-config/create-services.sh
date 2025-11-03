#!/usr/bin/env bash
# create-services.sh - Flexible script to create Railway services for PostgreSQL HA cluster
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ===== DEFAULT CONFIGURATION =====
PG_COUNT=4
PGPOOL_COUNT=2
PREFIX=""
CREDENTIALS_FILE=""

# ===== PARSE ARGUMENTS =====
while [[ $# -gt 0 ]]; do
  case $1 in
    --prefix)
      PREFIX="$2"
      shift 2
      ;;
    --pg-count)
      PG_COUNT="$2"
      shift 2
      ;;
    --pgpool-count)
      PGPOOL_COUNT="$2"
      shift 2
      ;;
    --credentials)
      CREDENTIALS_FILE="$2"
      shift 2
      ;;
    -h|--help)
      cat << 'HELP'
Usage: ./create-services.sh [OPTIONS]

Create and configure PostgreSQL HA cluster services on Railway.

Options:
  --prefix <name>            Service name prefix (e.g., stg, prod)
  --pg-count <number>        Number of PostgreSQL nodes (default: 4)
  --pgpool-count <number>    Number of PgPool nodes (default: 2)
  --credentials <file>       Path to credentials file (optional)
  -h, --help                 Show this help message

Examples:
  ./create-services.sh                                  # Default: 4 PG, 2 PgPool
  ./create-services.sh --prefix stg --pg-count 3        # Staging: 3 PG
  ./create-services.sh --prefix prod --pg-count 4 --pgpool-count 2

HELP
      exit 0
      ;;
    *)
      echo "❌ Unknown option: $1"
      echo "Run './create-services.sh --help' for usage"
      exit 1
      ;;
  esac
done

# ===== SERVICE NAMES =====
if [[ -n "$PREFIX" ]]; then
  PG_BASE="${PREFIX}-pg"
  PGPOOL_BASE="${PREFIX}-pgpool"
  HAPROXY_SERVICE="${PREFIX}-haproxy"
  WITNESS_SERVICE="${PREFIX}-witness"
else
  PG_BASE="pg"
  PGPOOL_BASE="pgpool"
  HAPROXY_SERVICE="haproxy"
  WITNESS_SERVICE="witness"
fi

echo "=================================================="
echo "  Creating Railway Services & Setting Variables"
echo "=================================================="
echo "  Prefix: ${PREFIX:-<none>}"
echo "  PostgreSQL nodes: $PG_COUNT"
echo "  PgPool nodes: $PGPOOL_COUNT"
echo "=================================================="
echo ""

# Check Railway CLI
if ! command -v railway &> /dev/null; then
    echo "❌ Railway CLI not found"
    echo "Install: npm i -g @railway/cli"
    exit 1
fi

# Check authentication
if ! railway whoami &> /dev/null; then
    echo "❌ Not logged in to Railway"
    echo "Run: railway login"
    exit 1
fi

echo "✅ Railway CLI authenticated"
echo ""

# Check if project is linked (be tolerant: some CLI versions can abort; capture output and warn rather than hard-failing)
STATUS_OUT=$(railway status 2>/dev/null || true)
if [[ -z "$STATUS_OUT" ]] || ! echo "$STATUS_OUT" | grep -q "Project:"; then
  echo "⚠️  Could not reliably read 'railway status' output (CLI may have failed)."
  echo "Run: railway link  # to ensure this directory is linked to a project"
  echo "Continuing, but some operations may require an active linked service/project."
else
  echo "Current project:"
  echo "$STATUS_OUT"
  echo ""
fi

# Read credentials file
if [[ -z "$CREDENTIALS_FILE" ]]; then
  # Avoid set -e pipeline exit when no files match
  CREDENTIALS_FILE=$(ls -t "$SCRIPT_DIR"/../railway-credentials-*.txt 2>/dev/null | head -1 || true)
  CREDENTIALS_FILE=${CREDENTIALS_FILE:-}
fi

if [[ -z "$CREDENTIALS_FILE" ]]; then
    echo "❌ No credentials file found"
    echo "Run: ./setup-variables.sh first"
    echo "Or specify with: --credentials <file>"
    exit 1
fi

echo "Using credentials from: $(basename "$CREDENTIALS_FILE")"
echo ""

# Parse passwords from credentials file
POSTGRES_PASSWORD=$(grep "^POSTGRES_PASSWORD=" "$CREDENTIALS_FILE" | cut -d'=' -f2)
REPMGR_PASSWORD=$(grep "^REPMGR_PASSWORD=" "$CREDENTIALS_FILE" | cut -d'=' -f2)
APP_READONLY_PASSWORD=$(grep "^APP_READONLY_PASSWORD=" "$CREDENTIALS_FILE" | cut -d'=' -f2)
APP_READWRITE_PASSWORD=$(grep "^APP_READWRITE_PASSWORD=" "$CREDENTIALS_FILE" | cut -d'=' -f2)
PCP_PASSWORD=$(grep "^PCP_PASSWORD=" "$CREDENTIALS_FILE" | cut -d'=' -f2)
HAPROXY_STATS_PASSWORD=$(grep "^HAPROXY_STATS_PASSWORD=" "$CREDENTIALS_FILE" | cut -d'=' -f2)

# Function to create service and set variables
create_service_with_vars() {
  local service_name=$1
  shift
  local vars=("$@")

  echo "📦 Creating service: $service_name"

  # Create empty service non-interactively by piping a single newline to bypass the
  # "Enter a variable" interactive prompt. This follows the user's simple flow.
  echo "  Creating service (non-interactive)..."
  if printf '\n' | railway add -s "$service_name" >/dev/null 2>&1; then
    echo "  ✅ Service created (or already exists)"
  else
    # Fallback: try without piping (some CLI versions behave differently)
    echo "  ⚠️  Service creation returned non-zero, trying fallback..."
    if railway add --service "$service_name" >/dev/null 2>&1; then
      echo "  ✅ Service created (fallback)"
    else
      echo "  ⚠️  Failed to create service (it may already exist or require manual input). Continuing and attempting to set variables."
    fi
  fi

  # Attempt to link to the service so subsequent volume/variable commands operate on it
  if railway service "$service_name" >/dev/null 2>&1; then
    echo "  🔗 Linked to $service_name"
  else
    echo "  ⚠️  Could not link to $service_name (service may not exist or name differs)"
  fi

  # Set variables for this service, using the --service flag to avoid relying on linked context
  echo "  Setting variables for service: $service_name"
  if [ ${#vars[@]} -gt 0 ]; then
    for var in "${vars[@]}"; do
      if railway variables --service "$service_name" --set "$var" --skip-deploys >/dev/null 2>&1; then
        echo "    set: ${var%%=*}"
      else
        echo "    ⚠️  failed to set: ${var%%=*} (set manually in Dashboard)"
      fi
    done
  else
    echo "  (no variables to set)"
  fi

  echo ""
}

# Function to add volume to service
add_volume_to_service() {
    local service_name=$1
    local mount_path=$2
    
    echo "  💾 Adding volume to $service_name..."
    
    # Link to service first
    railway service "$service_name"
    
    # Add volume
    if railway volume add --mount-path "$mount_path" 2>&1; then
        echo "  ✅ Volume added (mount: $mount_path)"
    else
        echo "  ⚠️  Could not add volume via CLI - add manually in Dashboard"
    fi
}

# GitHub repo
GITHUB_REPO="hiendt2907/pg-ha-repo"

echo "=================================================="
echo "Step 1: Setting Shared Variables"
echo "=================================================="
echo ""

# Set shared variables (project-level, no service needed)
echo "Setting project-level shared variables..."
if railway variables \
    --set "POSTGRES_PASSWORD=$POSTGRES_PASSWORD" \
    --set "REPMGR_PASSWORD=$REPMGR_PASSWORD" \
    --set "APP_READONLY_PASSWORD=$APP_READONLY_PASSWORD" \
    --set "APP_READWRITE_PASSWORD=$APP_READWRITE_PASSWORD" \
    --set "PCP_PASSWORD=$PCP_PASSWORD" \
    --set "HAPROXY_STATS_PASSWORD=$HAPROXY_STATS_PASSWORD" \
    --set "REPMGR_PROMOTE_MAX_LAG_SECS=5" \
    --skip-deploys 2>&1; then
    echo "✅ Shared variables set"
else
    echo "⚠️  Could not set shared variables via CLI"
    echo "   Please set them manually in Railway Dashboard → Shared Variables"
fi
echo ""

echo "=================================================="
echo "Step 2: Creating PostgreSQL Services"
echo "=================================================="
echo ""

# Create PostgreSQL data nodes dynamically
for i in $(seq 1 $PG_COUNT); do
  service_name="${PG_BASE}-${i}"
  
  # Build PEERS list
  peers=""
  for j in $(seq 1 $PG_COUNT); do
    peers="${peers}\${{${PG_BASE}-${j}.RAILWAY_PRIVATE_DOMAIN}},"
  done
  peers="${peers%,}"
  
  create_service_with_vars "$service_name" \
      "NODE_NAME=\${{RAILWAY_PRIVATE_DOMAIN}}" \
      "NODE_ID=$i" \
      "NODE_PRIORITY=$((110-i*10))" \
      "PEERS=$peers" \
      "PRIMARY_HOST=\${{${PG_BASE}-1.RAILWAY_PRIVATE_DOMAIN}}"
done

# Create witness with variables
create_service_with_vars "$WITNESS_SERVICE" \
    "NODE_NAME=\${{RAILWAY_PRIVATE_DOMAIN}}" \
    "NODE_ID=100" \
    "NODE_PRIORITY=0" \
    "IS_WITNESS=true" \
    "PEERS=$(for j in $(seq 1 $PG_COUNT); do echo -n "\${{${PG_BASE}-${j}.RAILWAY_PRIVATE_DOMAIN}},"; done | sed 's/,$//')" \
    "PRIMARY_HOST=\${{${PG_BASE}-1.RAILWAY_PRIVATE_DOMAIN}}"

echo "=================================================="
echo "Step 3: Creating PgPool Services"
echo "=================================================="
echo ""

# Build PG_BACKENDS dynamically
pg_backends=""
for j in $(seq 1 $PG_COUNT); do
  pg_backends="${pg_backends}\${{${PG_BASE}-${j}.RAILWAY_PRIVATE_DOMAIN}}:5432,"
done
pg_backends="${pg_backends%,}"

# Create PgPool nodes dynamically
for i in $(seq 1 $PGPOOL_COUNT); do
  service_name="${PGPOOL_BASE}-${i}"
  
  # Determine other pgpool
  other_id=$(( (i % PGPOOL_COUNT) + 1 ))
  other_pgpool="${PGPOOL_BASE}-${other_id}"
  
  create_service_with_vars "$service_name" \
      "PGPOOL_NODE_ID=$((i-1))" \
      "PGPOOL_HOSTNAME=\${{RAILWAY_PRIVATE_DOMAIN}}" \
      "PG_BACKENDS=$pg_backends" \
      "EXPORT_PLAINTEXT_POOLPWD=false" \
      "OTHER_PGPOOL_HOSTNAME=\${{${other_pgpool}.RAILWAY_PRIVATE_DOMAIN}}" \
      "OTHER_PGPOOL_PORT=5432" \
      "PGPOOL_WAIT_RETRIES=600" \
      "PGPOOL_WAIT_INTERVAL=2"
done

echo "=================================================="
echo "Step 4: Creating HAProxy Service"
echo "=================================================="
echo ""

# Build PGPOOL_BACKENDS dynamically
pgpool_backends=""
for i in $(seq 1 $PGPOOL_COUNT); do
  pgpool_backends="${pgpool_backends}\${{${PGPOOL_BASE}-${i}.RAILWAY_PRIVATE_DOMAIN}}:5432,"
done
pgpool_backends="${pgpool_backends%,}"

# Create haproxy with variables
create_service_with_vars "$HAPROXY_SERVICE" \
    "PGPOOL_BACKENDS=$pgpool_backends" \
    "HAPROXY_STATS_PORT=8404" \
    "HAPROXY_STATS_USER=admin"

echo "=================================================="
echo "Step 5: Adding Volumes to PostgreSQL Services"
echo "=================================================="
echo ""

# Add volumes to PostgreSQL data nodes
for i in $(seq 1 $PG_COUNT); do
    service="${PG_BASE}-${i}"
    echo "Adding volume to $service..."
    add_volume_to_service "$service" "/var/lib/postgresql/data"
    echo ""
done

# Add volume to witness
echo "Adding volume to $WITNESS_SERVICE..."
add_volume_to_service "$WITNESS_SERVICE" "/var/lib/postgresql/data"
echo ""

echo "=================================================="
echo "✅ All Services Created with Variables & Volumes!"
echo "=================================================="
echo ""
echo "📋 NEXT STEPS - Go to Railway Dashboard:"
echo ""
echo "1. Open Railway Dashboard:"
echo "   https://railway.app/dashboard"
echo ""
echo "2. Set Shared Variables:"
echo "   ───────────────────────"
echo "   Go to: Project Settings → Shared Variables"
echo "   Copy from: $CREDENTIALS_FILE"
echo ""
echo "3. For EACH service, connect GitHub repo:"
echo ""
echo "   PostgreSQL Services (${PG_BASE}-1 to ${PG_BASE}-${PG_COUNT}, ${WITNESS_SERVICE}):"
echo "   ────────────────────────────────────────────────────────"
echo "   • Settings → Source → Connect Repo"
echo "   • Root Directory: /"
echo "   • Dockerfile Path: postgresql-cluster/postgresql/Dockerfile"
echo ""
echo "   PgPool Services (${PGPOOL_BASE}-1 to ${PGPOOL_BASE}-${PGPOOL_COUNT}):"
echo "   ─────────────────────────────────────────────────────"
echo "   • Settings → Source → Connect Repo"
echo "   • Root Directory: /"
echo "   • Dockerfile Path: postgresql-cluster/pgpool/Dockerfile"
echo ""
echo "   HAProxy Service (${HAPROXY_SERVICE}):"
echo "   ───────────────────────────────────"
echo "   • Settings → Source → Connect Repo"
echo "   • Root Directory: /"
echo "   • Dockerfile Path: postgresql-cluster/haproxy/Dockerfile"
echo "   • Settings → Networking → Generate Domain ✅"
echo ""
echo "4. Verify Volumes (should be auto-created):"
echo "   ${PG_BASE}-1 to ${PG_BASE}-${PG_COUNT}, ${WITNESS_SERVICE}: /var/lib/postgresql/data"
echo ""
echo "5. Deploy in order:"
echo "   a. Deploy ${PG_BASE}-1 → wait until Active"
echo "   b. Deploy ${PG_BASE}-2 to ${PG_BASE}-${PG_COUNT} → wait until Active"
echo "   c. Deploy ${WITNESS_SERVICE} → wait until Active"
echo "   d. Deploy ${PGPOOL_BASE}-1 to ${PGPOOL_BASE}-${PGPOOL_COUNT} → wait until Active"
echo "   e. Deploy ${HAPROXY_SERVICE} → wait until Active"
echo ""
echo "6. Verify cluster:"
echo "   railway link -s ${PG_BASE}-1"
echo "   railway run su - postgres -c 'repmgr cluster show'"
echo ""
echo "=================================================="
echo "📄 Credentials: $CREDENTIALS_FILE"
echo "=================================================="

