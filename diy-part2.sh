#!/bin/bash
# ================================================================
# diy-part2.sh —— 默认值定制
#   1) 时区 CST-8 / Asia/Shanghai（含升级保留配置的 uci-defaults）
#   1a) 主机名 = 机型名（去掉 4GE / 2P5G / CU / CT 后缀）
#   2) 固件版本只追加构建时间
#   4) LuCI 默认语言 zh_cn（翻译包只注册语言选项，不会自动切换）
#   5) PT1570 R10/H10-CU 的 WiFi 面板灯 trigger 兜底（2c 段）
#   6) WiFi 首次开机默认启用（编译期补丁，2bis 段）
#
# 注：H10-CU 按钮已由上游 DTS 原生改为 KEY_RFKILL / KEY_LIGHTS_TOGGLE，
#     并自带 rc.button/rfkill + lights_toggle（含防抖），不再需要覆盖脚本。
#
# 运行目录：上游源码根目录；时机：.config 已写入、make defconfig 之前。
# 写入 .config 的 CONFIG_PACKAGE_* 会由随后的 defconfig 展开。
# ================================================================

set -euo pipefail

FW_BUILD_TIME="${FW_BUILD_TIME:-}"
FW_DESC_SUFFIX="${FW_DESC_SUFFIX:-}"

echo "=========================================="
echo "默认值定制 (diy-part2.sh)"
echo "=========================================="

# 1. 首次开机生成的 /etc/config/system
CFG="package/base-files/files/bin/config_generate"
if [ -f "$CFG" ]; then
  sed -i "s/option timezone.*/option timezone 'CST-8'/" "$CFG"
  sed -i "s/option zonename.*/option zonename 'Asia\/Shanghai'/" "$CFG"
  echo "✅ config_generate 默认时区 -> CST-8 / Asia/Shanghai"
else
  echo "::warning::未找到 $CFG，跳过"
fi

# 1a. 主机名 = 机型名：去掉网口与形态后缀（4GE / 2P5G / CU / CT）。
#     youhua_pt1570_h10_cu_2p5g -> PT1570-H10
#     youhua_pt1570_h10_ct_2p5g -> PT1570-H10
#     youhua_pt1570_r10_4ge     -> PT1570-R10
#     youhua_pt1500_h01_2p5g    -> PT1500-H01
#     tianyi_tyfza1_4ge         -> TYFZA1
#     tianyi_tyfza1_2p5g_asic   -> TYFZA1
profile_hostname() {
  printf '%s' "${1:-}" \
    | tr '[:lower:]' '[:upper:]' \
    | sed -E 's/^(TIANYI|YOUHUA)_//; s/_(4GE|2P5G|CU|CT|ASIC)//g; s/_/-/g'
}

HOSTNAME_MODEL="$(profile_hostname "${PROFILE:-}")"
if [ -n "$HOSTNAME_MODEL" ] && [ -f "$CFG" ]; then
  # config_generate 首次开机生成 /etc/config/system 时写死 hostname，
  # 从源头改掉，避免首次开机仍是 OpenWrt / ImmortalWrt。
  sed -i -E "s/(set system\.@system\[-1\]\.hostname=).*/\1'${HOSTNAME_MODEL}'/" "$CFG"
  echo "✅ 默认主机名 -> $HOSTNAME_MODEL (profile=${PROFILE:-})"
else
  echo "::warning::无法确定主机名（PROFILE='${PROFILE:-}'），跳过"
fi

mkdir -p files/etc/uci-defaults
cat > files/etc/uci-defaults/99-timezone-cn <<'EOF'
#!/bin/sh
uci -q batch <<'UCI'
set system.@system[0].zonename='Asia/Shanghai'
set system.@system[0].timezone='CST-8'
commit system
UCI
exit 0
EOF
chmod +x files/etc/uci-defaults/99-timezone-cn
echo "✅ uci-defaults 时区脚本已写入"

# 1a2. 保留配置升级（sysupgrade -c）时 /etc/config/system 已存在，
#      config_generate 不会再跑，主机名会沿用旧值。这里仅当仍是默认值时改成机型名，
#      不覆盖用户手动改过的主机名。
if [ -n "$HOSTNAME_MODEL" ]; then
  cat > files/etc/uci-defaults/96-hostname-model <<EOF
#!/bin/sh
cur="\$(uci -q get system.@system[0].hostname)"
case "\$cur" in
  ''|OpenWrt|ImmortalWrt)
    uci -q set system.@system[0].hostname='${HOSTNAME_MODEL}'
    uci -q commit system
    ;;
esac
exit 0
EOF
  chmod +x files/etc/uci-defaults/96-hostname-model
  echo "✅ uci-defaults 主机名兜底 -> $HOSTNAME_MODEL"
