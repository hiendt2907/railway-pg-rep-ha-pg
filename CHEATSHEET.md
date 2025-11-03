# Cheat Sheet - Các lệnh hữu ích

## 🚀 Quick Commands

### Git Operations
```bash
# Init và commit
cd /root/railway-pg-rep-ha-pg
git init
git add .
git commit -m "Initial PostgreSQL HA setup for Railway"

# Push lên GitHub (sau khi tạo repo)
git remote add origin https://github.com/YOUR_USERNAME/railway-pg-ha.git
git branch -M main
git push -u origin main
```

### Railway CLI Setup
```bash
# Install Railway CLI
npm install -g @railway/cli

# Login
railway login

# Link project
railway link

# Create services
cd railway-config
./create-services.sh --pg-count 4 --pgpool-count 2
```

### Deploy Commands
```bash
# Deploy từng service
railway up -s pg-1
railway up -s pg-2
railway up -s pg-3
railway up -s pg-4
railway up -s pg-witness
railway up -s pgpool-1
railway up -s pgpool-2
railway up -s haproxy

# Hoặc deploy tất cả (không khuyến khích)
railway up
```

---

## 📊 Monitoring & Debugging

### Xem logs
```bash
# Logs của một service
railway logs -s pg-1 --tail 100

# Follow logs (real-time)
railway logs -s pg-1 --follow

# Logs của tất cả services
for svc in pg-1 pg-2 pg-3 pg-4 pg-witness pgpool-1 pgpool-2 haproxy; do
  echo "=== $svc ==="
  railway logs -s $svc --tail 10
done
```

### Kiểm tra cluster status
```bash
# Repmgr cluster show
railway run -s pg-1 -- su - postgres -c "repmgr cluster show"

# PostgreSQL version
railway run -s pg-1 -- su - postgres -c "psql -c 'SELECT version()'"

# Replication status
railway run -s pg-1 -- su - postgres -c "psql -c 'SELECT * FROM pg_stat_replication'"
```

### Exec vào container
```bash
# Exec bash
railway run -s pg-1 -- bash

# Exec psql
railway run -s pg-1 -- su - postgres -c "psql"

# Run một lệnh cụ thể
railway run -s pg-1 -- su - postgres -c "pg_ctl status -D /var/lib/postgresql/data"
```

---

## 🔧 Configuration

### Xem variables
```bash
# Xem variables của một service
railway variables -s pg-1

# Xem tất cả variables
railway variables

# Xem shared variables
railway variables --shared
```

### Set variables
```bash
# Set một variable
railway variables set NODE_ID=1 -s pg-1

# Set multiple variables
railway variables set \
  NODE_ID=1 \
  NODE_NAME='${{RAILWAY_PRIVATE_DOMAIN}}' \
  IS_WITNESS=false \
  -s pg-1

# Set shared variable
railway variables set SECRET_DB_PASSWORD='your-password' --shared
```

### Unset variables
```bash
# Xóa một variable
railway variables unset NODE_ID -s pg-1
```

---

## 🗄️ Database Operations

### Connect đến database
```bash
# Từ local machine (cần Railway CLI)
railway connect -s pg-1

# Hoặc dùng psql trực tiếp với public URL
psql -h your-haproxy.railway.app -p 5432 -U postgres -d postgres
```

### Backup database
```bash
# Backup toàn bộ database
railway run -s pg-1 -- su - postgres -c "
  pg_dump -U postgres -d postgres -F c -f /tmp/backup.dump
"

# Backup schema only
railway run -s pg-1 -- su - postgres -c "
  pg_dump -U postgres -d postgres --schema-only > /tmp/schema.sql
"

# Backup data only
railway run -s pg-1 -- su - postgres -c "
  pg_dump -U postgres -d postgres --data-only > /tmp/data.sql
"
```

### Restore database
```bash
# Restore từ backup
railway run -s pg-1 -- su - postgres -c "
  pg_restore -U postgres -d postgres /tmp/backup.dump
"
```

