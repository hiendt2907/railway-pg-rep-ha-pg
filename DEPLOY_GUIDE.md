# Hướng dẫn Deploy PostgreSQL HA lên Railway

## 📋 Checklist trước khi bắt đầu

- [ ] Railway CLI đã cài đặt: `npm install -g @railway/cli`
- [ ] Đã login Railway: `railway login`
- [ ] Đã tạo project trên Railway Dashboard
- [ ] Đã link project: `railway link`
- [ ] Có GitHub account và repo

---

## Bước 1: Khởi tạo Git Repository

```bash
cd /root/railway-pg-rep-ha-pg

# Init git nếu chưa có
git init

# Add tất cả files
git add .

# Commit
git commit -m "Initial PostgreSQL HA setup for Railway

Features:
- PostgreSQL 15 với repmgr cho HA
- Auto-failover với repmgr
- PgPool cho read/write splitting
- HAProxy cho load balancing
- Tương thích hoàn toàn với Railway
- Sử dụng Railway reference variables
- Tắt archive mode để bảo vệ dữ liệu
"

# Tạo repo trên GitHub (hoặc dùng UI)
# gh repo create railway-pg-ha --public --source=. --remote=origin --push

# Hoặc add remote thủ công
git remote add origin https://github.com/YOUR_USERNAME/railway-pg-ha.git
git branch -M main
git push -u origin main
```

---

## Bước 2: Tạo Services trên Railway

### Option 1: Dùng Railway CLI (Khuyến nghị)

```bash
cd railway-config
chmod +x create-services.sh

# Tạo services với config mặc định (4 pg nodes + 2 pgpool)
./create-services.sh

# Hoặc custom
./create-services.sh --pg-count 3 --pgpool-count 1
```

### Option 2: Tạo thủ công trên Railway Dashboard

Vào Railway Dashboard → New Service → tạo các services sau:
- `pg-1`, `pg-2`, `pg-3`, `pg-4`
- `pg-witness`
- `pgpool-1`, `pgpool-2`
- `haproxy`

---

## Bước 3: Kết nối GitHub Repo với Railway

1. Vào Railway Dashboard
2. Chọn Project của bạn
3. Settings → GitHub Repo → Connect Repository
4. Chọn repo `railway-pg-ha` vừa tạo

---

## Bước 4: Cấu hình Build cho từng Service

### PostgreSQL Services (pg-1, pg-2, pg-3, pg-4, pg-witness)

Vào Settings của mỗi service:
- **Source**: GitHub repo đã connect
- **Root Directory**: `/postgresql`
- **Dockerfile Path**: `/postgresql/Dockerfile`
- **Watch Paths**: `/postgresql/**`

### PgPool Services (pgpool-1, pgpool-2)

- **Root Directory**: `/pgpool`
- **Dockerfile Path**: `/pgpool/Dockerfile`
- **Watch Paths**: `/pgpool/**`

### HAProxy Service

- **Root Directory**: `/haproxy`
- **Dockerfile Path**: `/haproxy/Dockerfile`
- **Watch Paths**: `/haproxy/**`

---

## Bước 5: Tạo Shared Secrets

Vào Railway Dashboard → Project → Variables → Shared:

```bash
# Click "New Shared Variable"
SECRET_DB_PASSWORD=<password-mạnh-ít-nhất-16-ký-tự>
SECRET_REPMGR_PASSWORD=<password-mạnh-ít-nhất-16-ký-tự>
```

**Lưu ý**: Dùng password generator để tạo password an toàn:
```bash
# Tạo password ngẫu nhiên 32 ký tự
openssl rand -base64 32
```

---

## Bước 6: Set Variables cho từng Service

### pg-1 (Primary Node)

```
NODE_ID=1
NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_PASSWORD=${{SECRET_DB_PASSWORD}}
REP_PASSWORD=${{SECRET_REPMGR_PASSWORD}}
IS_WITNESS=false
```

### pg-2, pg-3, pg-4 (Standby Nodes)

**pg-2:**
```
NODE_ID=2
NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_PASSWORD=${{SECRET_DB_PASSWORD}}
REP_PASSWORD=${{SECRET_REPMGR_PASSWORD}}
IS_WITNESS=false
```

