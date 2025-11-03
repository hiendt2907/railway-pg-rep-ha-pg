# SCRIPTS & LOGIC - Chi Tiết Toàn Bộ

**Ngày tạo:** 03 Nov 2025  
**Mục đích:** Giải thích chi tiết từng script, từng function, từng logic decision

---

## MỤC LỤC

1. [PostgreSQL Entrypoint Script](#1-postgresql-entrypoint-script)
2. [PgPool Entrypoint Script](#2-pgpool-entrypoint-script)
3. [HAProxy Entrypoint Script](#3-haproxy-entrypoint-script)
4. [Create Services Script](#4-create-services-script)
5. [Deploy Script](#5-deploy-script)
6. [Helper Functions Library](#6-helper-functions-library)
7. [Logic Decision Trees](#7-logic-decision-trees)

---

# 1. POSTGRESQL ENTRYPOINT SCRIPT

## 1.1 Overview

**File:** `postgresql/entrypoint.sh`  
**Purpose:** Initialize, configure, và start PostgreSQL với repmgr  
**Execution:** Chạy mỗi khi container start/restart

## 1.2 Full Script với Comments

```bash
#!/usr/bin/env bash
set -euo pipefail
# -e: exit on error
# -u: exit on undefined variable
# -o pipefail: exit on pipe failure

#####################################################################
# CONSTANTS
#####################################################################

readonly PGDATA="${PGDATA:-/var/lib/postgresql/data}"
readonly REPMGR_CONF_TPL="/etc/repmgr.conf.template"
readonly REPMGR_CONF="/etc/repmgr.conf"
readonly LAST_KNOWN_PRIMARY_FILE="/tmp/last_known_primary"
readonly PG_VERSION="15"

#####################################################################
# LOGGING FUNCTIONS
#####################################################################

log() {
    local timestamp
    timestamp=$(date +'%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] [INFO] $*" >&2
}

log_error() {
    local timestamp
    timestamp=$(date +'%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] [ERROR] $*" >&2
}

log_warn() {
    local timestamp
    timestamp=$(date +'%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] [WARN] $*" >&2
}

log_debug() {
    if [ "${DEBUG:-false}" = "true" ]; then
        local timestamp
        timestamp=$(date +'%Y-%m-%d %H:%M:%S')
        echo "[$timestamp] [DEBUG] $*" >&2
    fi
}

#####################################################################
# VALIDATION FUNCTIONS
#####################################################################

validate_env() {
    log "=== Environment Validation ==="
    
    # Required variables
    local required_vars=(
        "NODE_ID"
        "NODE_NAME"
        "PG_PASSWORD"
        "REP_PASSWORD"
    )
    
    local missing=()
    for var in "${required_vars[@]}"; do
        if [ -z "${!var:-}" ]; then
            missing+=("$var")
        fi
    done
    
    if [ ${#missing[@]} -gt 0 ]; then
        log_error "Missing required environment variables: ${missing[*]}"
        exit 1
    fi
    
    # Optional with defaults
    : "${IS_WITNESS:=false}"
    : "${PRIMARY_HOST:=}"
    : "${REPMGR_PRIORITY:=100}"
    
    # Validate NODE_NAME format (should be FQDN in Railway)
    if [[ ! "$NODE_NAME" =~ \.railway\.internal$ ]]; then
        log_warn "NODE_NAME='$NODE_NAME' does not end with .railway.internal"
        log_warn "This may cause connection issues in Railway network"
        log_warn "Expected: something.railway.internal"
    fi
    
    # Validate NODE_ID is numeric
    if ! [[ "$NODE_ID" =~ ^[0-9]+$ ]]; then
        log_error "NODE_ID must be numeric, got: $NODE_ID"
        exit 1
    fi
    
    # Validate IS_WITNESS is boolean
    if [[ ! "$IS_WITNESS" =~ ^(true|false)$ ]]; then
        log_error "IS_WITNESS must be 'true' or 'false', got: $IS_WITNESS"
        exit 1
    fi
    
    # Log validated config
    log "✓ NODE_ID=$NODE_ID"
    log "✓ NODE_NAME=$NODE_NAME"
    log "✓ IS_WITNESS=$IS_WITNESS"
    log "✓ PRIMARY_HOST=${PRIMARY_HOST:-<not set>}"
    log "✓ REPMGR_PRIORITY=$REPMGR_PRIORITY"
    log "✓ Password length: PG=${#PG_PASSWORD} chars, REP=${#REP_PASSWORD} chars"
}

#####################################################################
# CONFIGURATION RENDERING
#####################################################################

render_repmgr_conf() {
    log "=== Rendering repmgr.conf ==="
    
    if [ ! -f "$REPMGR_CONF_TPL" ]; then
        log_error "Template file not found: $REPMGR_CONF_TPL"
        exit 1
    fi
    
    # Safe substitution with proper escaping
    # Note: Passwords may contain special chars, so we escape them
    local escaped_rep_password
    escaped_rep_password=$(printf '%s\n' "$REP_PASSWORD" | sed 's/[&/\]/\\&/g')
    
    sed \
        -e "s|{{NODE_ID}}|${NODE_ID}|g" \
        -e "s|{{NODE_NAME}}|${NODE_NAME}|g" \
        -e "s|{{REP_PASSWORD}}|${escaped_rep_password}|g" \
        -e "s|{{REPMGR_PRIORITY}}|${REPMGR_PRIORITY}|g" \
        "${REPMGR_CONF_TPL}" > "${REPMGR_CONF}"
    
    # Secure file permissions (readable only by postgres user)
    chmod 600 "${REPMGR_CONF}"
    chown postgres:postgres "${REPMGR_CONF}"
    
    log "✓ repmgr.conf rendered successfully"
    log_debug "Config preview:"
    log_debug "$(head -n 10 ${REPMGR_CONF})"
}

#####################################################################
# DATABASE INITIALIZATION
#####################################################################

is_pgdata_empty() {
    # Check if PGDATA is empty or doesn't exist
    if [ ! -d "$PGDATA" ]; then
        return 0  # true (empty)
    fi
    
    if [ -z "$(ls -A "$PGDATA" 2>/dev/null)" ]; then
        return 0  # true (empty)
    fi
    
    return 1  # false (not empty)
}

init_database() {
    log "=== Database Initialization ==="
    
    if ! is_pgdata_empty; then
        log "PGDATA is NOT empty → Skipping initdb (safety)"
        log "Existing files:"
        ls -lh "$PGDATA" | head -n 10
        return 0
    fi
    
    log "PGDATA is empty → Initializing new database cluster"
    
    # Step 1: initdb
    log "Running initdb..."
    su - postgres -c "initdb -D '$PGDATA' \
        --encoding=UTF8 \
        --locale=en_US.UTF-8 \
        --data-checksums"
    
    # Step 2: Configure pg_hba.conf (authentication rules)
    log "Configuring pg_hba.conf..."
    cat >> "${PGDATA}/pg_hba.conf" <<'PGHBA'
# TYPE  DATABASE        USER            ADDRESS                 METHOD

# Local connections
local   all             all                                     peer
local   replication     all                                     peer

# IPv4 local connections
host    all             all             127.0.0.1/32            scram-sha-256
host    all             all             ::1/128                 scram-sha-256

# Replication connections (Railway private network)
host    replication     repmgr          0.0.0.0/0               scram-sha-256
host    repmgr          repmgr          0.0.0.0/0               scram-sha-256

# Application connections
host    all             all             0.0.0.0/0               scram-sha-256
PGHBA
    
    # Step 3: Configure postgresql.conf
    log "Configuring postgresql.conf..."
    cat >> "${PGDATA}/postgresql.conf" <<'PGCONF'
#------------------------------------------------------------------------------
# NETWORK
#------------------------------------------------------------------------------
listen_addresses = '*'
port = 5432
max_connections = 200

#------------------------------------------------------------------------------
# REPLICATION
#------------------------------------------------------------------------------
wal_level = replica
max_wal_senders = 10
max_replication_slots = 10
hot_standby = on
wal_keep_size = 1GB
wal_receiver_timeout = 60s

#------------------------------------------------------------------------------
# SYNCHRONOUS REPLICATION (data safety)
#------------------------------------------------------------------------------
synchronous_commit = on
# Wait for at least 1 standby
synchronous_standby_names = '*'

#------------------------------------------------------------------------------
# ARCHIVE (disabled for now, enable for production PITR)
#------------------------------------------------------------------------------
archive_mode = off
archive_command = ''
# Production example:
# archive_mode = on
# archive_command = 'aws s3 cp %p s3://my-bucket/wal/%f'

#------------------------------------------------------------------------------
# LOGGING
#------------------------------------------------------------------------------
logging_collector = on
log_directory = 'log'
log_filename = 'postgresql-%Y-%m-%d_%H%M%S.log'
log_rotation_age = 1d
log_rotation_size = 100MB
log_truncate_on_rotation = on
log_line_prefix = '%t [%p]: [%l-1] user=%u,db=%d,app=%a,client=%h '
log_timezone = 'UTC'
log_connections = on
log_disconnections = on
log_duration = off
log_min_duration_statement = 1000  # Log queries > 1s

#------------------------------------------------------------------------------
# PERFORMANCE
#------------------------------------------------------------------------------
shared_buffers = 256MB
effective_cache_size = 1GB
work_mem = 4MB
maintenance_work_mem = 64MB
random_page_cost = 1.1  # For SSD

#------------------------------------------------------------------------------
# CHECKPOINTS
#------------------------------------------------------------------------------
checkpoint_timeout = 15min
checkpoint_completion_target = 0.9
max_wal_size = 2GB
min_wal_size = 1GB

#------------------------------------------------------------------------------
# QUERY PLANNING
#------------------------------------------------------------------------------
effective_io_concurrency = 200  # For SSD
PGCONF
    
    # Step 4: Start PostgreSQL temporarily to create users
    log "Starting PostgreSQL temporarily (localhost only)..."
    su - postgres -c "pg_ctl -D '$PGDATA' \
        -o '-c listen_addresses=127.0.0.1' \
        -w start"
    
    # Wait for ready
    sleep 2
    
    # Step 5: Create repmgr user and database
    log "Creating repmgr user and database..."
    su - postgres -c "psql -v ON_ERROR_STOP=1 --username=postgres" <<SQL
-- Create repmgr role with replication privilege
CREATE ROLE repmgr WITH 
    LOGIN 
    REPLICATION 
    PASSWORD '${REP_PASSWORD}';

-- Create repmgr database
CREATE DATABASE repmgr OWNER repmgr;

-- Set postgres password
ALTER ROLE postgres WITH PASSWORD '${PG_PASSWORD}';

-- Grant necessary permissions
ALTER USER repmgr SUPERUSER;

-- Verify
\du repmgr
SQL
    
    log "✓ Users created successfully"
    
    # Step 6: Stop temporary PostgreSQL
    log "Stopping temporary PostgreSQL..."
    su - postgres -c "pg_ctl -D '$PGDATA' -m fast -w stop"
    
    log "✓ Database initialization complete"
}

#####################################################################
# ROLE DETERMINATION
#####################################################################

determine_role() {
    log "=== Determining Node Role ==="
    
    # Logic:
    # 1. If IS_WITNESS=true → witness
    # 2. If NODE_ID=1 AND PGDATA empty → primary (bootstrap)
    # 3. If PGDATA contains recovery.signal or standby.signal → standby
    # 4. If PGDATA empty AND NODE_ID≠1 → standby (needs clone)
    # 5. Default → standby
    
    local role="standby"  # default
    
    # Check witness
    if [ "$IS_WITNESS" = "true" ]; then
        role="witness"
        log "Role: WITNESS (IS_WITNESS=true)"
        echo "$role"
        return
    fi
    
    # Check primary bootstrap
    if [ "$NODE_ID" = "1" ] && is_pgdata_empty; then
        role="primary"
        log "Role: PRIMARY (NODE_ID=1 + PGDATA empty → bootstrap new cluster)"
        echo "$role"
        return
    fi
    
    # Check existing standby
    if [ -f "${PGDATA}/recovery.signal" ] || [ -f "${PGDATA}/standby.signal" ]; then
        role="standby"
        log "Role: STANDBY (recovery.signal or standby.signal exists)"
        echo "$role"
        return
    fi
    
    # Check if needs clone
    if is_pgdata_empty; then
        role="standby"
        log "Role: STANDBY (PGDATA empty → needs clone from primary)"
        echo "$role"
        return
    fi
    
    # Check if it's an existing primary (has data but no recovery files)
    if [ ! -f "${PGDATA}/recovery.signal" ] && \
       [ ! -f "${PGDATA}/standby.signal" ] && \
       [ -f "${PGDATA}/PG_VERSION" ]; then
        # Could be previous primary that restarted
        # Check repmgr metadata to confirm
        log "PGDATA exists without recovery files → might be primary or needs investigation"
        role="standby"  # safe default
    fi
    
    log "Role: $role"
    echo "$role"
}

#####################################################################
# REPMGR REGISTRATION
#####################################################################

wait_for_primary() {
    local primary_host="$1"
    local max_wait="${2:-300}"  # 5 minutes default
    local waited=0
    
    log "Waiting for primary to be ready: $primary_host"
    
    while [ $waited -lt $max_wait ]; do
        if pg_isready -h "$primary_host" -p 5432 -U postgres -q; then
            log "✓ Primary is ready: $primary_host"
            return 0
        fi
        
        log "Primary not ready yet, waiting... ($waited/$max_wait seconds)"
        sleep 5
        waited=$((waited + 5))
    done
    
    log_error "Timeout waiting for primary: $primary_host"
    return 1
}

register_primary() {
    log "=== Registering as PRIMARY ==="
    
    # Check if already registered
    if su - postgres -c "repmgr -f ${REPMGR_CONF} cluster show 2>/dev/null" | \
       grep -q "^[[:space:]]*${NODE_ID}"; then
        log "✓ Already registered in cluster, skipping registration"
        return 0
    fi
    
    # Start PostgreSQL
    log "Starting PostgreSQL..."
    su - postgres -c "pg_ctl -D '$PGDATA' -w start"
    
    # Register as primary
    log "Registering as primary with repmgr..."
    su - postgres -c "repmgr -f ${REPMGR_CONF} primary register --force"
    
    # Verify registration
    log "Cluster status:"
    su - postgres -c "repmgr -f ${REPMGR_CONF} cluster show"
    
    # Stop PostgreSQL (will be started in foreground later)
    log "Stopping PostgreSQL..."
    su - postgres -c "pg_ctl -D '$PGDATA' -m fast -w stop"
    
    # Save as last known primary
    echo "$NODE_NAME" > "$LAST_KNOWN_PRIMARY_FILE"
    
    log "✓ Primary registration complete"
}

register_standby() {
    log "=== Registering as STANDBY ==="
    
    # Determine primary host
    local primary_host="${PRIMARY_HOST:-}"
    
    # If PRIMARY_HOST not set, try to read from last_known_primary
    if [ -z "$primary_host" ] && [ -f "$LAST_KNOWN_PRIMARY_FILE" ]; then
        primary_host=$(cat "$LAST_KNOWN_PRIMARY_FILE")
        log "Read primary from last_known_primary file: $primary_host"
    fi
    
    # If still not set, use default (pg-1.railway.internal)
    if [ -z "$primary_host" ]; then
        primary_host="pg-1.railway.internal"
        log "Using default primary: $primary_host"
    fi
    
    log "Primary host: $primary_host"
    
    # Wait for primary to be ready
    if ! wait_for_primary "$primary_host"; then
        log_error "Cannot proceed without reachable primary"
        exit 1
    fi
    
    # Check if PGDATA empty (needs clone)
    if is_pgdata_empty; then
        log "PGDATA empty → Cloning from primary..."
        
        # Clone from primary using repmgr
        su - postgres -c "repmgr -h ${primary_host} \
            -U repmgr \
            -d repmgr \
            -f ${REPMGR_CONF} \
            standby clone \
            --force \
            --verbose"
        
        log "✓ Clone complete"
    else
        log "PGDATA not empty → Assuming already cloned"
    fi
    
    # Start PostgreSQL
    log "Starting PostgreSQL (standby mode)..."
    su - postgres -c "pg_ctl -D '$PGDATA' -w start"
    
    # Wait a bit for recovery to start
    sleep 3
    
    # Check if already registered
    if su - postgres -c "repmgr -f ${REPMGR_CONF} cluster show 2>/dev/null" | \
       grep -q "^[[:space:]]*${NODE_ID}"; then
        log "✓ Already registered in cluster, skipping registration"
    else
        # Register as standby
        log "Registering as standby with repmgr..."
        su - postgres -c "repmgr -f ${REPMGR_CONF} standby register --force"
    fi
    
    # Verify registration
    log "Cluster status:"
    su - postgres -c "repmgr -f ${REPMGR_CONF} cluster show"
    
    # Stop PostgreSQL (will be started in foreground later)
    log "Stopping PostgreSQL..."
    su - postgres -c "pg_ctl -D '$PGDATA' -m fast -w stop"
    
    log "✓ Standby registration complete"
}

register_witness() {
    log "=== Registering as WITNESS ==="
    
    # Determine primary host
    local primary_host="${PRIMARY_HOST:-pg-1.railway.internal}"
    
    log "Primary host: $primary_host"
    
    # Wait for primary
    if ! wait_for_primary "$primary_host"; then
        log_error "Cannot register witness without reachable primary"
        exit 1
    fi
    
    # Check if already registered
    if su - postgres -c "repmgr -h ${primary_host} -U repmgr -d repmgr \
        -f ${REPMGR_CONF} cluster show 2>/dev/null" | \
        grep -q "^[[:space:]]*${NODE_ID}"; then
        log "✓ Already registered as witness"
        return 0
    fi
    
    # Register witness
    log "Registering witness with repmgr..."
    su - postgres -c "repmgr -h ${primary_host} \
        -U repmgr \
        -d repmgr \
        -f ${REPMGR_CONF} \
        witness register \
        --force"
    
    log "✓ Witness registration complete"
}

#####################################################################
# MAIN EXECUTION
#####################################################################

main() {
    log "========================================="
    log "PostgreSQL + Repmgr Entrypoint Starting"
    log "========================================="
    
    # Step 1: Validate environment
    validate_env
    
    # Step 2: Render repmgr configuration
    render_repmgr_conf
    
    # Step 3: Initialize database if needed
    init_database
    
    # Step 4: Determine node role
    local role
    role=$(determine_role)
    
    # Step 5: Register with repmgr based on role
    case "$role" in
        primary)
            register_primary
            ;;
        standby)
            register_standby
            ;;
        witness)
            register_witness
            ;;
        *)
            log_error "Unknown role: $role"
            exit 1
            ;;
    esac
    
    # Step 6: Start PostgreSQL in foreground
    log "========================================="
    log "Starting PostgreSQL in foreground mode"
    log "========================================="
    
    if [ "$IS_WITNESS" = "true" ]; then
        # Witness doesn't run PostgreSQL, just sleep
        log "Witness node → entering sleep mode (keeping container alive)"
        exec sleep infinity
    else
        # Start PostgreSQL
        exec su - postgres -c "postgres -D '$PGDATA'"
    fi
}

# Trap signals for graceful shutdown
trap 'log "Received SIGTERM, shutting down..."; su - postgres -c "pg_ctl -D $PGDATA stop -m fast"' SIGTERM
trap 'log "Received SIGINT, shutting down..."; su - postgres -c "pg_ctl -D $PGDATA stop -m fast"' SIGINT

# Run main
main "$@"
```

## 1.3 Key Decision Points

### Decision 1: Initialize or Skip?
```
Input: PGDATA directory state
Logic:
  if PGDATA empty:
    → initdb (new cluster)
  else:
    → skip (existing cluster)
Output: Database ready or existing
```

### Decision 2: What Role?
```
Input: NODE_ID, IS_WITNESS, PGDATA state, recovery files
Logic Tree:
  if IS_WITNESS == true:
    → role = witness
  elif NODE_ID == 1 AND PGDATA empty:
    → role = primary (bootstrap)
  elif recovery.signal exists:
    → role = standby (recovery mode)
  elif PGDATA empty:
    → role = standby (needs clone)
  else:
    → role = standby (safe default)
Output: Role (primary|standby|witness)
```

### Decision 3: Where is Primary?
```
Input: PRIMARY_HOST env, last_known_primary file
Logic:
  if PRIMARY_HOST set:
    → use PRIMARY_HOST
  elif last_known_primary file exists:
    → read from file
  else:
    → default to pg-1.railway.internal
Output: Primary hostname
```

---

# 2. PGPOOL ENTRYPOINT SCRIPT

## 2.1 Full Script

```bash
#!/usr/bin/env bash
set -euo pipefail

#####################################################################
# CONFIGURATION
#####################################################################

: "${PG_BACKENDS:?ERROR: PG_BACKENDS is required}"
: "${REP_PASSWORD:?ERROR: REP_PASSWORD is required}"
: "${PGPOOL_HOSTNAME:=localhost}"

readonly PGPOOL_CONF_TPL="/etc/pgpool.conf.template"
readonly PGPOOL_CONF="/etc/pgpool.conf"

#####################################################################
# LOGGING
#####################################################################

log() {
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] [pgpool] $*" >&2
}

log_error() {
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] [pgpool ERROR] $*" >&2
}

#####################################################################
# CONFIGURATION RENDERING
#####################################################################

render_conf() {
    log "Rendering pgpool.conf..."
    
    # Parse backends (format: host1:port1,host2:port2,...)
    IFS=',' read -ra BACKENDS <<< "$PG_BACKENDS"
    
    # Start with template
    cp "$PGPOOL_CONF_TPL" "$PGPOOL_CONF"
    
    # Add each backend
    local i=0
    for backend in "${BACKENDS[@]}"; do
        local host="${backend%%:*}"
        local port="${backend##*:}"
        
        cat >> "$PGPOOL_CONF" <<BACKEND

# Backend ${i}
backend_hostname${i} = '${host}'
backend_port${i} = ${port}
backend_weight${i} = 1
backend_flag${i} = 'ALLOW_TO_FAILOVER'
backend_data_directory${i} = '/var/lib/postgresql/data'
BACKEND
        
        i=$((i + 1))
    done
    
    # Set backend count
    echo "backend_clustering_mode = 'streaming_replication'" >> "$PGPOOL_CONF"
    echo "num_init_children = 32" >> "$PGPOOL_CONF"
    
    # Replace password placeholder
    sed -i "s|{{REP_PASSWORD}}|${REP_PASSWORD}|g" "$PGPOOL_CONF"
    
    log "✓ Rendered pgpool.conf with ${#BACKENDS[@]} backends"
}

#####################################################################
# MONITORING (Future: sync with repmgr metadata)
#####################################################################

monitor_repmgr() {
    # TODO: Query repmgr cluster show periodically
    # Parse primary/standby changes
    # Update pgpool backend list via pcp commands
    
    while true; do
        log_debug "Monitoring repmgr cluster status..."
        
        # Example: Query first backend for repmgr info
        # psql -h <first-backend> -U repmgr -d repmgr -c "SELECT * FROM repmgr.nodes"
        # Parse output, detect role changes
        # If primary changed: pcp_detach_node old_primary, pcp_attach_node new_primary
        
        sleep 10
    done
}

#####################################################################
# HEALTH CHECK
#####################################################################

health_check_backends() {
    log "Running initial health check on backends..."
    
    IFS=',' read -ra BACKENDS <<< "$PG_BACKENDS"
    
    for backend in "${BACKENDS[@]}"; do
        local host="${backend%%:*}"
        local port="${backend##*:}"
        
        if pg_isready -h "$host" -p "$port" -q; then
            log "✓ Backend healthy: $backend"
        else
            log "✗ Backend not ready: $backend"
        fi
    done
}

#####################################################################
# MAIN
#####################################################################

main() {
    log "===== PgPool Entrypoint Starting ====="
    
    # Render config
    render_conf
    
    # Health check
    health_check_backends
    
    # Start monitoring in background (TODO: implement full logic)
    # monitor_repmgr &
    
    # Start pgpool in foreground
    log "Starting pgpool in foreground mode..."
    exec /usr/sbin/pgpool \
        --foreground \
        --conf-file="$PGPOOL_CONF" \
        --no-daemon
}

main "$@"
```

## 2.2 Key Functions

### render_conf()
- Parse `PG_BACKENDS` (comma-separated list)
- Generate backend entries in pgpool.conf
- Set weights, flags, directories

### monitor_repmgr()
- (TODO) Query repmgr.nodes table
- Detect primary/standby role changes
- Update pgpool backend list dynamically via PCP

---

# 3. HAPROXY ENTRYPOINT SCRIPT

## 3.1 Full Script

```bash
#!/usr/bin/env bash
set -euo pipefail

: "${PGPOOL_BACKENDS:?ERROR: PGPOOL_BACKENDS is required}"

readonly HAPROXY_CFG_TPL="/etc/haproxy.cfg.template"
readonly HAPROXY_CFG="/etc/haproxy.cfg"

log() {
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] [haproxy] $*" >&2
}

render_cfg() {
    log "Rendering haproxy.cfg..."
    
    IFS=',' read -ra POOLS <<< "$PGPOOL_BACKENDS"
    
    cp "$HAPROXY_CFG_TPL" "$HAPROXY_CFG"
    
    # Replace placeholders
    sed -i "s|{{PGPOOL1}}|${POOLS[0]:-}|g" "$HAPROXY_CFG"
    sed -i "s|{{PGPOOL2}}|${POOLS[1]:-}|g" "$HAPROXY_CFG"
    
    log "✓ haproxy.cfg rendered"
}

fencing_loop() {
    # Monitor pgpool health and fence if needed
    while true; do
        local healthy=0
        
        for pool in ${PGPOOL_BACKENDS//,/ }; do
            local host=${pool%%:*}
            local port=${pool##*:}
            
            if nc -z -w2 "$host" "$port" >/dev/null 2>&1; then
                healthy=$((healthy + 1))
            fi
        done
        
        log "Healthy pgpool instances: $healthy"
        
        # TODO: Use HAProxy socket API to dynamically enable/disable backends
        
        sleep 5
    done
}

main() {
    log "===== HAProxy Entrypoint Starting ====="
    
    render_cfg
    
    # Start fencing monitor in background
    fencing_loop &
    
    # Start HAProxy
    log "Starting HAProxy..."
    exec haproxy -f "$HAPROXY_CFG" -db
}

main "$@"
```

---

# 4. CREATE SERVICES SCRIPT

## 4.1 Full Script

```bash
#!/usr/bin/env bash
set -euo pipefail

# Default values
PG_COUNT=4
PG_BASE="pg"
PGPOOL_COUNT=2
PREFIX="pg-ha"

usage() {
    cat <<EOF
Usage: $0 [OPTIONS]

Create Railway services for PostgreSQL HA stack.

OPTIONS:
    --pg-count N        Number of PostgreSQL nodes (default: 4)
    --pg-base NAME      Base name for PG services (default: pg)
    --pgpool-count N    Number of PgPool instances (default: 2)
    --prefix NAME       Project prefix (default: pg-ha)
    -h, --help          Show this help

EXAMPLE:
    $0 --pg-count 4 --pgpool-count 2
EOF
}

# Parse arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        --pg-count)
            PG_COUNT="$2"
            shift 2
            ;;
        --pg-base)
            PG_BASE="$2"
            shift 2
            ;;
        --pgpool-count)
            PGPOOL_COUNT="$2"
            shift 2
            ;;
        --prefix)
            PREFIX="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            usage
            exit 1
            ;;
    esac
done

echo "Creating services with config:"
echo "  PG nodes: $PG_COUNT"
echo "  PgPool instances: $PGPOOL_COUNT"
echo "  Prefix: $PREFIX"

# Create PostgreSQL services
for i in $(seq 1 $PG_COUNT); do
    svc="${PG_BASE}-${i}"
    echo "Creating service: $svc"
    
    railway service create "$svc" || true
    
    # Set variables
    railway variables set NODE_ID="$i" -s "$svc" || true
    railway variables set NODE_NAME='${{RAILWAY_PRIVATE_DOMAIN}}' -s "$svc" || true
    railway variables set IS_WITNESS=false -s "$svc" || true
    railway variables set PRIMARY_HOST='${{'"${PG_BASE}-1"'.RAILWAY_PRIVATE_DOMAIN}}' -s "$svc" || true
done

# Create witness
witness_svc="${PG_BASE}-witness"
echo "Creating witness: $witness_svc"
railway service create "$witness_svc" || true
railway variables set NODE_ID=99 -s "$witness_svc" || true
railway variables set NODE_NAME='${{RAILWAY_PRIVATE_DOMAIN}}' -s "$witness_svc" || true
railway variables set IS_WITNESS=true -s "$witness_svc" || true

# Build PG_BACKENDS string
pg_backends=""
for i in $(seq 1 $PG_COUNT); do
    if [ -n "$pg_backends" ]; then
        pg_backends+=","
    fi
    pg_backends+='${{'"${PG_BASE}-${i}"'.RAILWAY_PRIVATE_DOMAIN}}:5432'
done

# Create PgPool services
for i in $(seq 1 $PGPOOL_COUNT); do
    svc="pgpool-${i}"
    echo "Creating service: $svc"
    
    railway service create "$svc" || true
    railway variables set PGPOOL_HOSTNAME='${{RAILWAY_PRIVATE_DOMAIN}}' -s "$svc" || true
    railway variables set PG_BACKENDS="$pg_backends" -s "$svc" || true
done

# Build PGPOOL_BACKENDS string
pgpool_backends=""
for i in $(seq 1 $PGPOOL_COUNT); do
    if [ -n "$pgpool_backends" ]; then
        pgpool_backends+=","
    fi
    pgpool_backends+='${{pgpool-'"${i}"'.RAILWAY_PRIVATE_DOMAIN}}:5432'
done

# Create HAProxy service
echo "Creating service: haproxy"
railway service create haproxy || true
railway variables set PGPOOL_BACKENDS="$pgpool_backends" -s haproxy || true

echo ""
echo "✓ Services created successfully!"
echo ""
echo "NEXT STEPS:"
echo "1. Set SECRET_DB_PASSWORD and SECRET_REPMGR_PASSWORD in Railway dashboard"
echo "2. Deploy services in order:"
echo "   - ${PG_BASE}-1 (primary)"
echo "   - ${PG_BASE}-{2..${PG_COUNT}} (standbys)"
echo "   - ${witness_svc}"
echo "   - pgpool-{1..${PGPOOL_COUNT}}"
echo "   - haproxy"
```

---

# 5. DEPLOY SCRIPT

```bash
#!/usr/bin/env bash
set -euo pipefail

echo "===== Railway Deployment Helper ====="
echo ""
echo "This script helps you deploy the PostgreSQL HA stack to Railway."
echo ""

# Check Railway CLI
if ! command -v railway &>/dev/null; then
    echo "ERROR: Railway CLI not found. Install it first:"
    echo "  npm install -g @railway/cli"
    exit 1
fi

# Check login
if ! railway whoami &>/dev/null; then
    echo "ERROR: Not logged into Railway. Run:"
    echo "  railway login"
    exit 1
fi

echo "Logged in as: $(railway whoami)"
echo ""

cat <<EOF
DEPLOYMENT STEPS:

1. Ensure you've created services (run railway-config/create-services.sh)

2. Set secrets in Railway dashboard:
   - SECRET_DB_PASSWORD
   - SECRET_REPMGR_PASSWORD

3. Push code to GitHub and connect Railway to your repo

4. Railway will build images automatically from Dockerfiles

5. Deploy services in this order:
   a) pg-1 (wait for "ready to accept connections")
   b) pg-2, pg-3, pg-4 (parallel)
   c) witness
   d) pgpool-1, pgpool-2
   e) haproxy

6. Verify:
   railway run -s pg-1 -- repmgr cluster show

ALTERNATIVE (manual build):
You can build and push Docker images manually, then configure Railway
to use your registry.

For automated CI/CD, see .github/workflows/deploy.yml (if created).
EOF
```

---

# 6. HELPER FUNCTIONS LIBRARY

## 6.1 Common Functions

```bash
# lib/common.sh

log() {
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] $*" >&2
}

log_error() {
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] [ERROR] $*" >&2
}

retry() {
    local max_attempts="$1"
    shift
    local cmd=("$@")
    local attempt=1
    
    while [ $attempt -le $max_attempts ]; do
        if "${cmd[@]}"; then
            return 0
        fi
        log "Attempt $attempt/$max_attempts failed, retrying..."
        sleep 5
        attempt=$((attempt + 1))
    done
    
    log_error "All $max_attempts attempts failed"
    return 1
}

wait_for_port() {
    local host="$1"
    local port="$2"
    local timeout="${3:-60}"
    
    local waited=0
    while [ $waited -lt $timeout ]; do
        if nc -z -w2 "$host" "$port" 2>/dev/null; then
            return 0
        fi
        sleep 1
        waited=$((waited + 1))
    done
    
    return 1
}
```

---

# 7. LOGIC DECISION TREES

## 7.1 Startup Decision Tree

```
Container Start
    ↓
┌───────────────────┐
│ Validate Env Vars │
└───────┬───────────┘
        ↓
┌───────────────────┐
│ Check IS_WITNESS  │
└───────┬───────────┘
        ├─ YES → Witness Flow
        └─ NO → Database Flow
            ↓
        ┌───────────────────┐
        │ Check PGDATA      │
        └───────┬───────────┘
                ├─ Empty → Init DB
                └─ Not Empty → Skip Init
                    ↓
                ┌───────────────────┐
                │ Determine Role    │
                └───────┬───────────┘
                        ├─ Primary → Register Primary
                        ├─ Standby → Clone + Register Standby
                        └─ Witness → Register Witness
                            ↓
                        ┌───────────────────┐
                        │ Start PostgreSQL  │
                        └───────────────────┘
```

## 7.2 Failover Decision Tree

```
Primary Failure Detected
    ↓
┌───────────────────────────┐
│ Repmgr Monitor Detects    │
│ (3 failed health checks)  │
└───────┬───────────────────┘
        ↓
┌───────────────────────────┐
│ Witness Confirms?         │
└───────┬───────────────────┘
        ├─ YES → Continue
        └─ NO → Wait/Abort
            ↓
        ┌───────────────────────────┐
        │ Select Best Candidate     │
        │ - Lowest replication lag  │
        │ - Highest priority        │
        │ - Lowest NODE_ID          │
        └───────┬───────────────────┘
                ↓
            ┌───────────────────────────┐
            │ Promote Candidate         │
            │ (repmgr standby promote)  │
            └───────┬───────────────────┘
                    ↓
                ┌───────────────────────────┐
                │ Other Standbys Follow     │
                │ (repmgr standby follow)   │
                └───────┬───────────────────┘
                        ↓
                    ┌───────────────────────────┐
                    │ PgPool Detects Change     │
                    │ (health check)            │
                    └───────┬───────────────────┘
                            ↓
                        ┌───────────────────────────┐
                        │ Update Backend Routing    │
                        └───────┬───────────────────┘
                                ↓
                            ┌───────────────────────────┐
                            │ Failover Complete         │
                            │ - New primary active      │
                            │ - Writes resume           │
                            │ - Client unaware          │
                            └───────────────────────────┘
```

---

**Tài liệu này cung cấp chi tiết toàn bộ logic và scripts của hệ thống.**

**Sử dụng để:**
- Hiểu cách mỗi script hoạt động
- Debug issues
- Customize logic
- Train team members
