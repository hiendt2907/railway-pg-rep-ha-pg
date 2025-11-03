# Kiến trúc PostgreSQL HA trên Railway

## Tổng quan

Hệ thống PostgreSQL High Availability được thiết kế để chạy trên Railway platform với các đặc điểm:

- ✅ **Trong suốt (Transparent)**: Client không thấy sự thay đổi khi failover
- ✅ **Tự động (Automatic)**: Failover tự động không cần can thiệp thủ công
- ✅ **An toàn (Safe)**: Bảo vệ dữ liệu, tắt archive, synchronous commit
- ✅ **Linh hoạt (Flexible)**: Dễ dàng scale up/down số lượng nodes
- ✅ **Railway-native**: Sử dụng Railway reference variables, FQDN, secrets

---

## Sơ đồ kiến trúc

```
┌─────────────────────────────────────────────────────────────────┐
│                         CLIENT APPLICATION                       │
│                  (psql, app, web service, etc.)                  │
└────────────────────────────┬────────────────────────────────────┘
                             │
                             ▼
┌─────────────────────────────────────────────────────────────────┐
│                          HAProxy (LB)                            │
│  • Load balancing giữa PgPool instances                         │
│  • Health check và fencing                                      │
│  • Public endpoint cho clients                                  │
└────────────────┬───────────────────────┬────────────────────────┘
                 │                       │
        ┌────────▼────────┐     ┌────────▼────────┐
        │   PgPool-1      │     │   PgPool-2      │
        │  • Connection   │     │  • Connection   │
        │    pooling      │     │    pooling      │
        │  • Read/Write   │     │  • Read/Write   │
        │    splitting    │     │    splitting    │
        │  • Backend mgmt │     │  • Backend mgmt │
        └────────┬────────┘     └────────┬────────┘
                 │                       │
                 └───────────┬───────────┘
                             │
        ┌────────────────────┼────────────────────┐
        │                    │                    │
┌───────▼────────┐  ┌────────▼────────┐  ┌───────▼────────┐
│   pg-1 (P)     │  │   pg-2 (S)      │  │   pg-3 (S)     │
│   PRIMARY      │◄─┤   STANDBY       │  │   STANDBY      │
│                │  │  replicates ────┼──┤  replicates    │
└───────┬────────┘  └────────┬────────┘  └───────┬────────┘
        │                    │                    │
        │           ┌────────▼────────┐  ┌───────▼────────┐
        │           │   pg-4 (S)      │  │  witness (W)   │
        │           │   STANDBY       │  │  WITNESS       │
        └───────────┤  replicates     │  │  (no data)     │
                    └─────────────────┘  └────────────────┘

Legend:
  (P) = Primary (read/write)
  (S) = Standby (read-only, replication)
  (W) = Witness (quorum, no data storage)
  ◄── = Replication stream
```

---

## Luồng dữ liệu (Data Flow)

### 1. Write Request (Ghi dữ liệu)

```
Client → HAProxy → PgPool → PRIMARY (pg-1)
                                ↓
                    Replicate to ALL standbys
                    (pg-2, pg-3, pg-4)
```

**Chi tiết:**
1. Client gửi `INSERT/UPDATE/DELETE` query
2. HAProxy route đến một PgPool instance (round-robin)
3. PgPool nhận diện query là WRITE → route đến PRIMARY
4. PRIMARY thực thi query và ghi WAL (Write-Ahead Log)
5. WAL được stream đến tất cả STANDBY nodes
6. STANDBY nodes apply WAL → data được replicate

### 2. Read Request (Đọc dữ liệu)

```
Client → HAProxy → PgPool → STANDBY (pg-2/3/4) hoặc PRIMARY
                              ↑
                    Load balanced read splitting
```

**Chi tiết:**
1. Client gửi `SELECT` query
2. HAProxy route đến một PgPool instance
3. PgPool nhận diện query là READ → load balance giữa:
   - PRIMARY (pg-1)
   - STANDBY (pg-2, pg-3, pg-4)
4. Query được thực thi trên node được chọn
5. Result trả về cho client

---

## Failover Flow (Luồng chuyển đổi dự phòng)

### Trường hợp: PRIMARY (pg-1) bị down

