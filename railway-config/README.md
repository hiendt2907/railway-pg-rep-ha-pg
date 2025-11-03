# Railway PostgreSQL HA Configuration# Railway Configuration Scripts



Fully flexible scripts để deploy PostgreSQL HA cluster với prefix và parameters tùy chỉnh.## create-services.sh



## ✅ Scripts Đã Hoàn ThànhScript **TỰ ĐỘNG HOÀN TOÀN** - Chỉ cần chạy và deploy!



### `create-services.sh` - FLEXIBLE VERSION### ⭐ Tính năng



```bashScript này TỰ ĐỘNG:

./create-services.sh [--prefix <name>] [--pg-count <n>] [--pgpool-count <n>]- ✅ Generate passwords ngẫu nhiên an toàn

- ✅ Tạo shared secrets trong Railway

Examples:- ✅ Tạo tất cả services (PostgreSQL, witness, PgPool, HAProxy)

  ./create-services.sh                              # 4 PG, 2 PgPool, no prefix- ✅ Set tất cả variables và Railway references

  ./create-services.sh --prefix stg --pg-count 3    # Staging: 3 PG nodes- ✅ Add volumes cho PostgreSQL nodes

  ./create-services.sh --prefix prod --pg-count 4   # Production: 4 PG nodes- ✅ In ra credentials để lưu lại

```

**Bạn KHÔNG cần làm gì thủ công về variables/secrets!**

**Features:**

- ✅ Flexible prefix support (stg, prod, dev, etc.)### Cách sử dụng

- ✅ Configurable PG node count (1-10)

- ✅ Configurable PgPool node count (1-5)```bash

- ✅ Auto-generates passwords from credentials file# Cluster mặc định (4 pg, 2 pgpool)

- ✅ Creates all services với stdin pipe (bypass interactive)./create-services.sh

- ✅ Sets all variables dynamically

- ✅ Adds volumes automatically# Custom nodes

- ✅ Clean progress output./create-services.sh --pg-count 6 --pgpool-count 3



## 📋 Usage# Với prefix (production)

./create-services.sh --prefix prod --pg-count 4

```bash

cd railway-config# Staging cluster

./create-services.sh --prefix staging --pg-count 2 --pgpool-count 1

# 1. Generate credentials (sử dụng script từ pg-repmgr-ha-postgresql)

cp /root/pg-repmgr-ha-postgresql/railway-config/setup-variables.sh .# Tự chọn passwords

./setup-variables.sh./create-services.sh --prefix prod \

  --db-password "myPass123" \

# 2. Create services  --repmgr-password "repmgrPass456"

./create-services.sh --prefix stg --pg-count 3```

```

### Output

---

Script sẽ hiển thị:

Xem `./create-services.sh --help` để biết thêm chi tiết.

1. **Progress:**
   ```
   🔐 Creating shared secrets...
   ✓ Shared secrets created
   
   📦 Creating PostgreSQL nodes...
     ✓ pg-1
     ✓ pg-2
     ...
   ```

2. **Credentials (LƯU LẠI AN TOÀN!):**
   - PostgreSQL superuser password
   - Repmgr user password
   - Shared secret names
   
3. **Deploy instructions:**
   - Lệnh deploy từng service theo đúng thứ tự
   - Lệnh verify cluster
   - Connection info

### Sau khi chạy script

#### 1. Lưu lại credentials

Script in ra passwords - LƯU VÀO:
- Password manager (1Password, Bitwarden, LastPass)
- Vault (HashiCorp Vault, AWS Secrets Manager)
- **KHÔNG commit vào Git!**

#### 2. Deploy theo thứ tự

```bash
# 1. Primary
railway link --service pg-1  # hoặc prod-pg-1
railway up

# 2. Standbys (parallel)
railway link --service pg-2 && railway up &
railway link --service pg-3 && railway up &
railway link --service pg-4 && railway up &
wait

# 3. Witness
railway link --service witness
railway up

# 4. PgPools
railway link --service pgpool-1 && railway up &
railway link --service pgpool-2 && railway up &
wait

# 5. HAProxy
railway link --service haproxy
railway up
```

#### 3. Verify cluster

```bash
railway link --service pg-1
railway run repmgr -f /etc/repmgr.conf cluster show
```

