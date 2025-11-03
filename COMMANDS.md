COMMANDS - Cheatsheet các lệnh hữu ích (Tiếng Việt)

Ngày tạo: 03 Nov 2025

Mục đích: Tập hợp tất cả lệnh Railway, PostgreSQL, repmgr, pgpool, haproxy và các thao tác debug/thử nghiệm thường dùng cho stack HA này.

---

1) Railway CLI - cơ bản

- Đăng nhập (nếu cần):
```
railway login
```

- Liệt kê services trong project hiện tại:
```
railway status
```

- Tạo service mới:
```
railway add --service pg-1
```

- Link vào service (chuyển context sang service để thao tác):
```
railway link --service pg-1
```

- Set variable cho service (sau khi đã link):
```
railway variables set NODE_ID=1
railway variables set NODE_NAME='${{RAILWAY_PRIVATE_DOMAIN}}'
railway variables set IS_WITNESS=false
```

- Hoặc set cho service cụ thể không cần link trước:
```
railway variables set NODE_ID=1 --service pg-1
```

- Xem/đọc variables của service:
```
railway variables
# Hoặc cho service cụ thể:
railway variables --service pg-1
```

- Thêm volume cho service (persistent storage):
```
railway link --service pg-1
railway volume add --name pg-1-data --mount-path /var/lib/postgresql/data
```

- List volumes:
```
railway volume list
```

- Xóa volume (CẢNH BÁO: xóa dữ liệu!):
```
railway volume remove <volume-id>
```

- Chạy lệnh trong service (tương tự docker exec):
```
railway link --service pg-1
railway run bash -c "hostname; echo hello"
```

- Xem logs của service:
```
railway link --service pg-1
railway logs --follow
# Hoặc giới hạn số dòng:
railway logs --limit 200
```

- Deploy service:
```
railway link --service pg-1
railway up
```

---

2) Git / Deploy

- Commit scaffold và push:
```
git add .
git commit -m "scaffold: Railway pg-ha stack"
git push origin main
```

- Cách deploy (gợi ý):
  - Kết nối repo với Railway Dashboard để Railway build images tự động
  - Hoặc build image locally / push to registry, sau đó cấu hình service để dùng image

---

3) Tạo services tự động bằng script helper

⭐ **SCRIPT TỰ ĐỘNG TẤT CẢ:**
- Tự động tạo shared secrets với passwords random
- Tự động set tất cả variables và references
- Tự động add volumes cho PostgreSQL nodes
- Chỉ cần chạy và deploy!

- Chạy script (mặc định: 4 pg nodes, 2 pgpool):
```
cd railway-config
./create-services.sh
```

- Custom số lượng nodes:
```
./create-services.sh --pg-count 6 --pgpool-count 3
```

- Sử dụng prefix (cho nhiều clusters trong cùng project):
```
./create-services.sh --prefix prod --pg-count 4 --pgpool-count 2
```

- Ví dụ tạo staging cluster:
```
./create-services.sh --prefix staging --pg-count 2 --pgpool-count 1
```

- Tự chọn passwords thay vì auto-generate:
```
./create-services.sh --prefix prod --db-password "mySecurePass123" --repmgr-password "anotherSecurePass456"
```

- Xem hướng dẫn đầy đủ:
```
./create-services.sh --help
```

📋 **SCRIPT SẼ TỰ ĐỘNG:**
- Tạo shared secrets: SECRET_DB_PASSWORD, SECRET_REPMGR_PASSWORD
- Set NODE_NAME='${{RAILWAY_PRIVATE_DOMAIN}}' cho mỗi PostgreSQL node
- Set PG_BACKENDS='${{pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,...' cho PgPool
- Set PGPOOL_BACKENDS='${{pgpool-1.RAILWAY_PRIVATE_DOMAIN}}:5432,...' cho HAProxy
- Tạo volumes cho tất cả PostgreSQL nodes
- In ra thông tin credentials để lưu lại

💡 **SAU KHI CHẠY SCRIPT:**
Script sẽ in ra đầy đủ:
- Passwords đã generate
- Shared secret names
- Lệnh deploy theo đúng thứ tự
- Connection info để kết nối cluster

---

4) Commands kiểm tra Postgres & repmgr (chạy bên trong container hoặc bằng `railway run`)

GHI CHÚ: Phải link vào service trước khi chạy railway run

- Kiểm tra hostname trong container:
```
railway link --service pg-1
railway run hostname
```

- Kiểm tra postgres sẵn sàng:
```
railway link --service pg-1
railway run pg_isready -h localhost -p 5432 -U postgres
```

- Test kết nối psql (dùng password env):
```
railway link --service pg-1
railway run bash -c 'PGPASSWORD="$PG_PASSWORD" psql -h localhost -U postgres -d postgres -c "SELECT 1"'
```

- Kiểm tra repmgr cluster:
```
railway link --service pg-1
railway run repmgr -f /etc/repmgr.conf cluster show
```