```
BEFORE FAILOVER:
pg-1 (PRIMARY) ✗ crashed
pg-2 (STANDBY) ✓ healthy
pg-3 (STANDBY) ✓ healthy
pg-4 (STANDBY) ✓ healthy
witness (WITNESS) ✓ healthy

FAILOVER PROCESS:
1. repmgr phát hiện pg-1 down (health check failed)
2. repmgr bầu chọn STANDBY mới làm PRIMARY
   → Giả sử pg-2 được chọn (dựa trên priority + timeline)
3. repmgr promote pg-2 thành PRIMARY
4. pg-3, pg-4 tự động follow pg-2 (new primary)
5. PgPool cập nhật metadata từ repmgr
6. HAProxy vẫn route bình thường (transparent)

AFTER FAILOVER:
pg-1 (DOWN) ✗ offline
pg-2 (PRIMARY) ✓ new primary
pg-3 (STANDBY) ✓ following pg-2
pg-4 (STANDBY) ✓ following pg-2
witness (WITNESS) ✓ healthy

CLIENT IMPACT:
• Thời gian failover: ~5-10 giây
• Client không cần reconnect (HAProxy/PgPool handle)
• Write queries pause briefly then resume
• Read queries không bị ảnh hưởng (still have pg-3, pg-4)
```

### Khi pg-1 quay lại online

```
1. pg-1 restart
2. repmgr phát hiện pg-1 không phải PRIMARY
3. pg-1 tự động rejoin cluster như STANDBY
4. pg-1 follow pg-2 (current primary)
5. pg-1 replicate data từ pg-2 để catch up

CLUSTER STATE:
pg-1 (STANDBY) ✓ following pg-2
pg-2 (PRIMARY) ✓ current primary
pg-3 (STANDBY) ✓ following pg-2
pg-4 (STANDBY) ✓ following pg-2
witness (WITNESS) ✓ healthy
```

---

## Components Chi tiết

### 1. PostgreSQL Nodes

**Vai trò:**
- PRIMARY: Xử lý tất cả WRITE requests, replicate đến STANDBY
- STANDBY: Nhận replication từ PRIMARY, xử lý READ requests
- WITNESS: Không lưu data, chỉ tham gia quorum voting

**Config quan trọng:**
```ini
# postgresql.conf
wal_level = replica              # Enable replication
max_wal_senders = 10             # Cho phép 10 standby connections
max_replication_slots = 10       # Replication slots
synchronous_commit = on          # Đảm bảo data integrity
archive_mode = off               # TẮT archive (bảo vệ data)
```

**repmgr config:**
```ini
# repmgr.conf
promote_command = 'repmgr standby promote'
follow_command = 'repmgr standby follow'
failover = automatic
```

### 2. PgPool (Connection Pooler)

**Vai trò:**
- Connection pooling: Giảm overhead tạo connections
- Load balancing: Phân tải READ queries
- Query routing: WRITE → PRIMARY, READ → STANDBY
- Health check: Monitor backends
- Metadata sync: Cập nhật từ repmgr khi failover

**Config quan trọng:**
```ini
# pgpool.conf
load_balance_mode = on           # Enable read/write splitting
backend_hostname0 = pg-1.railway.internal
backend_hostname1 = pg-2.railway.internal
backend_hostname2 = pg-3.railway.internal
backend_hostname3 = pg-4.railway.internal
```

### 3. HAProxy (Load Balancer)

**Vai trò:**
- Public endpoint cho clients
- Load balance giữa PgPool instances
- Health check PgPool backends
- Fencing: Cô lập PgPool instances khi down

**Config quan trọng:**
```
backend pgpool_backend
  option tcp-check
  balance roundrobin
  server pgpool1 pgpool-1.railway.internal:5432 check
  server pgpool2 pgpool-2.railway.internal:5432 check
```

### 4. Witness Node

**Vai trò:**
- Tham gia quorum voting khi failover
- KHÔNG lưu trữ data (tiết kiệm resources)
- Giúp tránh split-brain scenarios

**Khi nào cần Witness:**
- Số lượng data nodes chẵn (2, 4, 6...)
- Cần quorum để đảm bảo chỉ 1 PRIMARY tại một thời điểm

---

## Railway Integration

### Railway Reference Variables

**Tại sao dùng:**
- Railway internal network chỉ resolve FQDN
- Hostname động thay đổi theo môi trường
- Tránh hardcode hostname

**Ví dụ:**
```bash
# SAI ❌
NODE_NAME=pg-1                    # Không resolve
NODE_NAME=pg-1.railway.internal   # Hardcode

# ĐÚNG ✅
NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}
# Railway tự động inject: pg-1.railway.internal
```

### Cross-Service References

```bash
# Service pg-2 cần biết hostname của pg-1
PRIMARY_HOST=${{pg-1.RAILWAY_PRIVATE_DOMAIN}}
# Railway resolve: pg-1.railway.internal

# PgPool cần biết tất cả PG nodes
PG_BACKENDS=${{pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-2.RAILWAY_PRIVATE_DOMAIN}}:5432,...
```

### Shared Secrets

