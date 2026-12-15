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

# Argon 主题沿用上游 kenzok8 feed 的 luci-theme-argon（自带 po/zh_Hans）。
# 其中文翻译包由 CONFIG_LUCI_LANG_zh_Hans=y 统一带出，无需换源。

if [ "$MODE" = "none" ] || [ -z "$MODE" ]; then
  echo "未启用可选插件"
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
luci-app-lucky|https://github.com/gdy666/luci-app-lucky|main|luci-app-lucky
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
  # lucky 编译链由下方统一处理（前端 + 后端须同仓库同版本），不走通用 add_plugin
  [ "$name" = "luci-app-lucky" ] && continue
  case " $ENABLED " in
    *" $name "*) add_plugin "$name" "$url" "$br" "$sub" ;;
  esac
done <<EOF
$PLUGINS
EOF

# lucky 编译链：luci-app-lucky（前端）+ lucky（后端）必须同仓库同版本。
#   OpenWrt 源 (lyq1996)：kenzok8 feed 已提供这两个包，直接沿用，不再拷贝，
#     否则 package/custom 会出现同名包，污染 package index。
#   ImmortalWrt 源 (crysister)：没有 kenzok8 feed，rtl9617c-packages 也不含 lucky，
#     两个包都要从官方 IPK 源码补齐，否则 CONFIG_PACKAGE_lucky=y 找不到包。
# 用 find -L 跟随 feeds install 生成的软链，避免把"已存在"误判成缺失。
case " $ENABLED " in
  *" luci-app-lucky "*)
    NEED=""
    for p in luci-app-lucky lucky; do
      if find -L package -maxdepth 5 -type d -name "$p" 2>/dev/null | grep -q .; then
        echo "跳过 $p：源码树/feeds 已提供"
      else
        NEED="$NEED $p"
      fi
    done
    if [ -n "$NEED" ]; then
      tmp="$(mktemp -d)/lucky"
      if clone https://github.com/gdy666/luci-app-lucky "$tmp" main; then
        for p in $NEED; do
          if [ -f "$tmp/$p/Makefile" ]; then
            rm -rf "$PKG_DIR/$p"
            cp -r "$tmp/$p" "$PKG_DIR/$p"
            echo "✅ $p -> $PKG_DIR/$p"
          else
            echo "::warning::官方仓库缺 $p/Makefile"
          fi
        done
      else
        echo "::warning::lucky 编译链拉取失败，跳过"
      fi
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
