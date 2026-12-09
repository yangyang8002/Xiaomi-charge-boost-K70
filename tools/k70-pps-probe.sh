#!/system/bin/sh
# 红米 K70 充电功率采样 · 只读
#
# 用途：插着充电器（尤其是第三方 PPS 头）跑一次，看功率到底卡在哪：
#   1) 充电器/线材不够（VBUS 低、IIN 上不去）
#   2) 手机温控降流阶梯在压（IIN 正好落在 xm,thermal-mitigation-pd 的某一档）
#   3) 电池侧满了（充电泵或 JEITA 段在限）
#
# 原厂 dtbo 里的温控降流阶梯（xm,thermal-mitigation-pd，单位 A，20V 下换算成功率）：
#   档 0   1    2    3    4    5    6    7    8    9   10   11   12   13   14   15
#   A   6.0  5.5  5.0  4.5  4.0  3.5  3.0  2.5  2.0  1.5  1.2  1.2  1.2  1.2  1.0  0.5
#   W   120  110  100   90   80   70   60   50   40   30   24   24   24   24   20   10
#
# 安全：全程只 cat / ls / getprop 读取，不写任何 /sys、不碰分区。
#
# 用法：
#   su -c 'sh /sdcard/Download/k70-pps-probe.sh'          # 采样 60 秒
#   su -c 'sh /sdcard/Download/k70-pps-probe.sh 120'      # 采样 120 秒

DUR=${1:-60}
SR=${MCB_SYSROOT:-}
Q=$SR/sys/class/qcom-battery
B=$SR/sys/class/power_supply/battery
U=$SR/sys/class/power_supply/usb
D=/data/adb/mi_charge_boost

say(){ printf '%s\n' "$*"; }
rd(){ [ -f "$1" ] && cat "$1" 2>/dev/null | head -c 64 | tr -d '\n'; }
# 电压 µV → mV；电流 µA → mA；容错：有的节点直接给 mV/mA
num(){ v=$(rd "$1"); case "$v" in ''|*[!0-9-]*) echo "";; *) echo "$v";; esac; }

say "=========== K70 充电功率采样（只读）==========="
say "时长: ${DUR}s   时间: $(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
say ""

# ---------- 静态信息 ----------
say "--- 机型 / 充电器能力 ---"
for k in ro.product.vendor.device ro.product.vendor.marketname ro.mi.os.version.incremental; do
  v=$(getprop $k 2>/dev/null); [ -n "$v" ] && say "  $k = $v"
done
for n in pd_verifed real_type usb_real_type quick_charge_type power_max ibus_total; do
  v=$(rd "$Q/$n"); [ -n "$v" ] && say "  qcom-battery/$n = $v"
done
# xm_power 那套在 K70 上不存在，存在就一并打印
for n in apdo_max adapter_svid; do
  p=$SR/sys/class/xm_power/typec/$n; v=$(rd "$p")
  [ -n "$v" ] && say "  xm_power/typec/$n = $v"
done
[ -f "$U"/usb_type ] && say "  usb/usb_type = $(rd "$U/usb_type")"
[ -f "$U"/type ] && say "  usb/type = $(rd "$U/type")"