---

## 🔄 Service Management

### Restart service
```bash
# Restart một service
railway restart -s pg-1

# Restart tất cả services
railway restart
```

### Stop/Start service
```bash
# Stop
railway service stop pg-1

# Start
railway service start pg-1
```

### Delete service
```bash
# Delete service (CẢNH BÁO: Mất data!)
railway service delete pg-1
```

---

## 🧪 Testing

### Test failover
```bash
# 1. Stop primary
railway service stop pg-1

# 2. Check cluster status từ standby
railway run -s pg-2 -- su - postgres -c "repmgr cluster show"

# 3. Verify new primary được elect
# Sẽ thấy pg-2 hoặc pg-3 là primary mới

# 4. Test connection vẫn hoạt động
psql -h your-haproxy.railway.app -p 5432 -U postgres -c "SELECT 1"

# 5. Start lại pg-1
railway service start pg-1

# 6. Verify pg-1 rejoin như standby
railway run -s pg-1 -- su - postgres -c "repmgr cluster show"
```

### Test read/write splitting
```bash
# Write test (phải đến primary)
psql -h your-haproxy.railway.app -p 5432 -U postgres -c "
  CREATE TABLE test_rw (id serial, data text);
  INSERT INTO test_rw (data) VALUES ('test');
"

# Read test (có thể đến standby)
psql -h your-haproxy.railway.app -p 5432 -U postgres -c "
  SELECT * FROM test_rw;
"
```

---

## 🔍 Troubleshooting

### Kiểm tra authentication
```bash
# Test từ bên trong container
railway run -s pg-1 -- su - postgres -c "
  PGPASSWORD=\$PG_PASSWORD psql -h localhost -U postgres -c 'SELECT 1'
"

# Test repmgr user
railway run -s pg-1 -- su - postgres -c "
  PGPASSWORD=\$REP_PASSWORD psql -h localhost -U repmgr -d repmgr -c 'SELECT 1'
"
```

### Kiểm tra network connectivity
```bash
# Ping giữa các services
railway run -s pg-2 -- ping -c 3 pg-1.railway.internal

# Test TCP port
railway run -s pg-2 -- nc -zv pg-1.railway.internal 5432

# Resolve hostname
railway run -s pg-1 -- hostname
railway run -s pg-1 -- cat /etc/hosts
```

### Kiểm tra replication
```bash
# Trên primary
railway run -s pg-1 -- su - postgres -c "
  psql -c 'SELECT * FROM pg_stat_replication'
"

# Trên standby
railway run -s pg-2 -- su - postgres -c "
  psql -c 'SELECT * FROM pg_stat_wal_receiver'
"

# Kiểm tra replication lag
railway run -s pg-1 -- su - postgres -c "
  psql -c \"
    SELECT client_addr,
           state,
           sync_state,
           pg_wal_lsn_diff(pg_current_wal_lsn(), sent_lsn) AS lag_bytes
    FROM pg_stat_replication
  \"
"
```

### Kiểm tra config files
```bash
# Xem repmgr.conf
railway run -s pg-1 -- cat /etc/repmgr.conf

# Xem postgresql.conf
railway run -s pg-1 -- cat /var/lib/postgresql/data/postgresql.conf

# Xem pg_hba.conf
railway run -s pg-1 -- cat /var/lib/postgresql/data/pg_hba.conf
```

---

## 📈 Performance Monitoring

### Query performance
```bash
# Slow queries
railway run -s pg-1 -- su - postgres -c "
  psql -c \"
    SELECT query, calls, total_time, mean_time
    FROM pg_stat_statements
    ORDER BY total_time DESC
    LIMIT 10
  \"
"

# Active connections
railway run -s pg-1 -- su - postgres -c "
  psql -c 'SELECT count(*) FROM pg_stat_activity'
"

# Database size
railway run -s pg-1 -- su - postgres -c "
  psql -c \"
    SELECT pg_database.datname,
           pg_size_pretty(pg_database_size(pg_database.datname)) AS size
    FROM pg_database
  \"
"
```

