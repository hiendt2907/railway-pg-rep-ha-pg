# Quick Start Guide - PostgreSQL HA trên Railway

## Tổng quan

Dự án này cung cấp PostgreSQL High Availability cluster hoàn chỉnh, tối ưu cho Railway platform với:

- ✅ **Auto-failover**: Tự động chuyển đổi khi primary fail (repmgr)
- ✅ **Load balancing**: Phân tải read/write qua HAProxy + PgPool
- ✅ **Transparent failover**: Client không cần reconnect
- ✅ **Multi-cluster**: Hỗ trợ nhiều clusters trong cùng Railway project (prod, staging, dev)
- ✅ **Railway-native**: Sử dụng reference variables và private network

## Kiến trúc

```
Client
  ↓
HAProxy (load balancer + fencing)
  ↓
PgPool (connection pooling + read/write splitting)
  ↓
PostgreSQL Cluster (4 data nodes + 1 witness)
```

## Cài đặt nhanh (2 bước!)

### Bước 1: Tạo Railway services (TỰ ĐỘNG TẤT CẢ)

```bash
cd railway-config

# Tạo cluster mặc định (4 pg nodes, 2 pgpool)
./create-services.sh

# HOẶC tạo với prefix (khuyến nghị cho production)
./create-services.sh --prefix prod --pg-count 4 --pgpool-count 2

# HOẶC tạo staging cluster
./create-services.sh --prefix staging --pg-count 2 --pgpool-count 1
```

**Script sẽ TỰ ĐỘNG:**
- ✅ Generate passwords ngẫu nhiên an toàn
- ✅ Tạo shared secrets trong Railway
- ✅ Tạo tất cả services (pg-*, witness, pgpool-*, haproxy)
- ✅ Set tất cả variables và Railway references
- ✅ Add volumes cho PostgreSQL nodes
- ✅ In ra credentials để bạn lưu lại

**Không cần làm gì thêm về variables/secrets!**

### Bước 2: Deploy theo thứ tự (script đã in ra đầy đủ)

```bash
# 1. Primary trước
railway link --service pg-1 && railway up

# 2. Standbys (parallel)
railway link --service pg-2 && railway up &
railway link --service pg-3 && railway up &
railway link --service pg-4 && railway up &
wait

# 3. Witness
railway link --service witness && railway up

# 4. PgPools
railway link --service pgpool-1 && railway up &
railway link --service pgpool-2 && railway up &
wait

# 5. HAProxy
railway link --service haproxy && railway up
```

## Kiểm tra cluster

```bash
# Xem cluster status
railway link --service pg-1
railway run repmgr -f /etc/repmgr.conf cluster show

# Kết nối từ client
railway link --service haproxy
railway variables get RAILWAY_PRIVATE_DOMAIN

# Sử dụng FQDN để connect
psql -h <haproxy-fqdn> -U postgres -d postgres
```

## Sử dụng nâng cao

### Nhiều clusters trong cùng project

```bash
# Production cluster
./create-services.sh --prefix prod --pg-count 4 --pgpool-count 2

# Staging cluster
./create-services.sh --prefix staging --pg-count 2 --pgpool-count 1

# Development cluster
./create-services.sh --prefix dev --pg-count 2 --pgpool-count 1
```

Kết quả:
- **prod**: `prod-pg-1..4`, `prod-witness`, `prod-pgpool-1..2`, `prod-haproxy`
- **staging**: `staging-pg-1..2`, `staging-witness`, `staging-pgpool-1`, `staging-haproxy`
- **dev**: `dev-pg-1..2`, `dev-witness`, `dev-pgpool-1`, `dev-haproxy`

### Custom số lượng nodes

```bash
# 6 PostgreSQL nodes, 3 PgPool instances
./create-services.sh --pg-count 6 --pgpool-count 3

# Với prefix
./create-services.sh --prefix prod --pg-count 6 --pgpool-count 3
```

### Scale cluster