- Register node (ví dụ):
```
# Trên primary (hoặc node mới khi clone đã hoàn tất):
railway link --service pg-1
railway run repmgr -f /etc/repmgr.conf primary register

# Trên standby (sau clone):
railway link --service pg-2
railway run repmgr -f /etc/repmgr.conf standby register
```

- Clone standby từ primary (nếu dùng repmgr clone):
```
# Trên standby mới (container được chạy nhưng data dir trống):
railway link --service pg-2
railway run repmgr -h pg-1.railway.internal -U repmgr -d repmgr standby clone -F -v
```

- Force promote (khi cần):
```
railway link --service pg-2
railway run repmgr -f /etc/repmgr.conf standby promote
```

---

5) Lệnh thao tác dữ liệu / file trong container

- Xem file `repmgr.conf`:
```
railway link --service pg-1
railway run cat /etc/repmgr.conf
```

- Tail logs PostgreSQL:
```
railway link --service pg-1
railway run tail -n 200 /var/lib/postgresql/data/log/postgresql.log
```

- Kiểm tra cấu hình `pg_hba.conf`:
```
railway link --service pg-1
railway run cat /var/lib/postgresql/data/pg_hba.conf
```

---

6) PgPool - lệnh & kiểm tra

- Kiểm tra file config bên trong pgpool service:
```
railway link --service pgpool-1
railway run cat /etc/pgpool.conf
```

- Kiểm tra kết nối tới backends (từ trong pgpool container dùng nc hoặc psql):
```
railway link --service pgpool-1
railway run bash -c 'for h in ${PG_BACKENDS//,/ }; do echo $h; nc -z -v -w2 ${h%%:*} ${h##*:} || true; done'
```

- (Tuỳ cài đặt) Sử dụng `pcp` / `pgpool` admin tools nếu cài sẵn để attach/detach backend hoặc show status.

---

7) HAProxy - kiểm tra & fencing

- Kiểm tra config syntax:
```
railway link --service haproxy
railway run haproxy -c -f /etc/haproxy.cfg
```

- Tail HAProxy logs (tuỳ nơi lưu):
```
railway link --service haproxy
railway run tail -f /var/log/haproxy.log
```

- Kiểm tra kết nối TCP tới HAProxy:
```
nc -zv <haproxy-host> 5432
```

---

8) Debug khi gặp "password authentication failed"

- Kiểm tra biến môi trường password và độ dài
```
railway link --service pg-1
railway run bash -c 'echo ${#REPMGR_PASSWORD}; echo ${REPMGR_PASSWORD}'
```

- Test psql tới hostname FQDN:
```
railway link --service pg-1
railway run bash -c 'PGPASSWORD="$REP_PASSWORD" psql -h pg-1.railway.internal -U repmgr -d repmgr -c "SELECT 1"'
```

- Kiểm tra DNS / hostname mismatch: NODE_NAME phải là `${{RAILWAY_PRIVATE_DOMAIN}}` để repmgr connect đúng FQDN

- Kiểm tra port & reachability từ container khác:
```
railway link --service pg-2
railway run nc -zv pg-1.railway.internal 5432
```

---

9) Xử lý volumes / clean state (CẢNH BÁO: sẽ xóa dữ liệu!)

- List tất cả volumes:
```
railway link --service pg-1
railway volume list
```

- Xóa volume (clean bootstrap):
```
railway link --service pg-1
railway volume remove <volume-id>
# Sau đó redeploy service để tạo volume mới
railway up
```

- Trong Railway Dashboard:
  Vào Service → Settings → Volumes → Delete

- Nếu dùng Docker local:
```
docker volume ls
docker volume rm <volume>
```

---

10) Kiểm tra toàn vẹn cluster & thành công sau deploy

- Kiểm tra repmgr cluster show hiển thị tất cả nodes:
```
railway link --service pg-1
railway run repmgr -f /etc/repmgr.conf cluster show
```

- Logs nên có các dòng tương tự:
  - "repmgr user authentication test PASSED"
  - "new standby 'pg-2.railway.internal' (ID: 2) has connected"

- Kiểm tra ứng dụng (client) không thấy downtime khi failover:
  - Thử tạo kết nối read-heavy và write-heavy, sau đó simulate failover và kiểm tra requests không lỗi

---

11) Các lệnh tiện ích khác

- Kiểm tra port TCP từ host local:
```
nc -zv <service-host> 5432
```

- Kiểm tra bằng curl (nếu bạn triển khai health endpoints):
```
curl -sS http://<service-host>/health
```

---

Ghi chú bảo mật & best-practices
- Luôn lưu `PG_PASSWORD` và `REP_PASSWORD` dưới dạng secret trong Railway Dashboard.
- Không commit secrets vào Git.
- Trong production, bật logging an toàn và theo dõi health checks.
- Hãy test failover trong môi trường staging trước khi áp lên production.

---

Nếu bạn muốn, tôi có thể:
- Thêm mẫu GitHub Actions để build/push image và tự động deploy lên Railway.
- Viết script sync repmgr→pgpool để tự động cập nhật upstream khi failover.

