#!/usr/bin/env bash
# Quick start script - Khởi tạo git và hướng dẫn deploy

set -euo pipefail

echo "╔═══════════════════════════════════════════════════════════════╗"
echo "║   PostgreSQL HA for Railway - Quick Start                     ║"
echo "╚═══════════════════════════════════════════════════════════════╝"
echo ""

# Kiểm tra git
if [ ! -d .git ]; then
  echo "📦 Khởi tạo Git repository..."
  git init
  echo "✓ Git initialized"
else
  echo "✓ Git repository đã tồn tại"
fi

echo ""
echo "📋 BƯỚC TIẾP THEO:"
echo ""
echo "1️⃣  Commit code:"
echo "    git add ."
echo "    git commit -m 'Initial PostgreSQL HA setup for Railway'"
echo ""
echo "2️⃣  Tạo GitHub repo và push:"
echo "    # Option A: Dùng GitHub CLI"
echo "    gh repo create railway-pg-ha --public --source=. --remote=origin --push"
echo ""
echo "    # Option B: Thủ công"
echo "    # - Tạo repo trên GitHub: https://github.com/new"
echo "    # - Tên repo: railway-pg-ha"
echo "    git remote add origin https://github.com/YOUR_USERNAME/railway-pg-ha.git"
echo "    git branch -M main"
echo "    git push -u origin main"
echo ""
echo "3️⃣  Tạo Railway services:"
echo "    cd railway-config"
echo "    ./create-services.sh --pg-count 4 --pgpool-count 2"
echo ""
echo "4️⃣  Đọc hướng dẫn deploy đầy đủ:"
echo "    cat DEPLOY_GUIDE.md"
echo "    # Hoặc mở trong editor"
echo ""
echo "5️⃣  Deploy lên Railway:"
echo "    # Follow instructions trong DEPLOY_GUIDE.md"
echo ""
echo "═══════════════════════════════════════════════════════════════"
echo ""
echo "📚 TÀI LIỆU:"
echo "   README.md         - Tổng quan dự án"
echo "   ARCHITECTURE.md   - Kiến trúc chi tiết"
echo "   DEPLOY_GUIDE.md   - Hướng dẫn deploy"
echo "   PROGRESS.md       - Progress tracker"
echo ""
echo "🛠️  SCRIPTS:"
echo "   railway-config/create-services.sh  - Tạo Railway services"
echo "   deploy.sh                          - Deploy helper"
echo ""
echo "═══════════════════════════════════════════════════════════════"
echo ""
echo "🚀 Sẵn sàng deploy!"
echo ""
