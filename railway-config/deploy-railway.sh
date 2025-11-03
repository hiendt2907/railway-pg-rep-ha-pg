#!/usr/bin/env bash
# deploy-railway.sh - Helper script to deploy PostgreSQL HA cluster to Railway
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# ===== DEFAULT CONFIGURATION =====
PG_COUNT=4
PGPOOL_COUNT=2
PREFIX=""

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
    -h|--help)
      echo "Usage: $0 [OPTIONS]"
      echo ""
      echo "Options:"
      echo "  --prefix <name>         Service name prefix (e.g., stg, prod)"
      echo "  --pg-count <number>     Number of PostgreSQL nodes (default: 4)"
      echo "  --pgpool-count <number> Number of PgPool nodes (default: 2)"
      echo "  -h, --help             Show this help message"
      echo ""
      echo "Examples:"
      echo "  $0                                    # Default: 4 PG nodes, 2 PgPool, no prefix"
      echo "  $0 --prefix stg --pg-count 3          # Staging: 3 PG nodes"
      echo "  $0 --prefix prod --pg-count 4 --pgpool-count 2"
      exit 0
      ;;
    *)
      echo "❌ Unknown option: $1"
      echo "Run '$0 --help' for usage information"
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
echo "  PostgreSQL HA Cluster - Railway Deployment"
echo "=================================================="
echo "  Prefix: ${PREFIX:-<none>}"
echo "  PostgreSQL nodes: $PG_COUNT"
echo "  PgPool nodes: $PGPOOL_COUNT"
echo "=================================================="
echo ""

# Check if Railway CLI is installed
if ! command -v railway &> /dev/null; then
    echo "❌ Railway CLI not found. Installing..."
    echo ""
    echo "Please install Railway CLI first:"
    echo "  npm i -g @railway/cli"
    echo "  or: brew install railway"
    echo ""
    echo "Then run: railway login"
    echo ""
    exit 1
fi

# Check if logged in
if ! railway whoami &> /dev/null; then
    echo "❌ Not logged in to Railway"
    echo "Please run: railway login"
    exit 1
fi

echo "✅ Railway CLI found and authenticated"
echo ""

# Function to generate random password
generate_password() {
    openssl rand -base64 32 | tr -d "=+/" | cut -c1-25
}

echo "Generating secure passwords..."
POSTGRES_PASSWORD=$(generate_password)
REPMGR_PASSWORD=$(generate_password)
APP_READONLY_PASSWORD=$(generate_password)
APP_READWRITE_PASSWORD=$(generate_password)

echo "✅ Passwords generated"
echo ""

# Check if project exists
echo "Checking Railway project..."
if ! railway status &> /dev/null; then
    echo "Creating new Railway project..."
    railway init -n "pg-ha-cluster"
    echo "✅ Project created"
else
    echo "✅ Using existing project"
fi
echo ""

# Set shared variables
echo "Setting shared variables (project-level)..."
railway variables \
    --set "POSTGRES_PASSWORD=$POSTGRES_PASSWORD" \
    --set "REPMGR_PASSWORD=$REPMGR_PASSWORD" \
    --set "APP_READONLY_PASSWORD=$APP_READONLY_PASSWORD" \
    --set "APP_READWRITE_PASSWORD=$APP_READWRITE_PASSWORD" \
    --set "REPMGR_PROMOTE_MAX_LAG_SECS=10" \
    --set "RETRY_INTERVAL=5" \
    --set "RETRY_ROUNDS=36" \
    --skip-deploys

echo "✅ Shared variables set"
echo ""

# Save passwords to a secure file
CREDENTIALS_FILE="$PROJECT_ROOT/railway-credentials-$(date +%s).txt"
cat > "$CREDENTIALS_FILE" <<EOF
================================================
PostgreSQL HA Cluster - Railway Credentials
Generated: $(date)
================================================

⚠️  IMPORTANT: Save these credentials securely!
⚠️  This file will not be regenerated.

POSTGRES_PASSWORD=$POSTGRES_PASSWORD
REPMGR_PASSWORD=$REPMGR_PASSWORD
APP_READONLY_PASSWORD=$APP_READONLY_PASSWORD
APP_READWRITE_PASSWORD=$APP_READWRITE_PASSWORD

================================================
Connection Info (after deployment):
================================================

To get connection details:
  railway variables --service pg-1

Example connection string:
  postgresql://postgres:$POSTGRES_PASSWORD@pg-1.railway.internal:5432/postgres

For external access:
  1. Enable TCP Proxy on pg-1 service
  2. Get proxy details: railway variables --service pg-1 | grep TCP
  3. Connect to: RAILWAY_TCP_PROXY_DOMAIN:RAILWAY_TCP_PROXY_PORT

================================================
EOF

chmod 600 "$CREDENTIALS_FILE"
echo "✅ Credentials saved to: $CREDENTIALS_FILE"
echo ""

# Deploy services
echo "=================================================="
echo "Deploying services..."
echo "=================================================="
echo ""

# Build service lists
PG_SERVICES=()
for i in $(seq 1 $PG_COUNT); do
  PG_SERVICES+=("${PG_BASE}-${i}")
done

PGPOOL_SERVICES=()
for i in $(seq 1 $PGPOOL_COUNT); do
  PGPOOL_SERVICES+=("${PGPOOL_BASE}-${i}")
done

ALL_SERVICES=("${PG_SERVICES[@]}" "$WITNESS_SERVICE" "${PGPOOL_SERVICES[@]}" "$HAPROXY_SERVICE")