# 模块自身状态（判断 dtbo 是否真的改了任何东西）
if [ -f /system/bin/sh ]; then
  M=${0%/*}; [ -f "$D/dtbo/conf" ] && say "  dtbo conf = $(cat "$D/dtbo/conf" 2>/dev/null)"
  [ -f "$D/pps" ] && say "  公版PPS开关 = $(cat "$D/pps" 2>/dev/null)"
fi
say ""

# 是否插着充电器
on=$(rd "$U/online")
say "充电器在线: ${on:-未知}"
[ "$on" = "1" ] || say "  ! 现在没插充电器，采样会全是 0。请插上 PPS 头后重跑。"
say ""

# ---------- 采样 ----------
say "--- 采样中（每 2 秒一行，单位：V / A / W / °C）---"
say "  时间      VBUS    IIN    输入W   电池V   电池I   电池W   效率   电量  温度  档位  st"
i=0
maxin=0; maxbat=0; lines=0; last_iin=""; last_vbus=""
while [ $i -lt "$DUR" ]; do
  ux=$(num "$U/voltage_now"); ui=$(num "$U/current_now")
  # 有的机型 usb/current_now 不存在，退回 qcom-battery/ibus_total（mA）
  if [ -z "$ui" ]; then ibt=$(num "$Q/ibus_total"); [ -n "$ibt" ] && ui=$((ibt*1000)); fi
  bv=$(num "$B/voltage_now"); bi=$(num "$B/current_now")
  tp=$(num "$B/temp"); cp=$(num "$B/capacity"); st=$(rd "$B/status")
  lv=$(num "$Q/system_temp_level"); [ -n "$lv" ] || lv=$(num "$Q/thermal_level")
  [ -n "$lv" ] || lv=$(rd "$SR/sys/class/thermal/thermal_message/sconfig")

  # 单位归一：电压 >100000 视为 µV，电流 >10000 视为 µA
  vbus=""; iin=""; pin=""
  if [ -n "$ux" ] && [ "$ux" -gt 0 ] 2>/dev/null; then
    if [ "$ux" -gt 100000 ]; then vbus=$((ux/1000000)).$(printf '%02d' $((ux%1000000/10000)))
    else vbus=$((ux/1000)).$(printf '%01d' $((ux%1000/100))); fi
    if [ -n "$ui" ]; then
      if [ "$ui" -gt 10000 ]; then iin=$((ui/1000000)).$(printf '%02d' $((ui%1000000/10000)))
      else iin=$((ui/1000)).$(printf '%01d' $((ui%1000/100))); fi
      pin=$(awk -v a="$ux" -v b="$ui" 'BEGIN{printf "%.1f", (a/1000000)*(b/1000000)}')
      maxin=$(awk -v a="$maxin" -v b="$pin" 'BEGIN{print (b>a)?b:a}')
      last_iin=$(awk -v b="$ui" 'BEGIN{printf "%.2f", b/1000000}')
      last_vbus=$(awk -v b="$ux" 'BEGIN{printf "%.1f", b/1000000}')
    fi
  fi
  vbat=""; ibat=""; pbat=""
  if [ -n "$bv" ] && [ "$bv" -gt 0 ] 2>/dev/null; then
    if [ "$bv" -gt 100000 ]; then vbat=$((bv/1000000)).$(printf '%02d' $((bv%1000000/10000)))
    else vbat=$((bv/1000)).$(printf '%01d' $((bv%1000/100))); fi
    if [ -n "$bi" ]; then
      abi=$bi; [ "$abi" -lt 0 ] && abi=$((-abi))
      if [ "$abi" -gt 10000 ]; then ibat=$((abi/1000000)).$(printf '%02d' $((abi%1000000/10000)))
      else ibat=$((abi/1000)).$(printf '%01d' $((abi%1000/100))); fi
      pbat=$(awk -v a="$bv" -v b="$abi" 'BEGIN{printf "%.1f", (a/1000000)*(b/1000000)}')
      maxbat=$(awk -v a="$maxbat" -v b="$pbat" 'BEGIN{print (b>a)?b:a}')
    fi
  fi
  eff=""
  if [ -n "$pin" ] && [ -n "$pbat" ]; then
    eff=$(awk -v a="$pin" -v b="$pbat" 'BEGIN{ if(a>0.5) printf "%d%%", (b/a*100)+0.5; else printf "-" }')
  fi
  # 电池温度标准单位是 0.1°C；>10000 视为 m°C
  t=""; [ -n "$tp" ] && t=$(awk -v a="$tp" 'BEGIN{ printf "%.1f", (a>10000)?a/1000:a/10 }')
  printf "  %-8s %6s %6s %7s %7s %7s %7s %6s %5s %6s %4s  %s\n" \
    "$(date '+%H:%M:%S' 2>/dev/null)" "$vbus" "$iin" "$pin" "$vbat" "$ibat" "$pbat" "$eff" "${cp:--}" "$t" "${lv:--}" "${st:--}"
  lines=$((lines+1))
  sleep 2
  i=$((i+2))
done

say ""
# ---------- 小结 ----------
say "=========== 小结 ==========="
say "  输入峰值: ${maxin} W"
say "  电池峰值: ${maxbat} W"
say ""
# 判断卡在哪：把实测 IIN 和阶梯比对
say "--- 判断 ---"
if [ -z "$maxin" ] || [ "$maxin" = "0" ]; then
  say "  未采到有效输入功率。检查是否插着充电器、节点是否可读。"
else
  say "  原厂温控降流阶梯（20V 输入换算）："
  say "    档0 6.0A=120W | 档1 5.5A=110W | 档2 5.0A=100W | 档3 4.5A=90W"
  say "    档4 4.0A=80W  | 档5 3.5A=70W  | 档6 3.0A=60W"
  say ""
  say "  你的输入峰值 ${maxin} W"
  [ -n "${last_vbus:-}" ] && say "  最后一次采样：VBUS ${last_vbus} V，IIN ${last_iin:-?} A"
  # 把实测 IIN 和阶梯比对，指出落在哪一档
  if [ -n "${last_iin:-}" ]; then
    rung=$(awk -v a="$last_iin" 'BEGIN{
      split("6.0 5.5 5.0 4.5 4.0 3.5 3.0 2.5 2.0 1.5 1.2 1.0 0.5", L, " ")
      best=999; bi=0
      for(i=1;i<=13;i++){ d=L[i]-a; if(d<0)d=-d; if(d<best){best=d;bi=i-1} }
      printf "%d %.1f", bi, L[bi+1]
    }')
    set -- $rung
    say "  实测 IIN 最接近降流阶梯第 $1 档（$2 A）"
  fi
  say ""
  say "  怎么读这个结果："
  say "  · VBUS ≥ 20V 且输入稳定在 80W 上下 → 大概率温控降到第 4 档（4.0A）"
  say "  · VBUS 明显低于 20V（9V / 11V / 15V）→ 充电器没协商到 20V 档，功率自然上不去"
  say "  · VBUS=20V 但 IIN 远低于阶梯 → 充电器自身封顶（65W/80W 的 PPS 头很常见）"
  say ""
  say "  硬约束：标准 USB PD/PPS 上限是 5A = 100W（20V×5A）。"
  say "  120W 需要 20V/6A，只有小米私有协议 + 原装 6A 线能做到，"
  say "  第三方 PPS 头物理上到不了 120W，最多 100W（还要 5A e-mark 线）。"
fi
say ""
say "本脚本只读，未向任何分区或 /sys 写入。"