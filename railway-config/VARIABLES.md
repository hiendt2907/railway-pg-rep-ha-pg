# Hướng dẫn biến môi trường Railway cho PostgreSQL HA

## Các biến chính (mỗi service)

### NODE_ID
- **Mô tả**: ID số nguyên của node (1, 2, 3, 4...)
- **Ví dụ**: `NODE_ID=1`
- **Bắt buộc**: Có
- **Lưu ý**: Node với NODE_ID=1 sẽ được bootstrap làm primary

### NODE_NAME
- **Mô tả**: Hostname của node dùng cho repmgr
- **Giá trị**: `${{RAILWAY_PRIVATE_DOMAIN}}`
- **Bắt buộc**: Có
- **Lưu ý**: PHẢI dùng Railway reference để tự động resolve FQDN (vd: pg-1.railway.internal)

### PG_PASSWORD
- **Mô tả**: Mật khẩu của user postgres (superuser)
- **Giá trị**: Tạo secret trên Railway Dashboard
- **Bắt buộc**: Có
- **Lưu ý**: Dùng password mạnh, tối thiểu 16 ký tự

### REP_PASSWORD
- **Mô tả**: Mật khẩu của user repmgr (replication user)
- **Giá trị**: Tạo secret trên Railway Dashboard
- **Bắt buộc**: Có
- **Lưu ý**: Dùng password mạnh, khác với PG_PASSWORD

### IS_WITNESS
- **Mô tả**: Node này có phải witness không
- **Giá trị**: `true` hoặc `false`
- **Bắt buộc**: Có
- **Lưu ý**: Chỉ set `true` cho witness node, các node khác set `false`

## Ví dụ cấu hình

### Service: pg-1 (Primary Node)
```bash
NODE_ID=1
NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_PASSWORD=${{SECRET_DB_PASSWORD}}
REP_PASSWORD=${{SECRET_REPMGR_PASSWORD}}
IS_WITNESS=false
```

### Service: pg-2, pg-3, pg-4 (Standby Nodes)
```bash
# pg-2
NODE_ID=2
NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_PASSWORD=${{SECRET_DB_PASSWORD}}
REP_PASSWORD=${{SECRET_REPMGR_PASSWORD}}
IS_WITNESS=false

# pg-3
NODE_ID=3
NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_PASSWORD=${{SECRET_DB_PASSWORD}}
REP_PASSWORD=${{SECRET_REPMGR_PASSWORD}}
IS_WITNESS=false

# pg-4
NODE_ID=4
NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_PASSWORD=${{SECRET_DB_PASSWORD}}
REP_PASSWORD=${{SECRET_REPMGR_PASSWORD}}
IS_WITNESS=false
```

### Service: witness (Witness Node)
```bash
NODE_ID=99
NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_PASSWORD=${{SECRET_DB_PASSWORD}}
REP_PASSWORD=${{SECRET_REPMGR_PASSWORD}}
IS_WITNESS=true
```

### Service: pgpool-1, pgpool-2
```bash
# pgpool-1
PGPOOL_HOSTNAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_BACKENDS=${{pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-2.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-3.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-4.RAILWAY_PRIVATE_DOMAIN}}:5432

# pgpool-2
PGPOOL_HOSTNAME=${{RAILWAY_PRIVATE_DOMAIN}}
PG_BACKENDS=${{pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-2.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-3.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pg-4.RAILWAY_PRIVATE_DOMAIN}}:5432
```

### Service: haproxy
```bash
PGPOOL_BACKENDS=${{pgpool-1.RAILWAY_PRIVATE_DOMAIN}}:5432,${{pgpool-2.RAILWAY_PRIVATE_DOMAIN}}:5432
```

## Railway Reference Variables - Giải thích

### `${{RAILWAY_PRIVATE_DOMAIN}}`
- Railway tự động inject biến này vào mỗi service
- Giá trị = hostname FQDN của service (vd: `pg-1.railway.internal`)
- Dùng để service tự biết hostname của chính nó

### `${{service-name.VARIABLE_NAME}}`
- Truy cập biến của service khác
- Ví dụ: `${{pg-1.RAILWAY_PRIVATE_DOMAIN}}` = hostname của service pg-1
- Railway tự động resolve giá trị khi deploy

## Tạo Secrets trên Railway

1. Vào Railway Dashboard
2. Chọn Project
3. Vào tab "Variables"
4. Click "New Variable" hoặc "New Shared Variable"
5. Tạo 2 secrets:
   - `SECRET_DB_PASSWORD` (dùng chung cho tất cả services)
   - `SECRET_REPMGR_PASSWORD` (dùng chung cho tất cả services)

## Lưu ý quan trọng

### ✅ ĐÚNG
```bash
NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}}  # Railway tự động resolve
```

### ❌ SAI
```bash
NODE_NAME=pg-1                          # Không resolve được trong Railway
NODE_NAME=pg-1.railway.internal         # Hardcode, không linh hoạt
```

### Tại sao phải dùng Railway Reference?
- Railway internal network chỉ resolve FQDN (vd: `pg-1.railway.internal`)
- Tên ngắn như `pg-1` sẽ KHÔNG resolve được
- `${{RAILWAY_PRIVATE_DOMAIN}}` tự động adapt theo môi trường (staging, production)
- Tránh hardcode hostname, dễ scale và di chuyển

## Checklist khi set variables

- [ ] Tạo 2 shared secrets: SECRET_DB_PASSWORD, SECRET_REPMGR_PASSWORD
- [ ] Set NODE_ID khác nhau cho mỗi node (1, 2, 3, 4, 99)
- [ ] Set NODE_NAME=${{RAILWAY_PRIVATE_DOMAIN}} cho TẤT CẢ nodes
- [ ] Set IS_WITNESS=true cho witness node
- [ ] Set IS_WITNESS=false cho các pg nodes
- [ ] Set PG_BACKENDS cho pgpool services (dùng references)
- [ ] Set PGPOOL_BACKENDS cho haproxy service (dùng references)
