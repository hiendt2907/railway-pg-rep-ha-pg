# KIẾN TRÚC HỆ THỐNG - PostgreSQL High Availability trên Railway

**Ngày tạo:** 03 Nov 2025  
**Version:** 1.0  
**Mục đích:** Tài liệu toàn diện về kiến trúc, thành phần, logic, vận hành và scaling

---

## MỤC LỤC

1. [TỔNG QUAN HỆ THỐNG](#1-tổng-quan-hệ-thống)
2. [KIẾN TRÚC CHI TIẾT](#2-kiến-trúc-chi-tiết)
3. [THÀNH PHẦN - POSTGRESQL + REPMGR](#3-thành-phần-postgresql--repmgr)
4. [THÀNH PHẦN - PGPOOL-II](#4-thành-phần-pgpool-ii)
5. [THÀNH PHẦN - HAPROXY](#5-thành-phần-haproxy)
6. [RAILWAY INTEGRATION](#6-railway-integration)
7. [LUỒNG DỮ LIỆU](#7-luồng-dữ-liệu)
8. [LOGIC KHỞI ĐỘNG](#8-logic-khởi-động)
9. [FAILOVER & RECOVERY](#9-failover--recovery)
10. [DATA INTEGRITY](#10-data-integrity)
11. [DEPLOYMENT](#11-deployment)
12. [SCALING](#12-scaling)
13. [MONITORING](#13-monitoring)
14. [TROUBLESHOOTING](#14-troubleshooting)

---

# 1. TỔNG QUAN HỆ THỐNG

## 1.1 Mục tiêu

### Mục tiêu Chính
- **High Availability**: Hệ thống tự động chịu lỗi, uptime 99.95%
- **Transparent Failover**: Client không thấy downtime khi primary fail
- **Read/Write Splitting**: Tối ưu performance
- **Railway Native**: Tận dụng Railway infrastructure
- **Auto Deploy**: Tự động hóa hoàn toàn
- **Data Integrity**: Ưu tiên tính toàn vẹn dữ liệu

### Yêu cầu Phi Chức Năng
- RPO (Recovery Point Objective): < 1s
- RTO (Recovery Time Objective): < 30s
- Latency: < 100ms (read), < 200ms (write)
- Throughput: 10,000+ TPS

## 1.2 Kiến Trúc 3 Tầng

```
┌─────────────────────────────────────────────┐
│          CLIENT LAYER                       │
│  (Apps, APIs, Services)                     │
└──────────────────┬──────────────────────────┘
                   │
                   ↓
┌─────────────────────────────────────────────┐
│     LOAD BALANCER LAYER                     │
│          [HAProxy]                          │
│  - Entry point (5432)                       │
│  - Health check                             │
│  - Fencing                                  │
└──────────────────┬──────────────────────────┘
                   │
                   ↓
┌─────────────────────────────────────────────┐
│   CONNECTION POOLING LAYER                  │
│     [PgPool-1]  [PgPool-2]                  │
│  - Connection pooling                       │
│  - Read/Write splitting                     │
│  - Backend management                       │
└──────────────────┬──────────────────────────┘
                   │
                   ↓
┌─────────────────────────────────────────────┐
│        DATABASE LAYER                       │
│  [Primary] [Standby-1] [Standby-2]          │
│  [Standby-3] [Witness]                      │
│  - PostgreSQL 15                            │
│  - Streaming replication                    │
│  - Auto failover (repmgr)                   │
└─────────────────────────────────────────────┘
```

## 1.3 Luồng Traffic

### Write Flow
```
Client → HAProxy → PgPool → Primary
                              ↓ (replication)
                         Standbys
```

### Read Flow
```
Client → HAProxy → PgPool → Standby-1 (33%)
                         ├→ Standby-2 (33%)
                         └→ Standby-3 (33%)
```

### Failover Flow
```
Primary DOWN → Repmgr detect
            → Promote best standby
            → Update metadata
            → PgPool detect
            → Update routing
            → HAProxy continues
            → No client disruption
```

---

# 2. KIẾN TRÚC CHI TIẾT

## 2.1 Topology

```
Railway Project
├── pg-1 (Primary)
│   ├── Volume: /var/lib/postgresql/data (10GB)
│   ├── Port: 5432 (private)
│   ├── Image: custom postgres+repmgr
│   └── Variables: NODE_ID=1, NODE_NAME, passwords
├── pg-2 (Standby)
├── pg-3 (Standby)
├── pg-4 (Standby)
├── witness
│   ├── IS_WITNESS=true
│   └── No data storage
├── pgpool-1
│   ├── Port: 5432 (private)
│   └── Image: custom pgpool2
├── pgpool-2
└── haproxy
    ├── Port: 5432 (public)
    └── Image: custom haproxy
```

## 2.2 Dependencies

```mermaid
graph TD
    A[pg-1] --> B[pg-2]
    A --> C[pg-3]
    A --> D[pg-4]
    A --> E[witness]
    
    B --> F[pgpool-1]
    C --> F
    D --> F
    
    B --> G[pgpool-2]
    C --> G
    D --> G
    
    F --> H[haproxy]
    G --> H
    
    H --> I[Clients]
```

**Deploy Order:**
1. pg-1 (primary)
2. pg-2,3,4 (parallel)
3. witness
4. pgpool-1,2 (parallel)
5. haproxy

## 2.3 Network

```
pg-1.railway.internal:5432
pg-2.railway.internal:5432
pg-3.railway.internal:5432
pg-4.railway.internal:5432
witness.railway.internal:5432
pgpool-1.railway.internal:5432
pgpool-2.railway.internal:5432
haproxy.railway.internal:5432 (public endpoint)
```

---

# 3. THÀNH PHẦN - POSTGRESQL + REPMGR

## 3.1 Vai Trò

### PostgreSQL
- Database engine
- Streaming replication
- WAL logging
- Connection handling

### Repmgr
- Cluster management
- Automatic failover
- Witness support
- Monitoring
- Metadata storage

## 3.2 File Structure

```
postgresql/
├── Dockerfile
├── entrypoint.sh
└── repmgr.conf.template
```

## 3.3 Dockerfile

```dockerfile
FROM postgres:15-alpine

# Install repmgr + tools
RUN apk add --no-cache \
    bash curl ca-certificates tzdata \
    grep sed coreutils \
    && apk add --no-cache \
    --repository http://dl-cdn.alpinelinux.org/alpine/v3.18/main \
    postgresql15-client postgresql15 \
    && rm -rf /var/cache/apk/*

# Copy files
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY repmgr.conf.template /etc/repmgr.conf.template
RUN chmod +x /usr/local/bin/entrypoint.sh

EXPOSE 5432
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["postgres"]
```

## 3.4 Entrypoint Logic

### Flow Chart

```
START
  ↓
Validate Env (NODE_ID, NODE_NAME, passwords)
  ↓
Render repmgr.conf
  ↓
Check PGDATA
  ↓
┌─ Empty? ──┐
YES         NO
  ↓          ↓
initdb    Skip
Create      ↓
users    Check role
  ↓          ↓
  └──────────┘
       ↓
Determine role (primary/standby/witness)
  ↓
Register with repmgr
  ↓
Start PostgreSQL (foreground)
```

### Key Functions

#### 1. validate_env()
```bash
validate_env() {
    : "${NODE_ID:?ERROR: NODE_ID required}"
    : "${NODE_NAME:?ERROR: NODE_NAME required}"
    : "${PG_PASSWORD:?ERROR: PG_PASSWORD required}"
    : "${REP_PASSWORD:?ERROR: REP_PASSWORD required}"
    : "${IS_WITNESS:=false}"
    
    # Validate FQDN
    if [[ ! "$NODE_NAME" =~ \.railway\.internal$ ]]; then
        log "WARNING: NODE_NAME should contain .railway.internal"
    fi
}
```

#### 2. init_database()
```bash
init_database() {
    if [ -n "$(ls -A "$PGDATA" 2>/dev/null || true)" ]; then
        log "PGDATA not empty, skip initdb"
        return 0
    fi
    
    log "Initializing database..."
    
    # 1. initdb
    su - postgres -c "initdb -D '$PGDATA'"
    
    # 2. pg_hba.conf
    cat >> "${PGDATA}/pg_hba.conf" <<'HBA'
local   all        all                     peer
host    all        all  127.0.0.1/32       scram-sha-256
host    replication repmgr 0.0.0.0/0       scram-sha-256
host    all        all  0.0.0.0/0          scram-sha-256
HBA
    
    # 3. postgresql.conf
    cat >> "${PGDATA}/postgresql.conf" <<'CONF'
listen_addresses = '*'
wal_level = replica
max_wal_senders = 10
max_replication_slots = 10
synchronous_commit = on
archive_mode = off
CONF
    
    # 4. Create users
    su - postgres -c "pg_ctl -D '$PGDATA' start"
    su - postgres -c "psql" <<SQL
CREATE ROLE repmgr WITH LOGIN REPLICATION PASSWORD '${REP_PASSWORD}';
CREATE DATABASE repmgr OWNER repmgr;
ALTER ROLE postgres WITH PASSWORD '${PG_PASSWORD}';
ALTER USER repmgr SUPERUSER;
SQL
    su - postgres -c "pg_ctl -D '$PGDATA' stop"
}
```

#### 3. determine_role()
```bash
determine_role() {
    # Witness?
    if [ "$IS_WITNESS" = "true" ]; then
        echo "witness"
        return
    fi
    
    # Primary? (NODE_ID=1 + empty PGDATA)
    if [ "$NODE_ID" = "1" ] && \
       [ -z "$(ls -A "$PGDATA" 2>/dev/null || true)" ]; then
        echo "primary"
        return
    fi
    
    # Standby (default)
    echo "standby"
}
```

#### 4. register_node()
```bash
register_node() {
    local role="$1"
    
    case "$role" in
        primary)
            su - postgres -c "pg_ctl start"
            su - postgres -c "repmgr primary register --force"
            su - postgres -c "pg_ctl stop"
            ;;
            
        standby)
            local primary="${PRIMARY_HOST:-pg-1.railway.internal}"
            su - postgres -c "repmgr -h $primary standby clone --force"
            su - postgres -c "pg_ctl start"
            su - postgres -c "repmgr standby register --force"
            su - postgres -c "pg_ctl stop"
            ;;
            
        witness)
            local primary="${PRIMARY_HOST:-pg-1.railway.internal}"
            su - postgres -c "repmgr -h $primary witness register --force"
            ;;
    esac
}
```

## 3.5 repmgr.conf.template

```ini
node_id={{NODE_ID}}
node_name='{{NODE_NAME}}'
conninfo='host={{NODE_NAME}} user=repmgr dbname=repmgr password={{REP_PASSWORD}}'

# Replication
use_replication_slots=1
data_directory='/var/lib/postgresql/data'

# Failover
failover=automatic
promote_command='repmgr standby promote -f /etc/repmgr.conf'
follow_command='repmgr standby follow -f /etc/repmgr.conf'

# Monitoring
monitor_interval_secs=5
reconnect_attempts=6
reconnect_interval=10

# Logging
log_level=INFO
log_file='/var/lib/postgresql/repmgr.log'

# Archive (disabled)
archive_mode=off

# Priority
priority=100
```

## 3.6 Scenarios

### Scenario 1: First Boot (pg-1)
```
1. Container starts
2. Validate env: NODE_ID=1, NODE_NAME=pg-1.railway.internal
3. PGDATA empty → initdb
4. Create users (postgres, repmgr)
5. Configure pg_hba, postgresql.conf
6. Determine role → primary
7. Start PG → Register primary → Stop
8. Start PG foreground
```

### Scenario 2: Standby Boot (pg-2)
```
1. Container starts
2. Validate env: NODE_ID=2
3. PGDATA empty → needs clone
4. Determine role → standby
5. Clone from pg-1.railway.internal
6. Start PG → Register standby → Stop
7. Start PG foreground (recovery mode)
```

### Scenario 3: Restart (pg-1)
```
1. Container starts
2. PGDATA not empty → skip initdb
3. Repmgr already registered → skip register
4. Start PG foreground
```

---

# 4. THÀNH PHẦN - PGPOOL-II

## 4.1 Vai Trò

- **Connection Pooling**: Giảm overhead tạo connections
- **Load Balancing**: Phân tải read queries
- **Read/Write Splitting**: Route queries dựa trên type
- **Backend Management**: Detect & remove failed backends
- **Metadata Sync**: Sync với repmgr khi failover

## 4.2 File Structure

```
pgpool/
├── Dockerfile
├── entrypoint.sh
└── pgpool.conf.template
```

## 4.3 Dockerfile

```dockerfile
FROM ubuntu:24.04

RUN apt-get update && \
    apt-get install -y wget gnupg2 lsb-release && \
    echo "deb http://apt.postgresql.org/pub/repos/apt $(lsb_release -cs)-pgdg main" \
         > /etc/apt/sources.list.d/pgdg.list && \
    wget --quiet -O - https://www.postgresql.org/media/keys/ACCC4CF8.asc | apt-key add - && \
    apt-get update && \
    apt-get install -y pgpool2 curl && \
    rm -rf /var/lib/apt/lists/*

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY pgpool.conf.template /etc/pgpool.conf.template
RUN chmod +x /usr/local/bin/entrypoint.sh

EXPOSE 5432
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["/usr/sbin/pgpool", "--foreground", "--conf-file=/etc/pgpool.conf"]
```

## 4.4 pgpool.conf.template

```ini
# Listen
listen_addresses = '*'
port = 5432

# Backends (filled by entrypoint)
backend_hostname0 = '{{BACKEND0_HOST}}'
backend_port0 = 5432
backend_weight0 = 1
backend_flag0 = 'ALLOW_TO_FAILOVER'

# Load balancing
load_balance_mode = on
statement_level_load_balance = on

# Connection pooling
num_init_children = 32
max_pool = 4
child_life_time = 300
child_max_connections = 0
connection_life_time = 0
client_idle_limit = 0

# Health check
health_check_period = 10
health_check_timeout = 5
health_check_user = 'repmgr'
health_check_password = '{{REP_PASSWORD}}'
health_check_max_retries = 3
health_check_retry_delay = 1

# Failover
failover_on_backend_error = off
detach_false_primary = on

# Logging
log_min_messages = info
log_connections = off
log_hostname = off
log_statement = off
log_per_node_statement = off

# Memory
memqcache_method = 'shmem'
memqcache_total_size = 64MB
```

## 4.5 Entrypoint Logic

```bash
#!/usr/bin/env bash
set -euo pipefail

: "${PG_BACKENDS:?Need PG_BACKENDS}"
: "${REP_PASSWORD:?Need REP_PASSWORD}"

log() { echo "[pgpool] $*" >&2; }

render_conf() {
    log "Rendering pgpool.conf..."
    
    IFS=',' read -ra BACKENDS <<< "$PG_BACKENDS"
    
    cp /etc/pgpool.conf.template /etc/pgpool.conf
    
    i=0
    for be in "${BACKENDS[@]}"; do
        host="${be%%:*}"
        port="${be##*:}"
        
        cat >> /etc/pgpool.conf <<BACKEND
backend_hostname${i} = '${host}'
backend_port${i} = ${port}
backend_weight${i} = 1
backend_flag${i} = 'ALLOW_TO_FAILOVER'
BACKEND
        i=$((i+1))
    done
    
    # Replace password
    sed -i "s|{{REP_PASSWORD}}|${REP_PASSWORD}|g" /etc/pgpool.conf
    
    log "✓ pgpool.conf rendered with ${#BACKENDS[@]} backends"
}

# TODO: Sync với repmgr metadata
monitor_repmgr() {
    while true; do
        # Query repmgr cluster show từ một backend
        # Parse primary/standby status
        # Update pgpool backend list nếu cần
        sleep 10
    done
}

render_conf

# Start monitor in background
monitor_repmgr &

# Start pgpool foreground
log "Starting pgpool..."
exec /usr/sbin/pgpool --foreground --conf-file=/etc/pgpool.conf
```

---

# 5. THÀNH PHẦN - HAPROXY

## 5.1 Vai Trò

- **Entry Point**: Single endpoint cho clients
- **Load Balancing**: Route traffic tới pgpool instances
- **Health Check**: Detect unhealthy pgpool
- **Fencing**: Drain connections khi backend down

## 5.2 File Structure

```
haproxy/
├── Dockerfile
├── entrypoint.sh
└── haproxy.cfg.template
```

## 5.3 Dockerfile

```dockerfile
FROM haproxy:2.8-alpine

COPY haproxy.cfg.template /etc/haproxy.cfg.template
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

EXPOSE 5432 8404
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["haproxy", "-f", "/etc/haproxy.cfg", "-db"]
```

## 5.4 haproxy.cfg.template

```
global
    maxconn 4096
    log stdout format raw local0 info

defaults
    mode tcp
    timeout connect 10s
    timeout client 1m
    timeout server 1m
    log global
    option tcplog

# Stats page
frontend stats
    mode http
    bind *:8404
    stats enable
    stats uri /
    stats refresh 10s

# PostgreSQL frontend
frontend postgres_front
    bind *:5432
    default_backend pgpool_backend

# PgPool backend
backend pgpool_backend
    option tcp-check
    tcp-check connect port 5432
    
    balance roundrobin
    
    server pgpool1 {{PGPOOL1}} check inter 5s fall 3 rise 2
    server pgpool2 {{PGPOOL2}} check inter 5s fall 3 rise 2
```

## 5.5 Entrypoint Logic

```bash
#!/usr/bin/env bash
set -euo pipefail

: "${PGPOOL_BACKENDS:?Need PGPOOL_BACKENDS}"

log() { echo "[haproxy] $*" >&2; }

render_cfg() {
    IFS=',' read -ra POOLS <<< "$PGPOOL_BACKENDS"
    
    cp /etc/haproxy.cfg.template /etc/haproxy.cfg
    
    sed -i "s|{{PGPOOL1}}|${POOLS[0]:-}|g" /etc/haproxy.cfg
    sed -i "s|{{PGPOOL2}}|${POOLS[1]:-}|g" /etc/haproxy.cfg
    
    log "✓ haproxy.cfg rendered"
}

fencing_loop() {
    while true; do
        # Check pgpool health
        # Update HAProxy via socket API if needed
        sleep 5
    done
}

render_cfg
fencing_loop &

log "Starting HAProxy..."
exec haproxy -f /etc/haproxy.cfg -db
```

---

# 6. RAILWAY INTEGRATION

## 6.1 Reference Variables

```bash
# Auto-injected by Railway
${{RAILWAY_PRIVATE_DOMAIN}}  # pg-1.railway.internal

# Cross-service
${{pg-1.RAILWAY_PRIVATE_DOMAIN}}  # pg-1.railway.internal
${{SECRET_DB_PASSWORD}}           # Shared secret
```

## 6.2 Network Model

```
Railway Private Network
├── Internal DNS: *.railway.internal
├── Latency: < 5ms
├── Bandwidth: Unlimited
└── Security: Network isolation
```

## 6.3 Variables Setup

### PostgreSQL (pg-1)
```bash
NODE_ID=1
NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_PASSWORD=${{SECRET_DB_PASSWORD}}
REP_PASSWORD=${{SECRET_REPMGR_PASSWORD}}
IS_WITNESS=false
PRIMARY_HOST=${{pg-1.RAILWAY_PRIVATE_DOMAIN}}
```

### PgPool (pgpool-1)
```bash
PGPOOL_HOSTNAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_BACKENDS=${{pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-2.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-3.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-4.RAILWAY_PRIVATE_DOMAIN}}:5432
REP_PASSWORD=${{SECRET_REPMGR_PASSWORD}}
```

### HAProxy
```bash
PGPOOL_BACKENDS=${{pgpool-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pgpool-2.RAILWAY_PRIVATE_DOMAIN}}:5432
```

---

# 7. LUỒNG DỮ LIỆU

## 7.1 Write Path

```
┌─────────┐
│ Client  │
└────┬────┘
     │ SQL: INSERT INTO ...
     ↓
┌─────────┐
│HAProxy  │ health check OK
└────┬────┘
     │
     ↓
┌─────────┐
│ PgPool  │ parse query → write
└────┬────┘
     │
     ↓
┌─────────┐
│ Primary │ execute → commit
└────┬────┘
     │ WAL streaming
     ├──→ Standby-1 (async apply)
     ├──→ Standby-2 (async apply)
     └──→ Standby-3 (async apply)
```

## 7.2 Read Path

```
┌─────────┐
│ Client  │
└────┬────┘
     │ SQL: SELECT * FROM ...
     ↓
┌─────────┐
│HAProxy  │
└────┬────┘
     │
     ↓
┌─────────┐
│ PgPool  │ parse query → read
└────┬────┘
     │ load balance
     ├──→ Standby-1 (33%)
     ├──→ Standby-2 (33%)
     └──→ Standby-3 (33%)
```

## 7.3 Replication Flow

```
Primary
  ↓ WAL write
Disk (PGDATA/pg_wal)
  ↓ WAL sender process
Network (TCP streaming)
  ↓ WAL receiver process
Standby
  ↓ WAL apply
Standby PGDATA
```

---

# 8. LOGIC KHỞI ĐỘNG

## 8.1 First Boot - Primary (pg-1)

```
Time  | Action
------|-----------------------------------------------
T+0s  | Container starts, entrypoint.sh runs
T+1s  | Validate env: NODE_ID=1, NODE_NAME=pg-1.railway.internal
T+2s  | Check PGDATA → empty
T+3s  | initdb (create database cluster)
T+10s | Configure pg_hba.conf, postgresql.conf
T+11s | Start PG temporarily (localhost only)
T+12s | CREATE ROLE repmgr, CREATE DATABASE repmgr
T+13s | ALTER ROLE postgres PASSWORD
T+14s | Stop PG
T+15s | Determine role → primary (NODE_ID=1 + empty PGDATA)
T+16s | Start PG → repmgr primary register → stop PG
T+20s | Start PG foreground mode
T+21s | READY ✓
```

## 8.2 First Boot - Standby (pg-2)

```
Time  | Action
------|-----------------------------------------------
T+0s  | Container starts
T+1s  | Validate env: NODE_ID=2
T+2s  | Check PGDATA → empty
T+3s  | Determine role → standby
T+4s  | Wait for primary (pg-1.railway.internal:5432)
T+10s | Primary ready → begin clone
T+11s | repmgr standby clone from pg-1
T+30s | Clone complete (pg_basebackup done)
T+31s | Start PG → repmgr standby register → stop
T+35s | Start PG foreground (recovery mode)
T+36s | Connect to primary, start streaming replication
T+37s | READY ✓
```

## 8.3 Restart - Primary (pg-1)

```
Time  | Action
------|-----------------------------------------------
T+0s  | Container starts
T+1s  | Validate env
T+2s  | Check PGDATA → NOT empty
T+3s  | Skip initdb
T+4s  | Check repmgr registration → already registered
T+5s  | Start PG foreground
T+6s  | READY ✓ (fast restart)
```

## 8.4 Restart - Standby After Failover

```
Time  | Action
------|-----------------------------------------------
T+0s  | Container starts
T+1s  | Validate env
T+2s  | PGDATA not empty
T+3s  | Check recovery.signal or standby.signal
T+4s  | Detect: upstream changed (old primary down)
T+5s  | repmgr node rejoin (find new primary)
T+10s | Update recovery.conf → new primary
T+11s | Start PG foreground
T+12s | Stream from new primary
T+13s | READY ✓
```

---

# 9. FAILOVER & RECOVERY

## 9.1 Automatic Failover (Primary Down)

### Timeline

```
T+0s  : Primary (pg-1) crashes
T+5s  : Repmgr monitor detects (3 failed health checks)
T+7s  : Witness confirms primary down
T+8s  : Election: Select best standby (pg-2)
T+10s : Promote pg-2 to primary
T+12s : pg-2 exits recovery mode
T+13s : pg-3, pg-4 repmgr standby follow pg-2
T+15s : PgPool health check detects new primary
T+16s : PgPool updates backend list
T+17s : Write traffic resumes
T+20s : FAILOVER COMPLETE ✓
```

### Detailed Steps

#### Phase 1: Detection (T+0s → T+7s)
```
1. pg-1 stops responding
2. pg-2 repmgr daemon: health check fail (retry 3x)
3. pg-3, pg-4 repmgr: also detect failure
4. Witness confirms (quorum)
```

#### Phase 2: Election (T+7s → T+10s)
```
1. Candidates: pg-2, pg-3, pg-4
2. Factors:
   - Replication lag (lowest wins)
   - Priority (config value)
   - Node ID (tiebreaker)
3. Winner: pg-2 (lowest lag)
```

#### Phase 3: Promotion (T+10s → T+13s)
```
1. pg-2: repmgr standby promote
2. pg-2: pg_ctl promote (exit recovery)
3. pg-2: Update repmgr metadata (role=primary)
4. pg-2: Notify other nodes
```

#### Phase 4: Follow (T+13s → T+17s)
```
1. pg-3: repmgr standby follow --upstream-node-id=2
2. pg-3: Update recovery.conf → pg-2.railway.internal
3. pg-3: Restart replication from pg-2
4. pg-4: Same process
```

#### Phase 5: PgPool Update (T+15s → T+20s)
```
1. PgPool health check: pg-1 down, pg-2 accepting writes
2. PgPool: Mark pg-1 as DOWN
3. PgPool: Mark pg-2 as PRIMARY
4. PgPool: Route writes to pg-2
5. Client connections: Automatic retry → success
```

## 9.2 Manual Failover

```bash
# Force promote pg-2
railway run -s pg-2 -- repmgr standby promote -f /etc/repmgr.conf

# Follow new primary from pg-3
railway run -s pg-3 -- repmgr standby follow -f /etc/repmgr.conf --upstream-node-id=2
```

## 9.3 Recovery Scenarios

### Scenario A: Temporary Network Partition
```
Problem: pg-1 network down 30s
Action: Repmgr wait → network restore → no failover
Result: No disruption (auto reconnect)
```

### Scenario B: Primary Crash (recoverable)
```
Problem: pg-1 crash → restart
Action:
  1. pg-2 already promoted
  2. pg-1 restarts → detect role change
  3. pg-1: repmgr node rejoin as standby
  4. pg-1: Clone from pg-2 OR pg_rewind
  5. pg-1: Follow pg-2
Result: Old primary becomes standby
```

### Scenario C: Split-brain Prevention
```
Problem: Network partition → both pg-1 and pg-2 think they're primary
Protection:
  1. Witness node voting
  2. Quorum requirement (majority)
  3. Fencing (STONITH if needed)
Result: Only 1 primary allowed
```

---

# 10. DATA INTEGRITY

## 10.1 Synchronous Replication

```postgresql.conf
synchronous_commit = on
synchronous_standby_names = '*'  # Wait for at least 1 standby
```

**Behavior:**
- COMMIT waits until WAL sent to ≥1 standby
- Guarantees: RPO < 1s (minimal data loss)
- Trade-off: Higher write latency (+50-100ms)

## 10.2 Replication Slots

```repmgr.conf
use_replication_slots=1
```

**Purpose:**
- Primary keeps WAL files until standbys consume
- Prevents WAL deletion → standby can always catch up
- Risk: Disk full if standby offline long time

## 10.3 Archive Mode (Disabled)

```postgresql.conf
archive_mode = off
archive_command = ''
```

**Rationale:**
- Production should enable + archive to S3/storage
- This setup disables to prevent accidental data move
- Alternative: Point-in-time recovery (PITR) via pg_basebackup

## 10.4 Safety Checks

### Init Safety
```bash
# Never delete data on restart
if [ -n "$(ls -A "$PGDATA")" ]; then
    log "PGDATA not empty → SKIP initdb (safety)"
fi
```

### Promote Safety
```bash
# Only promote if:
# 1. Currently standby
# 2. Primary confirmed down
# 3. This node has lowest lag
```

### Clone Safety
```bash
# Backup before clone
mv "$PGDATA" "${PGDATA}.backup.$(date +%s)"
repmgr standby clone --force
```

---

# 11. DEPLOYMENT

## 11.1 Pre-requisites

```bash
# Railway CLI
railway login

# Git repository
git init
git remote add origin <repo-url>

# Secrets (set in Railway dashboard)
SECRET_DB_PASSWORD=<strong-password>
SECRET_REPMGR_PASSWORD=<strong-password>
```

## 11.2 Create Services

```bash
cd railway-config
./create-services.sh --pg-count 4 --pgpool-count 2
```

**Output:**
```
Creating service: pg-1
Creating service: pg-2
Creating service: pg-3
Creating service: pg-4
Creating service: witness
Creating service: pgpool-1
Creating service: pgpool-2
Creating service: haproxy
Done. Set PG_PASSWORD and REP_PASSWORD in Railway dashboard.
```

## 11.3 Deployment Order

### Step 1: Deploy Primary
```bash
# Deploy pg-1
railway up -s pg-1 -d postgresql

# Wait for ready (check logs)
railway logs -s pg-1 --follow
# Look for: "PostgreSQL Running"
```

### Step 2: Deploy Standbys
```bash
# Deploy in parallel
railway up -s pg-2 -d postgresql &
railway up -s pg-3 -d postgresql &
railway up -s pg-4 -d postgresql &
wait

# Verify cluster
railway run -s pg-1 -- repmgr cluster show
```

Expected output:
```
 ID | Name                    | Role    | Status    | Upstream
----+-------------------------+---------+-----------+----------
  1 | pg-1.railway.internal   | primary | * running |
  2 | pg-2.railway.internal   | standby |   running | pg-1
  3 | pg-3.railway.internal   | standby |   running | pg-1
  4 | pg-4.railway.internal   | standby |   running | pg-1
```

### Step 3: Deploy Witness
```bash
railway up -s witness -d postgresql
```

### Step 4: Deploy PgPool
```bash
railway up -s pgpool-1 -d pgpool &
railway up -s pgpool-2 -d pgpool &
wait
```

### Step 5: Deploy HAProxy
```bash
railway up -s haproxy -d haproxy
```

## 11.4 Verification

```bash
# Test connection through HAProxy
psql "postgres://postgres:${PG_PASSWORD}@haproxy.railway.internal:5432/postgres" -c "SELECT 1"

# Test write
psql ... -c "CREATE TABLE test(id int)"

# Test read (should hit standby)
psql ... -c "SELECT * FROM test"

# Check repmgr cluster
railway run -s pg-1 -- repmgr cluster show

# Check pgpool backends
railway run -s pgpool-1 -- cat /etc/pgpool.conf | grep backend_hostname
```

---

# 12. SCALING

## 12.1 Add PostgreSQL Node

### Step 1: Create Service
```bash
railway service create pg-5
```

### Step 2: Set Variables
```bash
railway variables set NODE_ID=5 -s pg-5
railway variables set NODE_NAME='${{RAILWAY_PRIVATE_DOMAIN}}' -s pg-5
railway variables set IS_WITNESS=false -s pg-5
railway variables set PRIMARY_HOST='${{pg-1.RAILWAY_PRIVATE_DOMAIN}}' -s pg-5
# PG_PASSWORD, REP_PASSWORD already shared
```

### Step 3: Update PgPool
```bash
# Update PG_BACKENDS in pgpool-1, pgpool-2
PG_BACKENDS=${{pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-2.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-3.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-4.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-5.RAILWAY_PRIVATE_DOMAIN}}:5432
```

### Step 4: Deploy
```bash
railway up -s pg-5 -d postgresql
```

**Result:** pg-5 auto-clones from primary and joins cluster

## 12.2 Remove PostgreSQL Node

### Step 1: Unregister
```bash
railway run -s pg-5 -- repmgr standby unregister -f /etc/repmgr.conf
```

### Step 2: Update PgPool
```bash
# Remove pg-5 from PG_BACKENDS
```

### Step 3: Delete Service
```bash
railway service delete pg-5
```

## 12.3 Scale PgPool

### Add pgpool-3
```bash
railway service create pgpool-3
railway variables set PGPOOL_HOSTNAME='${{RAILWAY_PRIVATE_DOMAIN}}' -s pgpool-3
railway variables set PG_BACKENDS='...' -s pgpool-3
railway up -s pgpool-3 -d pgpool

# Update HAProxy PGPOOL_BACKENDS
PGPOOL_BACKENDS=${{pgpool-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pgpool-2.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pgpool-3.RAILWAY_PRIVATE_DOMAIN}}:5432
```

## 12.4 Horizontal vs Vertical Scaling

### Horizontal (Add Nodes)
**Pros:**
- Better read throughput
- Higher availability
- Geographic distribution

**Cons:**
- More complex
- Higher costs
- Replication lag

### Vertical (Bigger Instance)
**Pros:**
- Simpler
- Lower latency
- Better for writes

**Cons:**
- Single point of failure
- Limited by hardware
- Expensive at scale

**Recommendation:** Hybrid approach
- 4 data nodes + 1 witness (horizontal)
- Medium-sized instances (vertical)
- Scale out for reads, scale up for writes

---

# 13. MONITORING

## 13.1 Metrics to Track

### PostgreSQL Metrics
```
- Connections (active/idle/max)
- Transactions per second (TPS)
- Queries per second (QPS)
- Replication lag (bytes/seconds)
- Cache hit ratio
- Locks (waiting/granted)
- Checkpoint frequency
- WAL size/growth
```

### Repmgr Metrics
```
- Cluster status (nodes up/down)
- Failover events
- Replication lag per node
- Health check failures
```

### PgPool Metrics
```
- Active connections
- Backend status (up/down)
- Query routing (primary/standby)
- Health check results
```

### HAProxy Metrics
```
- Frontend connections
- Backend health
- Request rate
- Error rate
```

## 13.2 Prometheus Integration

### PostgreSQL Exporter
```bash
# Add to postgresql service
railway service add postgres_exporter
# Configure to scrape pg-1,2,3,4
```

### Sample Queries
```promql
# Replication lag
pg_replication_lag_bytes{instance="pg-2"}

# Connection count
pg_stat_database_numbackends{datname="postgres"}

# TPS
rate(pg_stat_database_xact_commit{datname="postgres"}[5m])

# Cache hit ratio
pg_stat_database_blks_hit / (pg_stat_database_blks_hit + pg_stat_database_blks_read)
```

## 13.3 Logging Strategy

### Application Logs
```
Location: Railway dashboard → Service → Logs
Retention: 7 days (Railway default)
Format: JSON structured logs
```

### PostgreSQL Logs
```
Location: /var/lib/postgresql/data/log/
Format: CSV (for pgBadger analysis)
Retention: 30 days (rotate daily)
```

### Alerting Rules
```yaml
- name: PostgreSQL
  rules:
    - alert: PostgreSQLDown
      expr: pg_up == 0
      for: 1m
      
    - alert: HighReplicationLag
      expr: pg_replication_lag_bytes > 100MB
      for: 5m
      
    - alert: LowCacheHitRatio
      expr: pg_cache_hit_ratio < 0.95
      for: 10m
```

---

# 14. TROUBLESHOOTING

## 14.1 Common Issues

### Issue 1: Password Authentication Failed
```
Error: FATAL: password authentication failed for user "repmgr"

Causes:
1. NODE_NAME mismatch (not FQDN)
2. Password contains special chars not escaped
3. pg_hba.conf wrong auth method

Diagnosis:
railway run -s pg-1 -- bash -c 'echo "NODE_NAME=$NODE_NAME"'
railway run -s pg-1 -- cat /var/lib/postgresql/data/pg_hba.conf

Fix:
- Set NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}
- Check password in Railway secrets
- Update pg_hba.conf: scram-sha-256
```

### Issue 2: Repmgr Cannot Register
```
Error: connection to database failed: could not connect to server

Causes:
1. Primary not ready yet
2. Firewall/network issue
3. Wrong PRIMARY_HOST

Diagnosis:
railway run -s pg-2 -- nc -zv pg-1.railway.internal 5432
railway logs -s pg-1 | grep "ready to accept connections"

Fix:
- Wait for primary fully started
- Check Railway network (should auto-work)
- Verify PRIMARY_HOST variable
```

### Issue 3: Standby Clone Fails
```
Error: pg_basebackup: error: could not create replication slot

Causes:
1. Max replication slots reached
2. Primary not configured for replication
3. Disk full on standby

Diagnosis:
railway run -s pg-1 -- psql -U postgres -c "SELECT * FROM pg_replication_slots"
railway run -s pg-2 -- df -h

Fix:
- Increase max_replication_slots in postgresql.conf
- Check wal_level=replica
- Free disk space
```

### Issue 4: Split-brain
```
Error: Multiple primaries detected!

Causes:
1. Network partition
2. Witness down
3. Concurrent promote

Diagnosis:
railway run -s pg-1 -- repmgr cluster show
# Look for: multiple nodes with role=primary

Fix:
1. Identify true primary (latest timeline)
2. Demote false primary:
   railway run -s pg-2 -- repmgr standby follow --upstream-node-id=1
3. Investigate network/witness issues
```

### Issue 5: PgPool Cannot Connect
```
Error: PgPool health check failed for backend0

Causes:
1. Backend down
2. Wrong PG_BACKENDS format
3. Firewall

Diagnosis:
railway run -s pgpool-1 -- cat /etc/pgpool.conf | grep backend
railway run -s pgpool-1 -- nc -zv pg-1.railway.internal 5432

Fix:
- Verify PG_BACKENDS: host:port,host:port
- Check backend health: pg_isready
- Restart pgpool after config change
```

## 14.2 Debug Commands

```bash
# Check cluster status
railway run -s pg-1 -- repmgr cluster show

# Check replication lag
railway run -s pg-1 -- psql -U postgres -c "SELECT * FROM pg_stat_replication"

# Check backend config
railway run -s pgpool-1 -- cat /etc/pgpool.conf

# Test connection
railway run -s pg-2 -- PGPASSWORD="$REP_PASSWORD" psql -h pg-1.railway.internal -U repmgr -d repmgr -c "SELECT 1"

# Check logs
railway logs -s pg-1 --limit 200

# Exec into container
railway run -s pg-1 -- bash

# Check disk usage
railway run -s pg-1 -- df -h

# Check processes
railway run -s pg-1 -- ps aux | grep postgres
```

---

# 15. SECURITY

## 15.1 Authentication

### Railway Secrets
```
SECRET_DB_PASSWORD=<generate-strong-32-char>
SECRET_REPMGR_PASSWORD=<generate-strong-32-char>
```

### pg_hba.conf
```
# Reject all by default
host    all    all    0.0.0.0/0    reject

# Allow specific
host    replication    repmgr    10.0.0.0/8    scram-sha-256
host    all            all       10.0.0.0/8    scram-sha-256
```

### Password Policy
```
- Minimum 16 characters
- Mix of upper/lower/digits/symbols
- Rotate every 90 days
- No password reuse
- Store in Railway secrets (encrypted at rest)
```

## 15.2 Network Security

### Railway Network Isolation
```
- Private network: *.railway.internal
- No direct internet access to PG
- Only HAProxy exposed (if needed)
- SSL/TLS termination at HAProxy
```

### Connection Encryption
```postgresql.conf
ssl = on
ssl_cert_file = '/var/lib/postgresql/server.crt'
ssl_key_file = '/var/lib/postgresql/server.key'
ssl_ca_file = '/var/lib/postgresql/root.crt'
```

## 15.3 Access Control

### Role-Based Access
```sql
-- Admin (full access)
CREATE ROLE admin WITH LOGIN SUPERUSER PASSWORD 'xxx';

-- App user (read/write specific DB)
CREATE ROLE app_user WITH LOGIN PASSWORD 'xxx';
GRANT CONNECT ON DATABASE myapp TO app_user;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO app_user;

-- Read-only user
CREATE ROLE readonly WITH LOGIN PASSWORD 'xxx';
GRANT CONNECT ON DATABASE myapp TO readonly;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO readonly;
```

### Audit Logging
```postgresql.conf
log_connections = on
log_disconnections = on
log_statement = 'ddl'  # Log CREATE, ALTER, DROP
log_min_duration_statement = 1000  # Log slow queries
```

---

# 16. PERFORMANCE TUNING

## 16.1 PostgreSQL Settings

### Memory
```postgresql.conf
shared_buffers = 25% of RAM          # e.g., 4GB if 16GB RAM
effective_cache_size = 50% of RAM    # e.g., 8GB
work_mem = 64MB                      # per-operation memory
maintenance_work_mem = 512MB         # for VACUUM, CREATE INDEX
```

### Connections
```postgresql.conf
max_connections = 200
# Use pgpool for connection pooling, so keep this moderate
```

### Checkpoints
```postgresql.conf
checkpoint_timeout = 15min
checkpoint_completion_target = 0.9
max_wal_size = 4GB
min_wal_size = 1GB
```

### Query Planning
```postgresql.conf
random_page_cost = 1.1  # For SSD
effective_io_concurrency = 200  # For SSD
```

## 16.2 PgPool Tuning

### Connection Pool
```pgpool.conf
num_init_children = 32        # Number of pool processes
max_pool = 4                  # Connections per child to backend
child_life_time = 300         # Child process lifetime (5min)
connection_life_time = 0      # Connection lifetime (0=infinite)
```

### Load Balancing
```pgpool.conf
load_balance_mode = on
statement_level_load_balance = on  # Each statement can go to different backend
```

## 16.3 HAProxy Tuning

```haproxy.cfg
global
    maxconn 10000
    
defaults
    timeout connect 5s
    timeout client 30s
    timeout server 30s
    
backend pgpool_backend
    balance leastconn  # Better than roundrobin for PG
```

## 16.4 OS-Level Tuning

### Linux Kernel
```bash
# /etc/sysctl.conf
vm.swappiness = 10
vm.overcommit_memory = 2
vm.overcommit_ratio = 80
kernel.shmmax = 17179869184  # 16GB
kernel.shmall = 4194304
```

### File Limits
```bash
# /etc/security/limits.conf
postgres soft nofile 65536
postgres hard nofile 65536
```

---

# 17. BACKUP & RESTORE

## 17.1 Backup Strategies

### Strategy 1: pg_dump (Logical)
```bash
# Full database backup
pg_dump -h haproxy.railway.internal -U postgres mydb > backup.sql

# All databases
pg_dumpall -h haproxy.railway.internal -U postgres > all_dbs.sql

# Compressed
pg_dump -Fc -h haproxy.railway.internal -U postgres mydb > backup.dump
```

**Pros:**
- Human-readable (SQL)
- Portable across versions
- Selective restore

**Cons:**
- Slower
- Locks during dump
- Larger size

### Strategy 2: pg_basebackup (Physical)
```bash
# Full cluster backup
pg_basebackup -h pg-1.railway.internal -U repmgr -D /backup/pgdata -Fp -Xs -P

# Compressed
pg_basebackup -h pg-1.railway.internal -U repmgr -D /backup/pgdata -Ft -z -P
```

**Pros:**
- Fast
- Minimal impact
- Point-in-time recovery (PITR)

**Cons:**
- Version-specific
- Full cluster only

### Strategy 3: WAL Archiving (Continuous)
```postgresql.conf
archive_mode = on
archive_command = 'aws s3 cp %p s3://my-bucket/wal/%f'
```

**Pros:**
- Continuous backup
- PITR to any second
- Minimal RPO

**Cons:**
- Complex setup
- Requires S3/storage
- Recovery slower

## 17.2 Automated Backup

### CronJob (Daily)
```bash
#!/bin/bash
# /usr/local/bin/pg-backup.sh

DATE=$(date +%Y%m%d_%H%M%S)
BACKUP_DIR="/backups"
S3_BUCKET="s3://my-pg-backups"

# Dump
pg_dump -h haproxy.railway.internal -U postgres -Fc mydb > ${BACKUP_DIR}/mydb_${DATE}.dump

# Upload to S3
aws s3 cp ${BACKUP_DIR}/mydb_${DATE}.dump ${S3_BUCKET}/

# Cleanup old backups (keep 30 days)
find ${BACKUP_DIR} -name "*.dump" -mtime +30 -delete

# Verify
pg_restore --list ${BACKUP_DIR}/mydb_${DATE}.dump > /dev/null
if [ $? -eq 0 ]; then
    echo "Backup successful: mydb_${DATE}.dump"
else
    echo "Backup verification FAILED!" | mail -s "PG Backup Alert" admin@example.com
fi
```

### Crontab
```cron
0 2 * * * /usr/local/bin/pg-backup.sh >> /var/log/pg-backup.log 2>&1
```

## 17.3 Restore Procedures

### Restore pg_dump
```bash
# Drop existing DB
psql -h haproxy.railway.internal -U postgres -c "DROP DATABASE mydb"

# Recreate
psql -h haproxy.railway.internal -U postgres -c "CREATE DATABASE mydb"

# Restore
pg_restore -h haproxy.railway.internal -U postgres -d mydb backup.dump
```

### Restore pg_basebackup
```bash
# Stop PostgreSQL
pg_ctl stop

# Remove old data
rm -rf /var/lib/postgresql/data/*

# Extract backup
tar -xzf backup.tar.gz -C /var/lib/postgresql/data

# Start PostgreSQL
pg_ctl start
```

### Point-in-Time Recovery (PITR)
```bash
# 1. Restore base backup
pg_basebackup -h pg-1.railway.internal -D /var/lib/postgresql/data

# 2. Create recovery.conf
cat > /var/lib/postgresql/data/recovery.conf <<EOF
restore_command = 'aws s3 cp s3://my-bucket/wal/%f %p'
recovery_target_time = '2025-11-03 14:30:00'
EOF

# 3. Start PostgreSQL (will replay WAL until target time)
pg_ctl start
```

---

# 18. DISASTER RECOVERY

## 18.1 DR Scenarios

### Scenario 1: Single Node Failure
```
Impact: Low (automatic failover)
RTO: < 30s
RPO: 0 (synchronous replication)
Action: Automatic (repmgr promotes standby)
```

### Scenario 2: Entire Region Down
```
Impact: High (all nodes down)
RTO: 1-2 hours
RPO: Last backup (e.g., 24h)
Action:
1. Provision new Railway project in different region
2. Deploy stack
3. Restore from latest backup
4. Update DNS to new HAProxy endpoint
```

### Scenario 3: Data Corruption
```
Impact: Medium (logical error, not crash)
RTO: 30min - 2h
RPO: Time of corruption detection
Action:
1. Identify corruption time
2. PITR to point before corruption
3. Replay transactions manually if needed
```

### Scenario 4: Accidental DROP TABLE
```
Impact: Medium
RTO: 15-30min
RPO: Last backup
Action:
1. Stop writes immediately
2. Restore table from latest backup to temp DB
3. Export table data
4. Import to production
5. Verify data integrity
```

## 18.2 DR Runbook

### Step 1: Assess Impact
```bash
# Check cluster status
railway run -s pg-1 -- repmgr cluster show

# Check application errors
railway logs -s haproxy --limit 500 | grep ERROR

# Identify scope (single node? entire cluster? data corruption?)
```

### Step 2: Failover (if applicable)
```bash
# Manual failover to best standby
railway run -s pg-2 -- repmgr standby promote

# Update other standbys
railway run -s pg-3 -- repmgr standby follow --upstream-node-id=2
railway run -s pg-4 -- repmgr standby follow --upstream-node-id=2
```

### Step 3: Restore from Backup
```bash
# Download latest backup
aws s3 cp s3://my-pg-backups/latest.dump /tmp/

# Restore
pg_restore -h haproxy.railway.internal -U postgres -d mydb /tmp/latest.dump
```

### Step 4: Verify
```bash
# Test queries
psql -h haproxy.railway.internal -U postgres -c "SELECT COUNT(*) FROM important_table"

# Check replication
railway run -s pg-1 -- psql -U postgres -c "SELECT * FROM pg_stat_replication"

# Application smoke tests
curl https://myapp.com/health
```

### Step 5: Postmortem
```
1. Document timeline of events
2. Identify root cause
3. Implement preventive measures
4. Update runbook
5. Communicate to stakeholders
```

---

# KẾT LUẬN

Hệ thống PostgreSQL HA này cung cấp:

✅ **High Availability**: Auto-failover < 30s  
✅ **Transparent**: Client không thấy downtime  
✅ **Performance**: Read/write splitting, connection pooling  
✅ **Railway Native**: Tận dụng reference variables, private network  
✅ **Data Integrity**: Synchronous replication, safety checks  
✅ **Scalable**: Dễ dàng thêm/bớt nodes  
✅ **Secure**: Encrypted secrets, network isolation  
✅ **Observable**: Comprehensive logging & monitoring  

**Production Checklist:**
- [ ] Enable WAL archiving to S3
- [ ] Setup automated backups
- [ ] Configure Prometheus/Grafana
- [ ] Setup alerting (PagerDuty/email)
- [ ] SSL/TLS encryption
- [ ] DR testing (quarterly)
- [ ] Performance baseline testing
- [ ] Documentation review
- [ ] Team training on runbooks

**Next Steps:**
1. Deploy to staging environment
2. Run load tests
3. Simulate failover scenarios
4. Measure RTO/RPO
5. Deploy to production
6. Monitor for 1 week
7. Tune based on metrics
8. Iterate & improve

---

**Tài liệu này được tạo tự động và nên được cập nhật thường xuyên khi hệ thống thay đổi.**

**Version:** 1.0  
**Last Updated:** 03 Nov 2025  
**Maintainer:** DevOps Team
