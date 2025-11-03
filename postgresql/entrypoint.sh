#!/usr/bin/env bash
set -euo pipefail

# Entrypoint tối giản và defensive cho Postgres container với repmgr
# Biến bắt buộc (từ Railway): NODE_ID, NODE_NAME, PG_PASSWORD, REP_PASSWORD, IS_WITNESS

log(){ echo "[$(date +'%Y-%m-%d %H:%M:%S')] [entrypoint] $*" >&2; }

# Kiểm tra biến bắt buộc
: ${NODE_ID:?❌ Thiếu biến NODE_ID}
: ${NODE_NAME:?❌ Thiếu biến NODE_NAME}
: ${PG_PASSWORD:?❌ Thiếu biến PG_PASSWORD}
: ${REP_PASSWORD:?❌ Thiếu biến REP_PASSWORD}
: ${IS_WITNESS:=false}

PGDATA=${PGDATA:-/var/lib/postgresql/data}
REPMGR_CONF_TPL=/etc/repmgr.conf.template
REPMGR_CONF=/etc/repmgr.conf

log "┌─────────────────────────────────────────┐"
log "│   PostgreSQL HA Node - Khởi động       │"
log "├─────────────────────────────────────────┤"
log "│ NODE_ID:      $NODE_ID"
log "│ NODE_NAME:    $NODE_NAME"
log "│ IS_WITNESS:   $IS_WITNESS"
log "│ PGDATA:       $PGDATA"
log "└─────────────────────────────────────────┘"

# Render repmgr.conf từ template
render_repmgr(){
  log "📝 Render repmgr.conf từ template..."
  sed \
    -e "s|{{NODE_ID}}|${NODE_ID}|g" \
    -e "s|{{NODE_NAME}}|${NODE_NAME}|g" \
    -e "s|{{REP_PASSWORD}}|${REP_PASSWORD}|g" \
    ${REPMGR_CONF_TPL} > ${REPMGR_CONF}
  chmod 600 ${REPMGR_CONF}
  log "✓ Đã tạo ${REPMGR_CONF}"
}

# Khởi tạo database nếu thư mục rỗng
init_db(){
  if [ -z "$(ls -A "$PGDATA" 2>/dev/null || true)" ]; then
    log "📦 Thư mục data rỗng. Khởi tạo database (initdb)..."
    su - postgres -c "initdb -D '$PGDATA'"
    
    log "🔐 Cấu hình pg_hba.conf cho replication..."
    cat >> ${PGDATA}/pg_hba.conf <<'HBA'
# Cho phép local connections
local   all             all                                     peer
host    all             all             127.0.0.1/32            md5
host    all             all             ::1/128                 md5

# Cho phép replication từ repmgr user (mọi host)
host    replication     repmgr          0.0.0.0/0               md5
host    replication     repmgr          ::/0                    md5

# Cho phép connections từ mọi host (Railway internal network)
host    all             all             0.0.0.0/0               md5
host    all             all             ::/0                    md5
HBA

    log "⚙️  Cấu hình postgresql.conf..."
    cat >> ${PGDATA}/postgresql.conf <<'CONF'
# Cấu hình cơ bản cho replication
listen_addresses = '*'

# Tắt archive để tránh di chuyển dữ liệu ngoài ý muốn
archive_mode = off
archive_command = ''

# Bật replication
wal_level = replica
max_wal_senders = 10
max_replication_slots = 10

# Đảm bảo tính toàn vẹn dữ liệu
synchronous_commit = on
fsync = on

# Logging để dễ debug
log_destination = 'stderr'
logging_collector = off
log_connections = on
log_disconnections = on
log_line_prefix = '%t [%p]: [%l-1] user=%u,db=%d,app=%a,client=%h '
CONF

    log "🚀 Khởi động Postgres tạm thời để tạo users..."
    su - postgres -c "pg_ctl -D '$PGDATA' -o '-c listen_addresses=127.0.0.1' -w start"
    
    log "👤 Tạo user repmgr và database repmgr..."
    su - postgres -c "psql -v ON_ERROR_STOP=1 --username=postgres <<-SQL
      -- Tạo repmgr user
      CREATE ROLE repmgr WITH LOGIN REPLICATION PASSWORD '$REP_PASSWORD';
      
      -- Tạo repmgr database
      CREATE DATABASE repmgr OWNER repmgr;
      
      -- Set password cho postgres superuser
      ALTER ROLE postgres WITH PASSWORD '$PG_PASSWORD';
      
      -- Log kết quả
      \du repmgr
      \l repmgr
SQL"
    
    log "✓ Đã tạo users và database"
    
    log "🛑 Dừng Postgres tạm thời..."
    su - postgres -c "pg_ctl -D '$PGDATA' -m fast -w stop"
    log "✓ Database đã được khởi tạo thành công"
  else
    log "ℹ️  Thư mục data không rỗng, bỏ qua initdb"
    log "ℹ️  Sẽ sử dụng data hiện có và tiếp tục khởi động"
  fi
}

# Đăng ký node với repmgr cluster
register_repmgr(){
  # Đảm bảo repmgr.conf tồn tại
  if [ ! -f ${REPMGR_CONF} ]; then
    render_repmgr
  fi
  
  log "🔗 Đăng ký node với repmgr cluster..."
  log "   NODE_ID=${NODE_ID}, NODE_NAME=${NODE_NAME}"
  
  # Kiểm tra xem node đã được đăng ký chưa
  if su - postgres -c "repmgr -f ${REPMGR_CONF} cluster show" >/dev/null 2>&1; then
    log "✓ Node đã là thành viên của cluster"
  else
    log "⚠️  Node chưa được đăng ký vào cluster"
    
    # Xác định node này nên làm primary hay standby
    if [ "${NODE_ID}" = "1" ] && [ "${IS_WITNESS}" != "true" ] && [ -z "$(ls -A "$PGDATA" 2>/dev/null || true)" ]; then
      log "👑 Bootstrap node này làm PRIMARY (NODE_ID=1 và PGDATA rỗng)"
      
      log "🚀 Khởi động Postgres..."
      su - postgres -c "pg_ctl -D '$PGDATA' -w start"
      
      log "📝 Đăng ký làm primary với repmgr..."
      su - postgres -c "repmgr -f ${REPMGR_CONF} primary register --force"
      
      log "🛑 Dừng Postgres để restart chính thức..."
      su - postgres -c "pg_ctl -D '$PGDATA' -m fast -w stop"
      
      log "✓ Đã bootstrap primary thành công"
    else
      log "📌 Node này sẽ hoạt động như standby hoặc witness"
      log "   NODE_ID=${NODE_ID}, IS_WITNESS=${IS_WITNESS}"
      log "⚠️  Cần clone từ primary node (pg-1) trước khi đăng ký"
      log "   → Sẽ được xử lý bởi repmgr standby clone trong lần restart tiếp theo"
    fi
  fi
}

# Khởi động Postgres ở foreground
start_postgres_foreground(){
  log "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  log "🚀 Khởi động PostgreSQL ở foreground..."
  log "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  exec su - postgres -c "postgres -D '$PGDATA'"
}

# ═══════════════════════════════════════════
# Main Flow
# ═══════════════════════════════════════════

render_repmgr
init_db
register_repmgr

# Chạy postgres như main process
start_postgres_foreground