**pg-3:**
```
NODE_ID=3
NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_PASSWORD=${{SECRET_DB_PASSWORD}}
REP_PASSWORD=${{SECRET_REPMGR_PASSWORD}}
IS_WITNESS=false
```

**pg-4:**
```
NODE_ID=4
NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_PASSWORD=${{SECRET_DB_PASSWORD}}
REP_PASSWORD=${{SECRET_REPMGR_PASSWORD}}
IS_WITNESS=false
```

### pg-witness (Witness Node)

```
NODE_ID=99
NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_PASSWORD=${{SECRET_DB_PASSWORD}}
REP_PASSWORD=${{SECRET_REPMGR_PASSWORD}}
IS_WITNESS=true
```

### pgpool-1

```
PGPOOL_HOSTNAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_BACKENDS=${{pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-2.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-3.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-4.RAILWAY_PRIVATE_DOMAIN}}:5432
```

### pgpool-2

```
PGPOOL_HOSTNAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_BACKENDS=${{pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-2.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-3.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-4.RAILWAY_PRIVATE_DOMAIN}}:5432
```

### haproxy

```
PGPOOL_BACKENDS=${{pgpool-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pgpool-2.RAILWAY_PRIVATE_DOMAIN}}:5432
```

---

## Bước 7: Deploy Services theo thứ tự

### 7.1. Deploy pg-1 (Primary) TRƯỚC TIÊN

```bash
# Vào Railway Dashboard → pg-1 → Deploy
# Hoặc dùng CLI:
railway up -s pg-1
```

**Chờ đến khi thấy log:**
```
✓ Database đã được khởi tạo thành công
✓ Đã bootstrap primary thành công
🚀 Khởi động PostgreSQL ở foreground...
database system is ready to accept connections
```

### 7.2. Deploy Standby Nodes (có thể song song)

```bash
railway up -s pg-2
railway up -s pg-3
railway up -s pg-4
```

**Kiểm tra logs để confirm các standby đã kết nối:**
```bash
railway logs -s pg-2 --tail 50
# Tìm dòng: "standby connected to primary"
```

### 7.3. Deploy Witness

```bash
railway up -s pg-witness
```

### 7.4. Deploy PgPool Instances

```bash
railway up -s pgpool-1
railway up -s pgpool-2
```

### 7.5. Deploy HAProxy (Cuối cùng)

```bash
railway up -s haproxy
```

---

## Bước 8: Verify Cluster

### 8.1. Kiểm tra Cluster Status

```bash
# Exec vào pg-1 và chạy repmgr cluster show
railway run -s pg-1 -- su - postgres -c "repmgr cluster show"
```

**Output mong đợi:**
```
 ID | Name                    | Role    | Status    | Upstream              | Location
----+-------------------------+---------+-----------+-----------------------+----------
 1  | pg-1.railway.internal   | primary | * running |                       | default
 2  | pg-2.railway.internal   | standby |   running | pg-1.railway.internal | default
 3  | pg-3.railway.internal   | standby |   running | pg-1.railway.internal | default
 4  | pg-4.railway.internal   | standby |   running | pg-1.railway.internal | default
 99 | pg-witness.railway...   | witness | * running | pg-1.railway.internal | default
```

### 8.2. Test Connection qua HAProxy

```bash
# Lấy public URL của HAProxy
railway domain -s haproxy

# Test connection (thay YOUR_DOMAIN bằng domain vừa lấy)
psql -h YOUR_DOMAIN.railway.app -p 5432 -U postgres -d postgres
# Nhập password: <SECRET_DB_PASSWORD>
```

### 8.3. Test Read/Write Splitting

```bash
# Kết nối và chạy query
psql -h YOUR_DOMAIN.railway.app -p 5432 -U postgres -d postgres -c "
  CREATE TABLE test_ha (id serial PRIMARY KEY, data text);
  INSERT INTO test_ha (data) VALUES ('Test from HAProxy');
  SELECT * FROM test_ha;
"
```

### 8.4. Kiểm tra Logs của tất cả services

```bash
# PostgreSQL
railway logs -s pg-1 --tail 50
railway logs -s pg-2 --tail 50

# PgPool
railway logs -s pgpool-1 --tail 50

# HAProxy
railway logs -s haproxy --tail 50
```

---

## Bước 9: Test Failover (Optional)

### 9.1. Simulate Primary Failure

