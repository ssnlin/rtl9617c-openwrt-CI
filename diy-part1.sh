#!/bin/bash
# ================================================================
# diy-part1.sh —— 拉取可选 LuCI 插件到 package/custom
# 运行目录：上游源码根目录；时机：feeds install 之后、加载 .config / defconfig 之前
#
# 由 workflow 的 plugins 输入注入 DIY_PLUGINS：
#   none   —— 不拉任何插件（默认，最安全）
#   common —— passwall / smartdns / mosdns / taskplan / nikki / fluent
#   all    —— 下表全部插件
#   也可直接填空格分隔的包名，例如 "luci-app-tailscale luci-app-openclash"
#
# ⚠ 拉进 package/custom 只是让包可被索引；还需要把
#   CONFIG_PACKAGE_<包名>=y 写进 configs/common.config 才会真正编译。
# ⚠ 源码树/feeds 已有同名包时会跳过，避免 package index 出现重复包。
# ================================================================

set -u

MODE="${DIY_PLUGINS:-none}"
PKG_DIR="package/custom"
echo "=========================================="
echo "拉取可选插件 (diy-part1.sh): ${MODE}"
echo "=========================================="

clone() {
  local url="$1" dir="$2" br="$3"
  if [ -n "$br" ]; then
    git clone --depth 1 -b "$br" "$url" "$dir" >/dev/null 2>&1
  else
    git clone --depth 1 "$url" "$dir" >/dev/null 2>&1
  fi
}

# ---- 主题兜底（与 plugins 模式无关，始终执行）----
# Argon 主题原本来自第三方 kenzok8 feed；lyq1996 上游 2026-12-08 起删除了该 feed，
# luci-theme-argon 包消失，固件就没有可用主题。这里检测：
#   - 源码树/feeds 里有 Argon（ImmortalWrt 源自带）→ 保持 Argon，不动
#   - 没有 Argon（lyq1996 源）→ 默认拉入 Fluent 主题
# Fluent 的设置页 fluent-config 内置在主包内（view/fluent-config.js + /etc/config/fluent），
# 不需要单独包；默认主题切换由 diy-part2.sh 的 uci-defaults 负责。
mkdir -p "$PKG_DIR"
has_argon=0
if find feeds package -maxdepth 6 -type d -name "luci-theme-argon" 2>/dev/null | grep -q .; then
  has_argon=1
fi

if [ "$has_argon" -eq 0 ]; then
  if find package -maxdepth 6 -type d -name "luci-theme-fluent" 2>/dev/null | grep -q .; then
    echo "跳过 luci-theme-fluent：源码树已存在同名包"
  else
    tmp="$(mktemp -d)/fluent"
    if clone "https://github.com/LazuliKao/luci-theme-fluent" "$tmp" "package" \
       && [ -f "$tmp/luci-theme-fluent/Makefile" ]; then
      cp -r "$tmp/luci-theme-fluent" "$PKG_DIR/luci-theme-fluent"
      echo "✅ 无 Argon，已注入默认主题 luci-theme-fluent（含 fluent-config）-> $PKG_DIR/luci-theme-fluent"
    else
      echo "::warning::luci-theme-fluent 拉取失败，固件可能没有可用主题"
    fi
  fi
else
  echo "检测到上游 Argon 主题，保持 Argon 为默认"
fi

if [ "$MODE" = "none" ] || [ -z "$MODE" ]; then
  echo "未启用可选插件（主题兜底已处理）"
  exit 0
fi

# name|repo|branch|subdir(可空)
PLUGINS="
luci-app-passwall|https://github.com/Openwrt-Passwall/openwrt-passwall|main|luci-app-passwall
luci-app-openclash|https://github.com/vernesong/OpenClash|master|luci-app-openclash
luci-app-mosdns|https://github.com/sbwml/luci-app-mosdns|v5|luci-app-mosdns
luci-app-smartdns|https://github.com/pymumu/luci-app-smartdns|master|
luci-app-tailscale|https://github.com/asvow/luci-app-tailscale|main|
luci-app-openlist2|https://github.com/sbwml/luci-app-openlist2|main|luci-app-openlist2
luci-app-lucky|https://github.com/sirpdboy/luci-app-lucky|main|luci-app-lucky
luci-app-owq-wol|https://github.com/isalikai/luci-app-owq-wol|main|
luci-app-watchdog|https://github.com/sirpdboy/luci-app-watchdog|main|luci-app-watchdog
luci-app-taskplan|https://github.com/sirpdboy/luci-app-taskplan|main|luci-app-taskplan
luci-app-easytier|https://github.com/EasyTier/luci-app-easytier|main|luci-app-easytier
luci-theme-fluent|https://github.com/LazuliKao/luci-theme-fluent|package|luci-theme-fluent
luci-app-nikki|https://github.com/nikkinikki-org/OpenWrt-nikki|main|luci-app-nikki
"