**Thêm PostgreSQL node:**
```bash
# Tạo service mới
railway add --service pg-5  # hoặc prod-pg-5
railway link --service pg-5
railway variables set NODE_ID="5"
railway variables set NODE_NAME='${{RAILWAY_PRIVATE_DOMAIN}}'
railway variables set PG_PASSWORD='${{SECRET_DB_PASSWORD}}'
railway variables set REP_PASSWORD='${{SECRET_REPMGR_PASSWORD}}'
railway variables set IS_WITNESS="false"
railway volume add --name pg-5-pgdata --mount-path /var/lib/postgresql/data

# Deploy - sẽ tự động clone từ primary
railway up

# Update PgPool backends để include pg-5
railway link --service pgpool-1
railway variables set PG_BACKENDS='${{pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,...,${{pg-5.RAILWAY_PRIVATE_DOMAIN}}:5432'
```

## Tài liệu chi tiết

- **`railway-config/README.md`** - Hướng dẫn sử dụng scripts
- **`COMMANDS.md`** - Cheatsheet các lệnh hữu ích
- **`ARCHITECTURE_DETAILED.md`** - Kiến trúc chi tiết (18 chương)
- **`SCRIPTS_LOGIC.md`** - Chi tiết logic scripts

## Troubleshooting

### Cluster không start
```bash
# Xem logs
railway link --service pg-1
railway logs --follow

# Check variables
railway variables
```

### Password authentication failed
```bash
# Kiểm tra secrets
railway link --service pg-1
railway run bash -c 'echo ${#REP_PASSWORD}; echo ${REP_PASSWORD}'

# Test connection
railway run bash -c 'PGPASSWORD="$REP_PASSWORD" psql -h pg-1.railway.internal -U repmgr -d repmgr -c "SELECT 1"'
```

### Repmgr cluster show không thấy nodes
```bash
# Kiểm tra NODE_NAME
railway link --service pg-1
railway run bash -c 'echo $NODE_NAME'

# Phải là FQDN: pg-1.railway.internal
# Nếu sai, set lại:
railway variables set NODE_NAME='${{RAILWAY_PRIVATE_DOMAIN}}'
```

### Clean state (xóa dữ liệu và bắt đầu lại)
```bash
railway link --service pg-1
railway volume list
railway volume remove <volume-id>
railway up
```

## Railway Reference Variables

Script tự động sử dụng Railway reference variables đúng cách:

| Variable | Example (no prefix) | Example (prefix=prod) |
|----------|---------------------|----------------------|
| NODE_NAME | `${{RAILWAY_PRIVATE_DOMAIN}}` | `${{RAILWAY_PRIVATE_DOMAIN}}` |
| PG_BACKENDS | `${{pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,...` | `${{prod-pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,...` |
| PGPOOL_BACKENDS | `${{pgpool-1.RAILWAY_PRIVATE_DOMAIN}}:5432,...` | `${{prod-pgpool-1.RAILWAY_PRIVATE_DOMAIN}}:5432,...` |

Railway tự động resolve thành FQDN thực tế khi runtime.

## Best Practices

1. ✅ **Luôn dùng prefix cho production**: `--prefix prod`
2. ✅ **Sử dụng shared secrets**: Không hardcode passwords
3. ✅ **Deploy theo thứ tự**: Primary → Standbys → Witness → PgPool → HAProxy
4. ✅ **Test failover trong staging trước**: Đảm bảo cluster hoạt động đúng
5. ✅ **Monitor logs**: Sử dụng `railway logs --follow`
6. ✅ **Backup định kỳ**: Sử dụng `pg_dump` hoặc PITR

## Liên hệ & Hỗ trợ

Nếu gặp vấn đề, tham khảo:
- `ARCHITECTURE_DETAILED.md` Chapter 14: Troubleshooting
- `COMMANDS.md`: Các lệnh debug hữu ích
- Railway Discord: https://discord.gg/railway

---

**Chúc bạn thành công! 🚀**
