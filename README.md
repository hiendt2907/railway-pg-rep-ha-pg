# PostgreSQL HA cho Railway (repmgr + pgpool + HAProxy)

## Mục tiêu
- Hệ thống PostgreSQL HA tương thích hoàn toàn với Railway
- Tự động deploy bằng Railway CLI
- Luồng trong suốt: Client -> HAProxy -> PgPool -> PostgreSQL backends
- Tách tải read/write tự động với PgPool
- Bảo mật với shared variables và Railway reference variables
- Chỉ cần 5 biến chính: NODE_ID, NODE_NAME, PG_PASSWORD, REP_PASSWORD, IS_WITNESS
- Logic chặt chẽ cho first init / restart cluster / cluster outage
- Tập trung bảo toàn dữ liệu: tắt WAL archive, khởi động an toàn

## Cấu trúc thư mục
```
railway-config/
  ├── create-services.sh      # Script tạo services & set variables (Railway CLI)
  └── VARIABLES.md            # Tài liệu về shared vars và references

postgresql/                   # Image Postgres với repmgr
  ├── Dockerfile
  ├── entrypoint.sh
  └── repmgr.conf.template

pgpool/                       # PgPool config + metadata sync
  ├── Dockerfile
  ├── entrypoint.sh
  └── pgpool.conf.template

haproxy/                      # HAProxy config + fencing logic
  ├── haproxy.cfg.template
  ├── Dockerfile
  └── entrypoint.sh

deploy.sh                     # Wrapper deploy với Railway CLI
```

## Hướng dẫn nhanh

### 1. Tạo services trên Railway
```bash
cd railway-config
chmod +x create-services.sh
./create-services.sh --pg-count 4 --pgpool-count 2
```

### 2. Set secrets trên Railway Dashboard
Vào mỗi service `pg-1`, `pg-2`, `pg-3`, `pg-4`, `witness` và set:
- `PG_PASSWORD` = mật khẩu Postgres (tạo secret)
- `REP_PASSWORD` = mật khẩu repmgr (tạo secret)

### 3. Push code lên Git và deploy
```bash
git add .
git commit -m "Initial PostgreSQL HA setup"
git push
./deploy.sh
```

### 4. Verify trên Railway Dashboard
Kiểm tra logs của từng service để confirm cluster đã hoạt động.

## Lưu ý quan trọng

### Railway Reference Variables
- Tất cả template sử dụng cú pháp `${{service.VARIABLE}}` và `${{RAILWAY_PRIVATE_DOMAIN}}`
- NODE_NAME tự động resolve thành FQDN (vd: pg-1.railway.internal)
- Kết nối giữa các services hoàn toàn trong suốt

### Logic bảo vệ dữ liệu
- Entrypoint scripts kiểm tra biến trước khi chạy
- Không xóa dữ liệu tự động, ưu tiên giữ nguyên data directory
- Sử dụng repmgr cho automatic failover
- Tắt archive_mode để tránh di chuyển dữ liệu ngoài ý muốn

### Yêu cầu
- Railway CLI đã cài đặt và authenticated
- Git repository đã kết nối với Railway project
- Railway có thể build từ Dockerfile (hoặc dùng image registry riêng)

## Các bước deploy theo thứ tự

1. **Deploy pg-1 trước** (primary node)
2. **Deploy pg-2, pg-3, pg-4** (standby nodes)
3. **Deploy witness** (witness node)
4. **Deploy pgpool-1, pgpool-2** (connection pooling)
5. **Deploy haproxy** (load balancer)

Sau mỗi bước, kiểm tra logs để confirm service khởi động thành công.

## Troubleshooting

### Kiểm tra logs
```bash
railway logs -s pg-1 --tail 100
railway logs -s pgpool-1 --tail 50
```

### Kiểm tra cluster status
```bash
railway run -s pg-1 -- su - postgres -c "repmgr cluster show"
```

### Test kết nối
```bash
railway run -s pg-2 -- psql -h pg-1.railway.internal -U repmgr -d repmgr -c "SELECT 1"
```