```bash
# Tạo shared variables (dùng chung cho tất cả services)
SECRET_DB_PASSWORD=<strong-password>
SECRET_REPMGR_PASSWORD=<strong-password>

# Services reference
PG_PASSWORD=${{SECRET_DB_PASSWORD}}
REP_PASSWORD=${{SECRET_REPMGR_PASSWORD}}
```

---

## Security

### 1. Authentication

```
• postgres user: PG_PASSWORD (từ Railway secret)
• repmgr user: REP_PASSWORD (từ Railway secret)
• pg_hba.conf: md5 authentication cho replication
```

### 2. Network Isolation

```
• Railway private network: Chỉ services trong cùng project
• Public endpoint: Chỉ HAProxy (có thể add IP whitelist)
• Internal services: Không expose ra public
```

### 3. Data Protection

```
• synchronous_commit = on: Đảm bảo data không mất
• archive_mode = off: Không archive ra ngoài
• Replication slots: Ngăn WAL bị xóa sớm
```

---

## Performance Tuning

### 1. Connection Pooling

```
PgPool pool size:
• num_init_children = 32 (số process pool)
• max_pool = 4 (connections per child)
• Total = 32 × 4 = 128 concurrent connections
```

### 2. Read Scaling

```
4 data nodes (1 PRIMARY + 3 STANDBY)
→ Read capacity: 4x của single node
→ Write capacity: Không tăng (chỉ 1 PRIMARY)
```

### 3. Replication Lag

```
• synchronous_standby_names = 'ANY 1 (*)'
  → Ít nhất 1 STANDBY phải confirm trước khi commit
  → Trade-off: Latency cao hơn, nhưng data safe hơn

• Hoặc dùng async replication:
  → synchronous_commit = off
  → Latency thấp, nhưng risk mất data
```

---

## Monitoring

### Health Checks

```bash
# Cluster status
railway run -s pg-1 -- repmgr cluster show

# Replication lag
railway run -s pg-1 -- psql -U postgres -c "
  SELECT client_addr, state, sync_state, 
         pg_wal_lsn_diff(pg_current_wal_lsn(), sent_lsn) AS lag_bytes
  FROM pg_stat_replication;
"

# PgPool status
railway run -s pgpool-1 -- pcp_node_info

# HAProxy stats (nếu enable stats endpoint)
curl http://haproxy.railway.app/stats
```

### Logs

```bash
# PostgreSQL logs
railway logs -s pg-1 --tail 100

# PgPool logs
railway logs -s pgpool-1 --tail 100

# HAProxy logs
railway logs -s haproxy --tail 100
```

---

## Best Practices

### 1. Deployment Order

```
1. pg-1 (PRIMARY) FIRST
2. pg-2, pg-3, pg-4 (STANDBYS)
3. witness
4. pgpool-1, pgpool-2
5. haproxy LAST
```

### 2. Volume Management

```
• KHÔNG xóa volume khi có data
• Backup trước khi delete
• Sử dụng Railway volume snapshots
```

### 3. Failover Testing

```
• Test failover định kỳ (monthly)
• Verify auto-rejoin khi PRIMARY quay lại
• Monitor replication lag
```

### 4. Capacity Planning

```
Số STANDBY nodes:
• Ít nhất 2 STANDBY (cho HA)
• Thêm STANDBY để scale read capacity
• Witness nếu số data nodes chẵn
```

---

## Limitations & Trade-offs

### 1. Write Scalability

```
❌ Không scale write capacity (chỉ 1 PRIMARY)
✅ Scale read capacity (nhiều STANDBY)
→ Giải pháp: Sharding hoặc Citus (nếu cần write scaling)
```

### 2. Failover Time

```
• Typical: 5-10 giây
• Có thể lâu hơn nếu:
  - Replication lag lớn
  - Network latency cao
  - Health check timeout dài
```

### 3. Replication Lag

```
• Synchronous replication: Lag thấp nhưng latency cao
• Asynchronous replication: Lag cao hơn nhưng latency thấp
→ Trade-off: Consistency vs Performance
```

---

## Tóm tắt

✅ **Ưu điểm:**
- Failover tự động, trong suốt với client
- Read scaling với multiple STANDBY
- Bảo vệ dữ liệu tốt (synchronous commit)
- Railway-native (dễ deploy và manage)

⚠️ **Lưu ý:**
- Không scale write capacity
- Cần monitor replication lag
- Failover có downtime ngắn (~5-10s)

🎯 **Use cases phù hợp:**
- Web applications với read-heavy workload
- SaaS platforms cần HA
- Applications không thể chịu downtime
- Cần automatic failover

🚫 **Không phù hợp:**
- Write-heavy workloads (cần sharding)
- Real-time systems (không chịu được 5-10s downtime)
- Single-node PostgreSQL đủ (overkill)