### PgPool stats
```bash
# Pool status
railway run -s pgpool-1 -- pcp_pool_status

# Node info
railway run -s pgpool-1 -- pcp_node_info

# Process count
railway run -s pgpool-1 -- pcp_proc_count
```

---

## 🔐 Security

### Rotate passwords
```bash
# 1. Tạo password mới
NEW_PASSWORD=$(openssl rand -base64 32)

# 2. Update Railway secret
railway variables set SECRET_DB_PASSWORD="$NEW_PASSWORD" --shared

# 3. Update trong database
railway run -s pg-1 -- su - postgres -c "
  psql -c \"ALTER ROLE postgres WITH PASSWORD '$NEW_PASSWORD'\"
"

# 4. Restart services để apply password mới
railway restart
```

### Check permissions
```bash
# List users
railway run -s pg-1 -- su - postgres -c "psql -c '\du'"

# List databases
railway run -s pg-1 -- su - postgres -c "psql -c '\l'"

# Check pg_hba rules
railway run -s pg-1 -- cat /var/lib/postgresql/data/pg_hba.conf
```

---

## 📦 Volume Management

### List volumes
```bash
# Xem volumes trong Railway Dashboard
# Service → Settings → Volumes
```

### Delete volume (CẢNH BÁO!)
```bash
# Chỉ làm điều này khi chắc chắn muốn XÓA DATA!
# Railway Dashboard → Service → Settings → Volumes → Delete
```

---

## 🎯 Common Workflows

### Full redeploy
```bash
# 1. Stop tất cả services
railway service stop pg-1 pg-2 pg-3 pg-4 pg-witness pgpool-1 pgpool-2 haproxy

# 2. Delete volumes (nếu cần clean slate)
# Làm thủ công trên Dashboard

# 3. Deploy lại theo thứ tự
railway up -s pg-1
sleep 30
railway up -s pg-2 -s pg-3 -s pg-4
sleep 20
railway up -s pg-witness
sleep 10
railway up -s pgpool-1 -s pgpool-2
sleep 10
railway up -s haproxy
```

### Add new standby node
```bash
# 1. Tạo service mới
railway service create pg-5

# 2. Set variables
railway variables set NODE_ID=5 -s pg-5
railway variables set NODE_NAME='${{RAILWAY_PRIVATE_DOMAIN}}' -s pg-5
railway variables set PG_PASSWORD='${{SECRET_DB_PASSWORD}}' -s pg-5
railway variables set REP_PASSWORD='${{SECRET_REPMGR_PASSWORD}}' -s pg-5
railway variables set IS_WITNESS=false -s pg-5

# 3. Update PgPool backends
railway variables set \
  PG_BACKENDS='${{pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-2.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-3.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-4.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-5.RAILWAY_PRIVATE_DOMAIN}}:5432' \
  -s pgpool-1

# 4. Deploy pg-5
railway up -s pg-5

# 5. Verify
railway run -s pg-1 -- su - postgres -c "repmgr cluster show"
```

---

## 📚 Help & Documentation

### Script help
```bash
# create-services.sh help
./railway-config/create-services.sh --help

# deploy.sh
./deploy.sh

# quickstart
./quickstart.sh
```

### Railway CLI help
```bash
railway --help
railway logs --help
railway run --help
railway variables --help
```

---

## 🔗 Useful Links

- **Railway Docs**: https://docs.railway.app
- **PostgreSQL Docs**: https://www.postgresql.org/docs/
- **Repmgr Docs**: https://repmgr.org/docs/
- **PgPool Docs**: https://www.pgpool.net/docs/
- **HAProxy Docs**: https://www.haproxy.org/

---

**Lưu file này để reference nhanh!** 📖
