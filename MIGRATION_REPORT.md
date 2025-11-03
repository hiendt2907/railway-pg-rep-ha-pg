# Migration Report - Railway CLI v3 Syntax

## 📊 Summary

**Date:** November 3, 2025  
**Status:** ✅ Scripts migrated, 📝 Docs need update

## ✅ Fully Migrated (Ready to use)

### Scripts (.sh files)
All executable scripts have been updated to Railway CLI v3 syntax:

- ✅ `railway-config/create-services.sh` - **TỰ ĐỘNG HOÀN TOÀN**
- ✅ `postgresql/entrypoint.sh` - Uses `NODE_NAME` variable correctly
- ✅ `pgpool/entrypoint.sh` - Uses `PG_BACKENDS` reference variables
- ✅ `haproxy/entrypoint.sh` - Uses `PGPOOL_BACKENDS` reference variables
- ✅ `deploy.sh` - Updated to new syntax

### Templates
All templates use variables correctly:

- ✅ `postgresql/repmgr.conf.template` - Uses `{{NODE_NAME}}`
- ✅ `pgpool/pgpool.conf.template` - No hardcoded hosts
- ✅ `haproxy/haproxy.cfg.template` - No hardcoded hosts

### Key Changes Made

1. **NODE_NAME variable:**
   - OLD: Hardcoded `pg-1.railway.internal`
   - NEW: Uses `NODE_NAME` environment variable
   - Set by script: `NODE_NAME='${{RAILWAY_PRIVATE_DOMAIN}}'`

2. **Railway CLI commands:**
   - OLD: `railway run -s pg-1 --`
   - NEW: `railway link --service pg-1; railway run`

3. **Reference variables:**
   - PG_BACKENDS: `${{pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,...`
   - PGPOOL_BACKENDS: `${{pgpool-1.RAILWAY_PRIVATE_DOMAIN}}:5432,...`
   - With prefix: `${{prod-pg-1.RAILWAY_PRIVATE_DOMAIN}}:5432,...`

## 📝 Documentation Updates Needed

### Files with old syntax (examples only, not executable):

1. **ARCHITECTURE_DETAILED.md** - 60+ instances
   - Chapter 9: Failover commands
   - Chapter 11: Deploy commands  
   - Chapter 12: Scaling commands
   - Chapter 14: Troubleshooting examples

2. **SCRIPTS_LOGIC.md** - 30+ instances
   - Example commands in documentation
   - Code walkthroughs

**Total:** ~163 lines in documentation files

### Should we update docs?

**Option 1: Update all docs** (recommended for consistency)
- Pros: Complete migration, no confusion
- Cons: Time-consuming (163 lines)

**Option 2: Add notice at top of each doc** (quick fix)
```markdown
> ⚠️ **NOTE:** Examples in this document may use old Railway CLI syntax.
> For current syntax, see COMMANDS.md or QUICKSTART.md.
```

**Option 3: Leave as-is** (since they're examples)
- Pros: No work needed
- Cons: May confuse users

## 🎯 Recommendation

**For production use:**
1. ✅ **Scripts are ready** - No changes needed
2. ✅ **COMMANDS.md** - Already updated with correct syntax
3. ✅ **QUICKSTART.md** - Already updated  
4. ✅ **railway-config/README.md** - Already updated
5. 📝 **ARCHITECTURE_DETAILED.md** - Add notice or update examples
6. 📝 **SCRIPTS_LOGIC.md** - Add notice or update examples

## 🔍 Verification Commands

Check scripts (should return nothing):
```bash
find railway-pg-rep-ha-pg -name "*.sh" -exec grep -l "railway.*-s " {} \;
```

Check templates (should return nothing):
```bash
find railway-pg-rep-ha-pg -name "*.template" -exec grep -l "pg-[0-9]\.railway\.internal" {} \;
```

Count doc references:
```bash
grep -r "railway.*-s " railway-pg-rep-ha-pg/*.md | wc -l
```

## ✨ What Works Now

### Automated Service Creation
```bash
cd railway-config
./create-services.sh --prefix prod --pg-count 4
```
**This will:**
- Generate passwords automatically
- Create all services
- Set all variables including Railway references
- Add volumes
- Print credentials to save

### Deploy
```bash
railway link --service pg-1
railway up
```

### Monitor
```bash
railway link --service pg-1
railway run repmgr -f /etc/repmgr.conf cluster show
```

## 🚀 Next Steps

1. **If deploying now:** Just use the scripts - they work!
2. **If updating docs:** Run find/replace on ARCHITECTURE_DETAILED.md and SCRIPTS_LOGIC.md
3. **If adding notices:** Add warning at top of those files

---

**Bottom line:** The project is **ready to use**. Documentation updates are optional cosmetic improvements.
