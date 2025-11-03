#!/usr/bin/env bash
# Script deploy đơn giản: build images với Railway hoặc Docker local + deploy với Railway CLI
set -euo pipefail

# Parse arguments
PREFIX=""
while [[ $# -gt 0 ]]; do
  case $1 in
    --prefix)
      PREFIX="$2"
      shift 2
      ;;
    *)
      echo "❌ Unknown option: $1"
      echo "Usage: $0 [--prefix <prefix>]"
      exit 1
      ;;
  esac
done

# Service names với prefix
PG1="${PREFIX:+${PREFIX}-}pg-1"
PG2="${PREFIX:+${PREFIX}-}pg-2"
PG3="${PREFIX:+${PREFIX}-}pg-3"
PG4="${PREFIX:+${PREFIX}-}pg-4"
WITNESS="${PREFIX:+${PREFIX}-}witness"
PGPOOL1="${PREFIX:+${PREFIX}-}pgpool-1"
PGPOOL2="${PREFIX:+${PREFIX}-}pgpool-2"
HAPROXY="${PREFIX:+${PREFIX}-}haproxy"

echo "=========================================="
echo "Railway PostgreSQL HA - Deploy Helper"
echo "=========================================="
echo ""
if [ -n "$PREFIX" ]; then
  echo "📌 Prefix: $PREFIX"
  echo "   Services: $PG1, $PG2, ..."
  echo ""
fi
echo "⚠️  Lưu ý: Script này chỉ là helper."
echo "Railway có thể tự động build từ GitHub integration."
echo ""
echo "Đảm bảo bạn đã:"
echo "  ✓ Login Railway CLI (railway login)"
echo "  ✓ Link project (railway link)"
echo "  ✓ Tạo services (chạy railway-config/create-services.sh)"
echo ""
echo "=========================================="
echo ""

cat <<'EOF'
📋 HƯỚNG DẪN DEPLOY THỦ CÔNG:

Bước 1: Commit code lên Git
────────────────────────────
cd /root/railway-pg-rep-ha-pg
git init
git add .
git commit -m "Initial PostgreSQL HA setup for Railway"
git remote add origin <YOUR_REPO_URL>
git push -u origin main

Bước 2: Kết nối Railway với GitHub repo
────────────────────────────────────────
1. Vào Railway Dashboard
2. Chọn Project của bạn
3. Vào Settings → GitHub Repo
4. Connect repository
5. Chọn repo vừa push

Bước 3: Cấu hình build cho từng service
────────────────────────────────────────
Mỗi service cần config build path:

• $PG1, $PG2, $PG3, $PG4, $WITNESS:
  Root Directory: /postgresql
  Dockerfile Path: /postgresql/Dockerfile

• $PGPOOL1, $PGPOOL2:
  Root Directory: /pgpool
  Dockerfile Path: /pgpool/Dockerfile

• $HAPROXY:
  Root Directory: /haproxy
  Dockerfile Path: /haproxy/Dockerfile

Bước 4: Set secrets trên Railway Dashboard
────────────────────────────────────────────
Tạo 2 Shared Variables (cho tất cả services):
  • SECRET_DB_PASSWORD = <password mạnh>
  • SECRET_REPMGR_PASSWORD = <password mạnh>

Thêm vào TẤT CẢ pg-* services:
  • PG_PASSWORD=${{SECRET_DB_PASSWORD}}
  • REP_PASSWORD=${{SECRET_REPMGR_PASSWORD}}

Bước 5: Deploy theo thứ tự
──────────────────────────
1. Deploy $PG1 TRƯỚC (primary node)
   → Đợi logs thấy "database system is ready to accept connections"

2. Deploy $PG2, $PG3, $PG4 (standbys)
   → Có thể deploy song song

3. Deploy $WITNESS
   → Đợi đến khi ready

4. Deploy $PGPOOL1, $PGPOOL2
   → Có thể deploy song song

5. Deploy $HAPROXY (cuối cùng)
   → Load balancer sẽ route traffic đến pgpool

Bước 6: Kiểm tra cluster
─────────────────────────
# Xem logs
railway link --service $PG1
railway logs --tail 100

# Kiểm tra repmgr cluster
railway link --service $PG1
railway run su - postgres -c "repmgr -f /etc/repmgr.conf cluster show"

# Test connection giữa các node
railway link --service $PG2
railway run psql -h \${{${PG1}.RAILWAY_PRIVATE_DOMAIN}} -U postgres -c "SELECT version()"

# Hoặc test local connection
railway link --service $PG1
railway run psql -U postgres -c "SELECT version()"

════════════════════════════════════════════════
✅ HOÀN THÀNH
════════════════════════════════════════════════

Sau khi deploy xong, kết nối đến cluster qua HAProxy:
  Host: <${HAPROXY}-service-url>.railway.app
  Port: 5432
  User: postgres
  Password: <SECRET_DB_PASSWORD>
  Database: postgres

HAProxy sẽ tự động:
  → Route đến $PGPOOL1 hoặc $PGPOOL2
  → PgPool tự động phân tải read/write
  → Failover tự động khi có node down

════════════════════════════════════════════════
EOF

echo ""
echo "Để chạy lại script này: ./deploy.sh${PREFIX:+ --prefix $PREFIX}"
echo ""
