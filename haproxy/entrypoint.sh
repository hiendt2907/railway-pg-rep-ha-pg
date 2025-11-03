#!/usr/bin/env bash
set -euo pipefail

: ${PGPOOL_BACKENDS:?❌ Thiếu biến PGPOOL_BACKENDS (danh sách host:port cách nhau bởi dấu phẩy)}

log(){ echo "[$(date +'%Y-%m-%d %H:%M:%S')] [haproxy] $*" >&2; }

log "┌─────────────────────────────────────────┐"
log "│       HAProxy - Khởi động              │"
log "├─────────────────────────────────────────┤"
log "│ PGPOOL_BACKENDS: $PGPOOL_BACKENDS"
log "└─────────────────────────────────────────┘"

# Render haproxy config
render_cfg(){
  log "📝 Render haproxy.cfg từ PGPOOL_BACKENDS..."
  
  IFS=',' read -ra POOLS <<< "$PGPOOL_BACKENDS"
  
  cp /etc/haproxy.cfg.template /etc/haproxy.cfg
  
  log "🔗 Cấu hình pgpool backends:"
  log "   PgPool 1: ${POOLS[0]:-không có}"
  log "   PgPool 2: ${POOLS[1]:-không có}"
  
  sed -i "s|{{PGPOOL1}}|${POOLS[0]:-}|g" /etc/haproxy.cfg || true
  sed -i "s|{{PGPOOL2}}|${POOLS[1]:-}|g" /etc/haproxy.cfg || true
  
  log "✓ Đã tạo /etc/haproxy.cfg"
}

# Fencing: nếu pgpool down, đánh dấu backup để traffic drain mượt mà
fencing_loop(){
  log "🛡️  Bắt đầu fencing monitor loop..."
  
  while true; do
    healthy_count=0
    
    for p in ${PGPOOL_BACKENDS//,/ }; do
      host=${p%%:*}
      port=${p##*:}
      
      if nc -z -w2 $host $port >/dev/null 2>&1; then
        healthy_count=$((healthy_count+1))
      fi
    done
    
    log "📊 Pgpool instances healthy: $healthy_count/${#POOLS[@]}"
    
    # Trong production, ở đây nên reload HAProxy config
    # hoặc update backend weights dựa trên health status
    
    sleep 5
  done
}

# ═══════════════════════════════════════
# Main Flow
# ═══════════════════════════════════════

render_cfg

log "🚀 Khởi động fencing monitor (background)..."
fencing_loop &

log "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
log "🚀 Khởi động HAProxy ở foreground..."
log "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

# Khởi động haproxy
exec haproxy -f /etc/haproxy.cfg -db
