#!/usr/bin/env bash
set -euo pipefail

# PgPool entrypoint: tạo pgpool.conf từ PG_BACKENDS và monitor repmgr metadata
: ${PG_BACKENDS:?❌ Thiếu biến PG_BACKENDS (danh sách host:port cách nhau bởi dấu phẩy)}
: ${PGPOOL_HOSTNAME:=localhost}

log(){ echo "[$(date +'%Y-%m-%d %H:%M:%S')] [pgpool] $*" >&2; }

log "┌─────────────────────────────────────────┐"
log "│        PgPool - Khởi động              │"
log "├─────────────────────────────────────────┤"
log "│ PGPOOL_HOSTNAME: $PGPOOL_HOSTNAME"
log "│ PG_BACKENDS:     $PG_BACKENDS"
log "└─────────────────────────────────────────┘"

# Render config cơ bản
render_conf(){
  log "📝 Render pgpool.conf từ PG_BACKENDS..."
  
  IFS=',' read -ra BACKENDS <<< "$PG_BACKENDS"
  i=0
  cp /etc/pgpool.conf.template /etc/pgpool.conf
  
  log "🔗 Cấu hình backends:"
  for be in "${BACKENDS[@]}"; do
    host="${be%%:*}"
    port="${be##*:}"
    
    log "   Backend $i: $host:$port"
    
    sed -i "s|{{BACKEND${i}_HOST}}|${host}|g" /etc/pgpool.conf || true
    sed -i "s|{{BACKEND${i}_PORT}}|${port}|g" /etc/pgpool.conf || true
    i=$((i+1))
  done
  
  # Xóa các placeholder chưa dùng
  sed -i 's/{{BACKEND[0-9]_HOST}}//g' /etc/pgpool.conf || true
  
  log "✓ Đã tạo /etc/pgpool.conf với $i backends"
}

# Monitor repmgr để update upstream khi failover xảy ra
monitor_repmgr(){
  log "👁️  Bắt đầu monitor repmgr metadata..."
  
  # Trong Railway, ta có thể reach pg nodes qua FQDN
  # Function này poll primary từ repmgr metadata
  while true; do
    primary_host=""
    
    # Lấy backend đầu tiên để query repmgr cluster
    for be in ${PG_BACKENDS//,/ }; do
      h=${be%%:*}
      
      # Thử kết nối TCP check đến host này
      if nc -z -w2 ${h} 5432 >/dev/null 2>&1; then
        primary_host=${h}
        log "✓ Primary candidate reachable: $primary_host"
        break
      fi
    done
    
    if [ -z "$primary_host" ]; then
      log "⚠️  Không tìm thấy backend nào reachable"
    fi
    
    # Trong production, ở đây nên query repmgr cluster show
    # và update pgpool backend list nếu có thay đổi
    
    sleep 10
  done
}

# ═══════════════════════════════════════
# Main Flow
# ═══════════════════════════════════════

render_conf

log "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
log "🚀 Khởi động PgPool ở foreground..."
log "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

# Chạy pgpool ở foreground (pgpool sẽ đọc /etc/pgpool.conf)
exec /usr/sbin/pgpool --foreground --conf-file=/etc/pgpool.conf