fi

# 1b. LuCI 默认语言：翻译包安装后只在语言下拉框注册 zh_cn，不会自动切换。
#     仅在未设置或 auto 时写入 zh_cn，不覆盖用户已手动选好的语言。
cat > files/etc/uci-defaults/98-luci-lang-cn <<'EOF'
#!/bin/sh
lang="$(uci -q get luci.main.lang)"
case "$lang" in
  ''|auto)
    uci -q set luci.main.lang='zh_cn'
    uci -q commit luci
    ;;
esac
exit 0
EOF
chmod +x files/etc/uci-defaults/98-luci-lang-cn
echo "✅ uci-defaults LuCI 默认语言 -> zh_cn"

# 1c. Argon 主题：argon 自带的 30_luci-theme-argon 只在首次安装时设默认主题，
#     保留配置升级（PKG_UPGRADE=1）会跳过。这里兜底：仅当未注册 argon 主题时设置，
#     不覆盖用户手动选过的主题。
cat > files/etc/uci-defaults/97-luci-theme-argon <<'EOF'
#!/bin/sh
uci -q get luci.themes.Argon >/dev/null 2>&1 && exit 0
uci -q get luci.main.mediaurlbase 2>/dev/null | grep -q '/luci-static/' && exit 0
uci -q batch <<'UCI'
set luci.themes.Argon=/luci-static/argon
set luci.main.mediaurlbase=/luci-static/argon
commit luci
UCI
exit 0
EOF
chmod +x files/etc/uci-defaults/97-luci-theme-argon
echo "✅ uci-defaults Argon 默认主题兜底"

# 时区数据库（时区脚本与 LuCI 需要）
if [ -f .config ]; then
  pkg=zoneinfo-asia
  sed -i "/^CONFIG_PACKAGE_${pkg}=/d; /^# CONFIG_PACKAGE_${pkg} is not set/d" .config
  echo "CONFIG_PACKAGE_${pkg}=y" >> .config
  echo "✅ $pkg 已加入 .config"
fi

# 2bis. WiFi 首次开机默认启用。
#   上游 ucode detect 脚本 mac80211.uc 生成 /etc/config/wireless：
#   - lyq1996/rtl9617c-openwrt (refactor)：disabled='${defaults ? 0 : 1}'，
#     本仓库 board.d/04_wireless 只设国家码 CN、无默认 SSID，defaults 为空
#     -> disabled=1，首次开机 WiFi 不启动。
#   - crysister/rtl9617c-immortalwrt (master)：已是 disabled='0'（无需改）。
#   编译期统一改成 '0'：全新配置首次开机即带出启用的 AP，跟源码无关。
DETECT_UC="package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
if [ -f "$DETECT_UC" ]; then
  if grep -qF "disabled='\${defaults ? 0 : 1}'" "$DETECT_UC"; then
    sed -i "s/disabled='\${defaults ? 0 : 1}'/disabled='0'/" "$DETECT_UC"
    echo "✅ WiFi 首次开机启用：$DETECT_UC disabled -> 0"
  else
    echo "✅ WiFi 首次开机启用：$DETECT_UC 已是 disabled=0，无需修改"
  fi
else
  echo "::warning::未找到 $DETECT_UC，跳过编译期 WiFi 启用补丁"
fi

# 2c. PT1570 WiFi 面板灯 trigger 兜底（仅 R10 / H10-CU）。
#     DTS 的 leds 子节点已由 prepare-config.sh 补入，内核注册灯时按
#     default-trigger 绑定。这里只兜底：若 sysfs 节点已注册但 trigger 仍是
#     none（保留配置升级、或 LED 服务在 rtw89 probe 前 reload），直接写 sysfs
#     补绑。不写 uci、不 reload led，避免覆盖用户个性化 LED 配置。
case "${PROFILE:-}" in
  youhua_pt1570_r10_4ge|youhua_pt1570_h10_cu_2p5g)
    mkdir -p files/etc/init.d
    cat > files/etc/init.d/pt1570-wifi-leds <<'WLEOF'
#!/bin/sh /etc/rc.common
# SPDX-License-Identifier: GPL-2.0-only
# PT1570-R10 / PT1570-H10-CU WiFi 面板灯 trigger 兜底绑定。
# 实测映射（iw dev）：phy0 = 2.4G (Youku)，phy1 = 5G (Youku_5G)。

START=96
USE_PROCD=1

EXTRA_COMMANDS="apply"
EXTRA_HELP="	apply	Bind WiFi LEDs to radio triggers (waits for rtw89 probe)"

start_service() {
	procd_open_instance
	procd_set_param command "$0" apply
	procd_set_param oneshot
	procd_set_param stdout 1
	procd_set_param stderr 1
	procd_close_instance
}