Kết quả mong đợi:
```
 ID | Name                  | Role    | Status    | Upstream
----+-----------------------+---------+-----------+---------
 1  | pg-1.railway.internal | primary | * running |
 2  | pg-2.railway.internal | standby |   running | pg-1
 3  | pg-3.railway.internal | standby |   running | pg-1
 4  | pg-4.railway.internal | standby |   running | pg-1
 99 | witness.railway.internal | witness | * running | pg-1
```

### Railway Reference Variables

Script tự động set (KHÔNG CẦN LÀM THỦ CÔNG):

**NODE_NAME:**
```bash
NODE_NAME='${{RAILWAY_PRIVATE_DOMAIN}}'
```
Railway auto-resolve: `pg-1.railway.internal`, `prod-pg-1.railway.internal`, etc.

**PG_BACKENDS (PgPool):**
```bash
# No prefix:
PG_BACKENDS='${{pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-2.RAILWAY_PRIVATE_DOMAIN}}:5432,...'

# With prefix "prod":
PG_BACKENDS='${{prod-pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{prod-pg-2.RAILWAY_PRIVATE_DOMAIN}}:5432,...'
```

**PGPOOL_BACKENDS (HAProxy):**
```bash
# No prefix:
PGPOOL_BACKENDS='${{pgpool-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pgpool-2.RAILWAY_PRIVATE_DOMAIN}}:5432'

# With prefix "prod":
PGPOOL_BACKENDS='${{prod-pgpool-1.RAILWAY_PRIVATE_DOMAIN}}:5432,...'
```

**Passwords (tất cả services):**
```bash
# Script tự động set cho PostgreSQL nodes và witness:
PG_PASSWORD='${{SECRET_DB_PASSWORD}}'        # hoặc SECRET_PROD_DB_PASSWORD
REP_PASSWORD='${{SECRET_REPMGR_PASSWORD}}'   # hoặc SECRET_PROD_REPMGR_PASSWORD

# Script tự động set cho PgPool nodes:
REP_PASSWORD='${{SECRET_REPMGR_PASSWORD}}'
```

### Ví dụ: Nhiều clusters

```bash
# Production (4 nodes)
./create-services.sh --prefix prod --pg-count 4 --pgpool-count 2

# Staging (2 nodes, tiết kiệm chi phí)
./create-services.sh --prefix staging --pg-count 2 --pgpool-count 1

# Development (2 nodes)
./create-services.sh --prefix dev --pg-count 2 --pgpool-count 1
```

Kết quả trong cùng Railway project:
- **prod**: `prod-pg-1..4`, `prod-witness`, `prod-pgpool-1..2`, `prod-haproxy`
- **staging**: `staging-pg-1..2`, `staging-witness`, `staging-pgpool-1`, `staging-haproxy`
- **dev**: `dev-pg-1..2`, `dev-witness`, `dev-pgpool-1`, `dev-haproxy`

Mỗi cluster độc lập, có shared secrets riêng:
- Production: `SECRET_PROD_DB_PASSWORD`, `SECRET_PROD_REPMGR_PASSWORD`
- Staging: `SECRET_STAGING_DB_PASSWORD`, `SECRET_STAGING_REPMGR_PASSWORD`
- Dev: `SECRET_DEV_DB_PASSWORD`, `SECRET_DEV_REPMGR_PASSWORD`

### Troubleshooting

**Lỗi: "railway: command not found"**
```bash
npm install -g @railway/cli
# hoặc
curl -fsSL https://railway.app/install.sh | sh
```

**Lỗi: "Not logged in"**
```bash
railway login
```

**Lỗi: "No project selected"**
```bash
railway link
# Chọn project
```

**Lỗi: "Service already exists"**
- Service đã tồn tại
- Xóa service cũ hoặc dùng prefix khác

**Kiểm tra shared secrets đã tạo:**
```bash
railway variables --shared
```

**Kiểm tra variables của service:**
```bash
railway link --service pg-1
railway variables
```

## VARIABLES.md

Tài liệu chi tiết về các biến môi trường.

**LƯU Ý: Script `create-services.sh` đã TỰ ĐỘNG set tất cả variables!**

Bạn chỉ cần tham khảo `VARIABLES.md` nếu muốn hiểu cách hoạt động hoặc cần troubleshoot.