```bash
# Stop pg-1
railway service stop pg-1
```

### 9.2. Verify Auto-Promotion

```bash
# Check cluster status (từ pg-2)
railway run -s pg-2 -- su - postgres -c "repmgr cluster show"

# Sẽ thấy pg-2 hoặc pg-3 đã được promote làm primary
```

### 9.3. Verify Client Connectivity

```bash
# Client vẫn kết nối được qua HAProxy
psql -h YOUR_DOMAIN.railway.app -p 5432 -U postgres -d postgres -c "SELECT 1"
```

### 9.4. Restart pg-1

```bash
# Start lại pg-1
railway service start pg-1

# pg-1 sẽ tự động rejoin cluster như standby
```

---

## Troubleshooting

### Lỗi: "password authentication failed"

**Nguyên nhân**: Biến PG_PASSWORD hoặc REP_PASSWORD không đúng

**Giải pháp**:
```bash
# Kiểm tra biến trong service
railway variables -s pg-1

# Set lại nếu cần
railway variables set PG_PASSWORD='${{SECRET_DB_PASSWORD}}' -s pg-1
railway variables set REP_PASSWORD='${{SECRET_REPMGR_PASSWORD}}' -s pg-1
```

### Lỗi: "could not connect to host"

**Nguyên nhân**: NODE_NAME không đúng hoặc service chưa start

**Giải pháp**:
```bash
# Kiểm tra NODE_NAME phải dùng Railway reference
railway variables -s pg-1 | grep NODE_NAME
# Phải thấy: NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}

# Kiểm tra service có running không
railway status -s pg-1
```

### Lỗi: "data directory not empty"

**Nguyên nhân**: Volume đã có data cũ

**Giải pháp**:
```bash
# Option 1: Xóa volume và redeploy (MẤT DỮ LIỆU!)
# Railway Dashboard → Service → Settings → Volumes → Delete

# Option 2: Giữ nguyên data và restart service
railway restart -s pg-1
```

---

## Monitoring & Maintenance

### Kiểm tra Health định kỳ

```bash
# Script check health tất cả services
for svc in pg-1 pg-2 pg-3 pg-4 pg-witness pgpool-1 pgpool-2 haproxy; do
  echo "=== $svc ==="
  railway logs -s $svc --tail 5
  echo ""
done
```

### Backup Database

```bash
# Backup từ primary node
railway run -s pg-1 -- su - postgres -c "
  pg_dump -U postgres -d postgres -F c -f /tmp/backup.dump
"

# Download backup (cần setup volume mount)
```

### Scale Up/Down

```bash
# Thêm node pg-5
railway service create pg-5
railway variables set NODE_ID=5 -s pg-5
railway variables set NODE_NAME='${{RAILWAY_PRIVATE_DOMAIN}}' -s pg-5
railway variables set PG_PASSWORD='${{SECRET_DB_PASSWORD}}' -s pg-5
railway variables set REP_PASSWORD='${{SECRET_REPMGR_PASSWORD}}' -s pg-5
railway variables set IS_WITNESS=false -s pg-5

# Update PgPool backends
railway variables set PG_BACKENDS='...,pg-5.railway.internal:5432' -s pgpool-1
railway variables set PG_BACKENDS='...,pg-5.railway.internal:5432' -s pgpool-2

# Deploy pg-5
railway up -s pg-5
```

---

## Kết luận

✅ Hệ thống PostgreSQL HA đã được deploy thành công trên Railway!

**Kiến trúc:**
```
Client
  ↓
HAProxy (Load Balancer)
  ↓
PgPool-1, PgPool-2 (Connection Pooling + Read/Write Splitting)
  ↓
PostgreSQL Cluster (pg-1 PRIMARY, pg-2/3/4 STANDBY, witness)
```

**Tính năng:**
- ✅ Auto-failover với repmgr
- ✅ Read/write splitting với PgPool
- ✅ Load balancing với HAProxy
- ✅ Transparent failover (client không thấy downtime)
- ✅ Data integrity (tắt archive, synchronous_commit=on)
- ✅ Secure với Railway secrets
- ✅ Scalable (dễ dàng thêm/bớt nodes)

**Support:**
- GitHub Issues: https://github.com/YOUR_USERNAME/railway-pg-ha/issues
- Railway Docs: https://docs.railway.app