# Create PostgreSQL nodes
for i in $(seq 1 $PG_COUNT); do
    service="${PG_BASE}-${i}"
    echo "📦 Creating service: $service"
    
    NODE_ID="$i"
    
    # Create service with stdin
    echo "  Creating service..."
    echo -e "Empty Service\n$service\n\n" | railway add >/dev/null 2>&1 || echo "  Note: Service may already exist"
    
    # Set service variables
    echo "  Setting variables for $service..."
    railway link -s "$service" >/dev/null 2>&1
    railway variables --set "NODE_ID=$NODE_ID" >/dev/null 2>&1
    railway variables --set "NODE_NAME=\${{RAILWAY_PRIVATE_DOMAIN}}" >/dev/null 2>&1
    railway variables --set "IS_WITNESS=false" >/dev/null 2>&1
    railway variables --set "PG_PASSWORD=$POSTGRES_PASSWORD" >/dev/null 2>&1
    railway variables --set "REP_PASSWORD=$REPMGR_PASSWORD" >/dev/null 2>&1
    railway variables --set "APP_READONLY_PASSWORD=$APP_READONLY_PASSWORD" >/dev/null 2>&1
    railway variables --set "APP_READWRITE_PASSWORD=$APP_READWRITE_PASSWORD" >/dev/null 2>&1
    
    # Add volume
    railway volume add --name "${service}-pgdata" --mount-path "/var/lib/postgresql/data" >/dev/null 2>&1 || echo "  Note: Volume may already exist"
    
    echo "  ✅ Service $service configured"
done

# Create witness node
echo "📦 Creating service: $WITNESS_SERVICE"
echo "  Creating service..."
echo -e "Empty Service\n$WITNESS_SERVICE\n\n" | railway add >/dev/null 2>&1 || echo "  Note: Service may already exist"

echo "  Setting variables for $WITNESS_SERVICE..."
railway link -s "$WITNESS_SERVICE" >/dev/null 2>&1
railway variables --set "NODE_ID=99" >/dev/null 2>&1
railway variables --set "NODE_NAME=\${{RAILWAY_PRIVATE_DOMAIN}}" >/dev/null 2>&1
railway variables --set "IS_WITNESS=true" >/dev/null 2>&1
railway variables --set "PG_PASSWORD=$POSTGRES_PASSWORD" >/dev/null 2>&1
railway variables --set "REP_PASSWORD=$REPMGR_PASSWORD" >/dev/null 2>&1

railway volume add --name "${WITNESS_SERVICE}-pgdata" --mount-path "/var/lib/postgresql/data" >/dev/null 2>&1 || echo "  Note: Volume may already exist"

echo "  ✅ Service $WITNESS_SERVICE configured"

# Create PgPool nodes
for i in $(seq 1 $PGPOOL_COUNT); do
    service="${PGPOOL_BASE}-${i}"
    echo "📦 Creating service: $service"
    
    echo "  Creating service..."
    echo -e "Empty Service\n$service\n\n" | railway add >/dev/null 2>&1 || echo "  Note: Service may already exist"
    
    # Build PG_BACKENDS
    backends=""
    for j in $(seq 1 $PG_COUNT); do
      backends="${backends}\${{${PG_BASE}-${j}.RAILWAY_PRIVATE_DOMAIN}}:5432,"
    done
    backends="${backends%,}"
    
    echo "  Setting variables for $service..."
    railway link -s "$service" >/dev/null 2>&1
    railway variables --set "PG_BACKENDS=$backends" >/dev/null 2>&1
    railway variables --set "REP_PASSWORD=$REPMGR_PASSWORD" >/dev/null 2>&1
    
    echo "  ✅ Service $service configured"
done

# Create HAProxy
echo "📦 Creating service: $HAPROXY_SERVICE"
echo "  Creating service..."
echo -e "Empty Service\n$HAPROXY_SERVICE\n\n" | railway add >/dev/null 2>&1 || echo "  Note: Service may already exist"

# Build PGPOOL_BACKENDS
backends=""
for i in $(seq 1 $PGPOOL_COUNT); do
  backends="${backends}\${{${PGPOOL_BASE}-${i}.RAILWAY_PRIVATE_DOMAIN}}:5432,"
done
backends="${backends%,}"

echo "  Setting variables for $HAPROXY_SERVICE..."
railway link -s "$HAPROXY_SERVICE" >/dev/null 2>&1
railway variables --set "PGPOOL_BACKENDS=$backends" >/dev/null 2>&1

echo "  ✅ Service $HAPROXY_SERVICE configured"

echo ""
echo "=================================================="
echo "⚠️  MANUAL STEPS REQUIRED:"
echo "=================================================="
echo ""
echo "1. For each service (pg-1, pg-2, pg-3, pg-4, witness):"
echo "   a. Go to Railway dashboard"
echo "   b. Select the service"
echo "   c. Go to Settings → Volume"
echo "   d. Create volume with mount path: /var/lib/postgresql/data"
echo "   e. For data nodes (pg-1 to pg-4): 10GB+"
echo "   f. For witness: 1-2GB is enough"
echo ""
echo "2. Deploy order (IMPORTANT):"
echo "   a. Deploy pg-1 first (wait until healthy)"
echo "   b. Deploy pg-2, pg-3, pg-4 (can deploy together)"
echo "   c. Deploy witness last"
echo ""
echo "3. Monitor deployment:"
echo "   railway logs --service pg-1"
echo ""
echo "4. Verify cluster health:"
echo "   railway run --service pg-1 psql -U repmgr -d repmgr -c 'SELECT * FROM repmgr.show_nodes();'"
echo ""
echo "=================================================="
echo "✅ Deployment preparation complete!"
echo "=================================================="
echo ""
echo "📄 Credentials saved to: $CREDENTIALS_FILE"
echo ""