case "$MODE" in
  common)
    ENABLED="luci-app-passwall luci-app-smartdns luci-app-mosdns luci-app-taskplan luci-app-nikki luci-theme-fluent" ;;
  all)
    ENABLED=$(printf '%s\n' "$PLUGINS" | cut -d'|' -f1 | tr '\n' ' ') ;;
  *)
    ENABLED="$MODE" ;;
esac

mkdir -p "$PKG_DIR"

add_plugin() {
  local name="$1" url="$2" br="$3" sub="$4"

  if find package -maxdepth 5 -type d -name "$name" 2>/dev/null | grep -q .; then
    echo "跳过 $name：源码树已存在同名包"
    return 0
  fi

  local tmp src=""
  tmp="$(mktemp -d)/src"
  if ! clone "$url" "$tmp" "$br"; then
    echo "::warning::$name 拉取失败，跳过"
    return 0
  fi

  if [ -n "$sub" ] && [ -f "$tmp/$sub/Makefile" ]; then
    src="$tmp/$sub"
  elif [ -f "$tmp/$name/Makefile" ]; then
    src="$tmp/$name"
  elif [ -f "$tmp/Makefile" ]; then
    src="$tmp"
  fi

  if [ -z "$src" ]; then
    echo "::warning::$name 未找到 Makefile，跳过"
    return 0
  fi

  rm -rf "$PKG_DIR/$name"
  cp -r "$src" "$PKG_DIR/$name"
  echo "✅ $name -> $PKG_DIR/$name"
}

while IFS='|' read -r name url br sub; do
  [ -z "$name" ] && continue
  case " $ENABLED " in
    *" $name "*) add_plugin "$name" "$url" "$br" "$sub" ;;
  esac
done <<EOF
$PLUGINS
EOF

# lucky 编译链：前端 LUCI_DEPENDS:=+lucky，后端 lucky 同仓库同版本，需一并拷入
case " $ENABLED " in
  *" luci-app-lucky "*)
    tmp="$(mktemp -d)/lucky"
    if clone https://github.com/sirpdboy/luci-app-lucky "$tmp" main \
       && [ -f "$tmp/lucky/Makefile" ] \
       && ! find -L package -maxdepth 5 -type d -name lucky 2>/dev/null | grep -q .; then
      cp -r "$tmp/lucky" "$PKG_DIR/lucky"
      echo "✅ lucky 后端 -> $PKG_DIR/lucky"
    fi
    ;;
esac

# watchdog 是 monorepo：前端依赖 watchdog 本体，两个包都要拷
case " $ENABLED " in
  *" luci-app-watchdog "*)
    tmp="$(mktemp -d)/wd"
    if clone https://github.com/sirpdboy/luci-app-watchdog "$tmp" main \
       && [ -f "$tmp/watchdog/Makefile" ]; then
      rm -rf "$PKG_DIR/watchdog"
      cp -r "$tmp/watchdog" "$PKG_DIR/"
      echo "✅ watchdog 后端 -> $PKG_DIR/watchdog"
    fi
    ;;
esac

# nikki 是 monorepo：luci-app-nikki 依赖 nikki，nikki 依赖 mihomo 虚拟包
# 需把 nikki 核心与 mihomo-meta 一并拷进 package/custom（meta 版提供 mihomo）
case " $ENABLED " in
  *" luci-app-nikki "*)
    tmp="$(mktemp -d)/nikki"
    if clone https://github.com/nikkinikki-org/OpenWrt-nikki "$tmp" main; then
      for p in nikki mihomo-meta; do
        if [ -f "$tmp/$p/Makefile" ] && [ ! -d "$PKG_DIR/$p" ]; then
          cp -r "$tmp/$p" "$PKG_DIR/$p"
          echo "✅ $p -> $PKG_DIR/$p"
        elif [ -d "$PKG_DIR/$p" ]; then
          echo "跳过 $p：$PKG_DIR/$p 已存在"
        fi
      done
    else
      echo "::warning::nikki 依赖包拉取失败，luci-app-nikki 可能编译失败"
    fi
    ;;
esac

echo "diy-part1.sh 完成"