apply() {
	local i=0 d cur name trg
	local bn=""

	[ -x /usr/bin/board_name ] && bn=$(board_name 2>/dev/null)
	[ -z "$bn" ] && bn=$(tr '\0' ' ' < /proc/device-tree/compatible 2>/dev/null)
	case "$bn" in
		*youhua,pt1570-r10*|*youhua,pt1570-h10-cu*) : ;;
		*) exit 0 ;;
	esac

	# 等 rtw89 AP LED 注册（PCIe probe + AP firmware 加载，boot 后数秒）
	while [ "$i" -lt 45 ]; do
		[ -f /sys/class/leds/LED_WLAN_5G/trigger ] && \
		[ -f /sys/class/leds/LED_WLAN_2G/trigger ] && break
		i=$((i + 1))
		sleep 1
	done

	for pair in "LED_WLAN_5G phy1radio" "LED_WLAN_2G phy0radio"; do
		set -- $pair
		name="$1"; trg="$2"
		d="/sys/class/leds/$name/trigger"
		[ -f "$d" ] || { logger -t pt1570-wifi-leds "$name sysfs not found; skip"; continue; }
		cur=$(cat "$d" 2>/dev/null)
		case "$cur" in
			*"[$trg]"*) continue ;;
		esac
		if echo "$trg" > "$d" 2>/dev/null; then
			logger -t pt1570-wifi-leds "bound $name -> $trg"
		else
			logger -t pt1570-wifi-leds "failed to bind $name -> $trg (trigger unavailable?)"
		fi
	done
	exit 0
}
WLEOF
    chmod +x files/etc/init.d/pt1570-wifi-leds
    echo "✅ pt1570-wifi-leds trigger 兜底脚本已注入 ($PROFILE)"
    ;;
esac

# 3. 固件版本信息：只追加构建时间（不带作者）
[ -z "$FW_BUILD_TIME" ] && FW_BUILD_TIME="$(TZ="${TZ:-Asia/Shanghai}" date '+%Y-%m-%d %H:%M')"
VER_CODE="$(sed -n 's/^CONFIG_VERSION_CODE="\(.*\)"$/\1/p' .config 2>/dev/null || true)"
if [ -n "$VER_CODE" ]; then
  DESC_BODY='%D %V %C'
else
  DESC_BODY='%D %V'
fi
[ -z "$FW_DESC_SUFFIX" ] && FW_DESC_SUFFIX="· ${FW_BUILD_TIME}"

FW_DESC_LINE="DISTRIB_DESCRIPTION='${DESC_BODY} ${FW_DESC_SUFFIX}'"
OSREL_LINE="OPENWRT_RELEASE=\"${DESC_BODY} ${FW_DESC_SUFFIX}\""
export FW_DESC_LINE OSREL_LINE

RELEASE_TPL="package/base-files/files/etc/openwrt_release"
OSREL_TPL="package/base-files/files/usr/lib/os-release"
# 用环境变量传文本：作者名带 / | # & 也不会破坏语法（sed 会炸）。
# 优先 perl（GitHub runner 自带），本地无 perl 时用 python3 兜底。
replace_line() {
  local file="$1" pattern="$2" value="$3"
  if command -v perl >/dev/null 2>&1; then
    REPLACE_FILE="$file" REPLACE_PATTERN="$pattern" REPLACE_VALUE="$value" \
      perl -i -pe 's/$ENV{REPLACE_PATTERN}/$ENV{REPLACE_VALUE}/' "$file"
  else
    REPLACE_FILE="$file" REPLACE_PATTERN="$pattern" REPLACE_VALUE="$value" \
      python3 -c 'import os,re
p=os.environ["REPLACE_FILE"]
s=open(p,encoding="utf-8").read()
s=re.sub(os.environ["REPLACE_PATTERN"],lambda m:os.environ["REPLACE_VALUE"],s,flags=re.M)
open(p,"w",encoding="utf-8").write(s)'
  fi
}

if [ -f "$RELEASE_TPL" ]; then
  replace_line "$RELEASE_TPL" '^DISTRIB_DESCRIPTION=.*' "$FW_DESC_LINE"
  echo "✅ 固件版本 -> $FW_DESC_LINE"
else
  echo "::warning::未找到 $RELEASE_TPL，固件版本不带构建信息"
fi
if [ -f "$OSREL_TPL" ]; then
  replace_line "$OSREL_TPL" '^OPENWRT_RELEASE=.*' "$OSREL_LINE"
  echo "✅ os-release 已同步"
fi

echo "🎉 diy-part2.sh 完成 (hostname=${HOSTNAME_MODEL:-?})"
