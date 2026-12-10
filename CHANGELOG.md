# 更新日志

所有版本刷入包都在 [`releases/`](releases/) 目录。

## v8.9.2-k70（2026-12-10）更新渠道 + 充电功率实测结论

### 1. 加了更新渠道

`module.prop` 新增 `updateJson`，Magisk / KernelSU 的模块页会显示「有新版本」并可直接下载：

```
updateJson=https://raw.githubusercontent.com/yangyang8002/Xiaomi-charge-boost-K70/main/update.json
```

`update.json` 由 `tools/build-zip.py` 在每次打包时**自动生成**（读 `module.prop` 的 `version` / `versionCode`，拼出 release 下载地址），不会出现版本号不同步。字段按 Magisk 规范：`version` / `versionCode` / `zipUrl` / `changelog`。

### 2. 实测：79W 不是温控限的，是 PPS 的物理天花板

插着 100W PD/PPS 充电头（`apdo_max=100`、`power_max=100`、`pd_verifed=1`、`real_type=PD_PPS`），从 SOC 17% 采样 60 次：

| 阶段 | VBUS | 双泵总电流 | 输入功率 | 电池功率 | SOC |
| --- | --- | --- | --- | --- | --- |
| 爬升 | 16.1 → 17.1 V | 1.7 → 4.3 A | 28 → 82 W | 43 → 69 W | 17 → 27% |
| 平台 | **17.1 V** | **4.3 A** | **~82 W** | ~64-69 W | 24-27% |

关键数据（真机读到的）：

- `bq2597x_bus_current = 2254 mA` + `bq2597x_slave_bus_current = 2043 mA` → **双电荷泵并联，总输入 4.3 A**
- `bq2597x_battery_voltage = 4163 mV`
- 输入 ~82W → 电池 ~69W，效率 84%，符合电荷泵正常水平

**为什么卡在 79-82W：**

- 电荷泵是 4:1 架构，输入电压被锁在 **≈ 4 × 电池电压 ≈ 17V**，不可能拉到 20V（拉到 20V 输出就 5V > 电池 4.2V）
- 标准 USB PD/PPS 的上限是 **5A**
- 所以理论上限 = 17.1V × 5A ≈ **85W**，实测 82W 已经贴着天花板

**结论：这个 100W PPS 头在 K70 上就是 80W 左右封顶，跟温控、跟 dtbo 都无关。** 想上 120W 只能用原装 120W 头（走小米私有协议 20V/6A）。修改 `thermal-mitigation` 阶梯或 `thermal_remove` 都**不会**提高这个上限。

### 3. 顺带确认：温控当时并没有在限流

- `restrict_cur` 全程恒定 `1000000`，没有任何下调
- `thermal_remove` 全程 `0`
- 电池温度 32.8 → 38.6 °C，远未到 `max_life_temp = 44 °C`
- `sconfig` 在 900 / 907 之间小幅跳动，功率没有随之下降

所以「解除温控降速」在正常情况下也用不上；真要等电池接近 44 °C 才可能触发。**不建议为了抢功率去覆盖 `thermal_remove`** —— 那是电池寿命保护。

### 本版说明

- 更新渠道：`update.json` + `module.prop` 的 `updateJson`
- dtbo 模板仍为撤回状态（见 v8.9.1）


## v8.9.1-k70（2026-12-10）⚠️ 撤回 v8.9.0 的 dtbo 模板

**v8.9.0 的 dtbo 温控模板已删除，不要刷 v8.9.0。** 通过无线调试连上真机（vermeer / OS4.0.2.0.XNKCNXM / KernelSU）实测，发现两个问题。

### 问题一：`dtbomulti` 会破坏 K70 的 dtbo（已确认）

在真机上用模块自带的 `dtbopatch` 对真实 dtbo 分区（24 MiB，57 个 entry）做 patch，输出到临时文件（不写分区），结果：

- ✅ 目标值改对了：entry 47/48/49 的 `xm,thermal-mitigation-pd` 档3/档4 → 5.0A，`-pd-cp` → 8.7A
- ❌ **但 39 / 57 个 entry 里的 phandle 值被清零且没有还原**（例：`phandle = 2` → `0`）

原因：`dtbomulti` 为了消除「同名节点出现 3 次」的歧义，会把其它 entry 的节点 phandle 清零，打完补丁再还原。K70 的 57 个 entry 是**异构**的（不同板型），这个 mask/unmask 循环没还原干净。上游写在注释里的是「6.12 起多个**内容相同**的 entry」，异构 dtbo 不在设计范围内。

phandle 被打断会让 DT 里的引用（regulator / panel 等）无法解析，**有启动风险**。所以 v8.9.0 的模板必须撤回。

### 问题二：活动 DT 里根本没有 `xm_battmngr`

从 `/proc/device-tree` 看实机 DT：根节点只有 19 项，`model = "Qualcomm Technologies, Inc. 8550 vermeer"`，**没有 `xm_battmngr`，也没有任何 charger/battery 节点**。

而 dmesg 里 `BATTERY_CHG: xm_batt_update_work` 驱动在正常运行。这说明充电参数**不一定来自 dtbo 里那 3 个 entry**——改它们有可能根本不生效。在确认这一点之前，不应该动 dtbo。

### 重要发现：K70 有 QTI 的运行时温控节点

之前判断「三个免重启功能做不了」，是因为模块只找小米 MCA 的 `xm_power` 节点。实测 K70 上**有另一套等价节点**：

| 节点 | 值 | 权限 | 对应功能 |
| --- | --- | --- | --- |
| `/sys/class/qcom-battery/thermal_remove` | 0 | `644 root`（可写） | **解除温控降速** |
| `/sys/class/qcom-battery/restrict_cur` | 1000000 | `644 root`（可写） | 温控限流 |
| `/sys/class/qcom-battery/restrict_chg` | 0 | `644 root`（可写） | 限制充电 |
| `/sys/class/qcom-battery/charging_suspend_battery` | 0 | `644 root`（可写） | 暂停充电 |
| `/sys/class/qcom-battery/apdo_max` | 33 | 只读 | 充电头 PPS 能力（WebUI 可显示） |

还有 `max_life_vol = 4544` mV、`max_life_temp = 44` °C（电池寿命限压/限温）、`bq2597x_*`（电荷泵，`chip_ok=1`）。

**结论修正**：「解除温控降速」在 K70 上不是做不了，是之前找错了节点。下一版把 `tr.sh` 指向 `thermal_remove`/`restrict_cur` 即可，属于免重启的运行时改动，比改 dtbo 安全得多。

### 本版改动

- 删除 `module/dtbo/8550/vermeer_os4.tpl`（撤回）
- 移除 `stock.list` 里的 vermeer 行，`models.sh` 的 `DEFT` 置空
- 保留 vermeer 机型条目（`MI=MX=12100`、`SC=12300`、`VQ=4530`、`V0=3350`、`PW0=120`、`SOC=8550`），这些是从原厂 dtbo 逆向得到的真实参数，本身有用
- 保留 `module/dtbo/8550/vermeer.avb`（712 字节，从官方固件提取，与真实 dtbo 的 footer+vbmeta 逐字节一致）

### 下一步（待做）

1. 把 `tr.sh` / `cc.sh` 适配到 QTI 节点（`thermal_remove`、`restrict_cur`、`restrict_chg`），恢复「解除温控降速」「实时充电电流」
2. 先确认充电参数的真实来源（dtbo 那 3 个 entry 是否被使用），再决定要不要碰 dtbo
3. 如果确实要改 dtbo，需要写一个**逐 entry 就地改写**的 patcher（等长替换 4 个 cell + 重算 AVB），不能再用 `dtbomulti` 的 mask 机制


## v8.9.0-k70（2026-12-09）

K70 第一个**真正生效**的 dtbo 修改：放宽温控降流阶梯。配合 100W PD 充电头，目标是让功率从 79W 抬到 100W。

### 做了什么

`module/dtbo/8550/vermeer_os4.tpl`（新增），只改 `xm_battmngr` 两个属性的**第 3/4 档**：

| 属性 | 原厂 档3 / 档4 | 改为 | 效果 |
| --- | --- | --- | --- |
| `xm,thermal-mitigation-pd`（20V 输入侧） | 4.5A / 4.0A | **5.0A / 5.0A** | 对应 90W/80W → **100W** |
| `xm,thermal-mitigation-pd-cp`（电池侧） | 7.9A / 6.5A | **8.7A / 8.7A** | 电池侧同步放宽 |

改后 20V 输入各级：档0 6.0A=120W、档1 5.5A=110W、档2 5.0A=100W、档3 5.0A=100W、档4 5.0A=100W、档5 3.5A=70W。

**安全性**：所有写入值都取自原厂阶梯里已经存在的数值（8.7A 就是原厂档 2；5.0A 就是原厂档 2），没有发明任何新数值。档 5 及以下完全保持原厂，高温降流、`xm,charger-jeita-*` 的断充温度和保护阈值一律不动。

### 其它改动

- `models.sh` 新增 vermeer 机型条目：`MI=MX=12100`（电流不可调）、`SC=12300`、`VQ=4530`、`V0=3350`、`PW0=120`、`SOC=8550`、`DEFT=vermeer_os4`。vermeer 从「通用模式」升级为「模板模式」（GEN=0）
- `stock.list` 启用 vermeer 那一行（`af39a8d9…f0ce55` → `vermeer_os4` / OS4.0.2.0.XNKCNXM）
- `customize.sh`：K70 的第 1 步菜单改成「应用温控放宽（5.0A / 100W）」，**默认仍是「不修改」**，避免在非 OS4.0.2.0 底包上误触发安装退出

### 限制与风险

- **只支持 OS4.0.2.0.XNKCNXM 的原厂 dtbo**：模板里的「原厂字节」是从这个固件提取的，逐字节比对不吻合就不会写（安全，但也就没有效果）。用户当前若是 OS3.0.308，需要先跑 `k70-probe.sh` 取本机 dtbo 再生成对应模板
- `dtbopatch` 是 arm64 ELF，PC 上无法端到端验证；已在 PC 上验证：模板原厂字节与真实 dtbo **逐字节一致**、新值全部来自原厂阶梯、行格式与仓库既有 `.tpl` 一致
- 写入前会自动备份 dtbo，写入后校验 sha256，失败自动回滚；卸载模块还原原厂
- 温控放宽意味着 USB 口/线材在较高温度下仍承受 5A，建议用原装或 5A e-mark 线
- 关机电压（`qcom,shutdown-voltage` 在根节点）与满充截止电压本轮未动


## v8.8.3-k70（2026-12-09）

真机反馈：第三方 PPS 头上只能到 79 W。本版补充功率采样工具，并把「PPS 为什么到不了 120W」讲清楚。

### 结论：PPS 上 120W 物理上不可能

- 标准 USB PD / PPS 上限是 **5 A = 100 W**（20V×5A），且需要 5A e-mark 线
- 120W 需要 **20V/6A**，属于小米私有协议，只有原装 120W 头 + 原装 6A 线能做到
- 模块的「公版 PPS 解锁」只解决认证放行（`pd_verifed`），不能突破充电器的物理能力

所以第三方 PPS 头的天花板是 **100W**，79W 偏低但仍可能是「充电器封顶」或「温控降流」两者之一。

### 79W 的来源：原厂温控降流阶梯

dtbo 里 `xm,thermal-mitigation-pd` 是 16 档阶梯（单位 A）：

| 档 | 0 | 1 | 2 | 3 | 4 | 5 | 6 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| A | 6.0 | 5.5 | 5.0 | 4.5 | 4.0 | 3.5 | 3.0 |
| W@20V | **120** | 110 | **100** | 90 | **80** | 70 | 60 |

`4.0 A × 20 V = 80 W`　→　79W 正好落在**第 4 档**，即温控已经把输入电流压到 4 A。

### 新增

- `tools/k70-pps-probe.sh`：只读功率采样。每 2 秒记录 VBUS / IIN / 输入W / 电池W / 效率 / 温度 / 温控档位，结束时自动把实测 IIN 对比降流阶梯，指出落在第几档
- `tools/k70-pps-probe-readme.md`：使用说明 + 三种典型结论的判读方法

### 待确认

需要真机插 PPS 头跑一次 `k70-pps-probe.sh`，确认 79W 到底是：
1. **温控第 4 档**（VBUS=20V，IIN≈4A）→ 调 dtbo 阶梯有救
2. **充电器封顶**（VBUS=20V，IIN 明显低于 4A）→ 换充电器才行


## v8.8.2-k70（2026-11-15）

拿到 K70 官方完整 OTA（`vermeer-ota_full-OS4.0.2.0.XNKCNXM.zip`）后，从中提取了**真原厂 dtbo** 做逆向分析，结论见 [`docs/vermeer-dtbo-analysis.md`](docs/vermeer-dtbo-analysis.md)。

### 提取与校验

- `payload.bin` → 分区 `dtbo`，16 MiB，XZ 8 段解压；整文件 sha256 `a65c0278…c995d5` 与 payload manifest 记录**完全一致**
- DT table 57 个 entry，total_size 14 726 354 字节，`total_size` sha256 = `af39a8d9…f0ce55`（`stock.list` 用这个）
- AVB 指纹确认机型：`Redmi/vermeer/vermeer:13/TKQ1.221114.001/OS4.0.2.0.XNKCNXM`

### 核心发现：K70 用的是 `xm_battmngr`，不是 `mca_*`

- 全量扫描 57 个 entry，**0 个 `mca_*` 节点** —— 上游所有模板（`mca_strategy_quick_charge` / `mca_buckchg_jeita` / `strategy-fg` / `sc8585_master@6e` 等）对 K70 **全部不适用**，这印证了真机上「逐项比对没有可写入的项」
- 真正的充电配置在 `/fragment@50/__overlay__/xm_battmngr`（entry 47/48/49，三份内容相同），共 25 个 `xm,*` 属性
- 原厂参数：满速 **12.1 A**（15.1–47.9 °C）、断充 **58.0 °C**、FFC 恒压 **4530 mV**、非 FFC 恒压 4480 mV、`fcc-max-ua` 12.3 A、`icl-max-ua` 2.8 A
- JEITA 分段（6 组）：0.984 / 1.968 / 4.92 / 7.872 / **12.1** / 4.92 A，切点在 −10 / 0 / 5 / 10 / 15 / 48 / 58 °C
- 温控降流表 `xm,thermal-mitigation-pd-cp` 16 档：12.3 A → 0.29 A
- `qcom,shutdown-voltage` 在**根节点**（`/fragment@N/__overlay__`），待改的 entry 组原厂值 **3350 mV**；不同 entry 组分别是 3200 / 3150 / 3350 / 3100

### 三个「免重启」功能：确认不可行

dtbo 里既无 `mca_charger_thermal`（`wired_thermal_remove` / `wired_chg_curr` 的来源），内核也没有 `mca_strategy_quickchg`。这些是 MCA 驱动运行时 sysfs 节点，K70 走高通 `qcom-battery` + `xm_battmngr` 路线，本机不存在这些节点。**不是 bug，模块已优雅降级。**

### 新增产物

- `module/dtbo/8550/vermeer.avb`：从真原厂 dtbo 提取的 712 字节 AVB 模板（首 8 字节 = 16 MiB 分区大小，salt `ef8bc780…de3682`），已验证与真实 dtbo 的 footer + vbmeta **逐字节一致**
- `docs/vermeer-dtbo-analysis.md`：完整逆向分析（分区结构、AVB、全部 `xm,*` 属性值、JEITA 分段表、对模块各功能可行性的判定）
- `module/dtbo/stock.list`：预置了 vermeer 那一行，**以注释形式**保留（必须和 `vermeer_os4.tpl` 同时启用，单独加会走到「缺少模板」报错）

### 还没做（需确认后动手）

- `module/dtbo/8550/vermeer_os4.tpl`：把 `xm_battmngr` 的属性写成模板行
- `models.sh` 加 vermeer 条目（`MI=12100`、`VQ=4530`、`V0=3350`、`PW0=120`），并确定 `MX`
- `apply.sh` 支持根节点属性的关机电压写入（现有模板只按节点名匹配）
- 原因：`dtbopatch` 是 arm64 ELF，PC 上无法端到端验证；且原厂已 12.1 A / 58 °C，加多少需先确认电池与充电泵余量

## v8.8.1-k70（2026-11-15）

真机反馈：模块在 K70 上正常安装、机型识别正确，但充电配置页有三个功能显示「本机不支持」。本版补充诊断能力并说明原因。

### 结论：这三个功能 K70 做不了（不是 bug）

| 功能 | 依赖 | K70 现状 |
| --- | --- | --- |
| 解除温控降速 | `xm_power/charger/charger_thermal/wired_thermal_remove` | 节点不存在 |
| 实时充电电流 | `xm_power/charger/charger_thermal/wired_chg_curr` | 节点不存在 |
| 快充断流秒恢复 | 内核模块 `mca_strategy_quickchg` | 不存在 |

判断依据：公版 PPS 在 K70 上能读到 `pd_verifed = 1`，而 PPS 读的是 `/sys/class/qcom-battery/pd_verifed`。这说明 **K70 走的是高通 `qcom-battery` 布局，没有小米 MCA 的 `/sys/class/xm_power` 节点树**。这三个「免重启」功能是直接写 MCA 节点实现的，所以在本机无法实现；模块已优雅降级（守护进程不启动，WebUI 如实显示「本机不支持」）。

不受影响：模块本体、充电记录、WebUI、公版 PPS、低电量延迟关机、dtbo 充电参数。

### 新增

- `tools/k70-nodes.sh`：只读充电节点清单。输出机型/系统、关键目录存在性、11 个候选节点的路径与值、MCA 内核模块、`xm_power` 目录树、`qcom-battery` 全部节点、`Charging_Adapter` 等其它 class 目录、11 个「别名」节点的全盘搜索、dmesg 线索，最后给出结论并判定本机属于哪种充电框架布局
- `tools/k70-nodes-readme.md`：使用说明与三种可能结果
- 支持 `MCB_SYSROOT` 环境变量指向假根目录，方便在 PC 上离线验证脚本

### 待确认

如果 `k70-nodes.sh` 第 7 节（别名节点搜索）在真机上搜到了等价节点，说明可以补适配；届时按报告里的实际路径补 `tr.sh` / `cc.sh` 即可。目前没有真机节点数据，不做猜测性写入。

## v8.8.0-k70（2026-11-15）

本仓库是衍生分支，基于上游 [`aichiyunan/Xiaomi-charge-boost`](https://github.com/aichiyunan/Xiaomi-charge-boost) v8.7.3，目标是把**红米 K70 系列**（骁龙 SM8550 / SM8650）纳入支持范围。

### 新增机型

| 机型 | 代号 | 处理器 | 适配方式 |
| --- | --- | --- | --- |
| 红米 K70（同 POCO F6 Pro） | `vermeer` | SM8550 骁龙 8 Gen 2 | 通用模式（暂无原厂 dtbo 模板） |
| 红米 K70 Pro | `manet` | SM8650 骁龙 8 Gen 3 | 通用模式（暂无原厂 dtbo 模板） |

- 处理器校验放开到 SM8550 / SM8650，这两款处理器不再提示「非适配机型」直接退出安装
- `vermeer` / `manet` 加入机型识别表：刷入页与 WebUI 直接显示「REDMI K70 / REDMI K70 Pro」，不再只显示系统通用名
- 红米 K70E（`duchamp`）、红米 K70 至尊版（`rothko`，同小米 14T Pro）是联发科天玑平台，仍按上游策略提示「非适配机型」并退出安装

### dtbo 行为（重要）

- 8550 / 8650 没有 `dtbo/8550/`、`dtbo/8650/` 模板目录，也不在 `stock.list` 里，所以一律走 `TPL=auto` 逐项比对：拿全部已收录模板试跑本机原厂 dtbo，只写与原厂值吻合的项，一项都不吻合就报错退出、分区不改动
- 这两款处理器没有 `<代号>.avb` 原厂 AVB 模板，借用通用模板重算 AVB 哈希。解锁 BL 的设备可以正常用；**想锁回 BL 之前必须先卸载模块还原原厂 dtbo**
- 因为没有原厂模板，刷入时 dtbo 三步（快充电流 / 断充温度 / 关机电压）默认都选「不修改」，保证第一次刷入一定能装上模块本体；想试逐项比对可以在第 1 步选第 2 项，失败会退出安装但分区不改动
- 不依赖机型模板、只要节点存在就会生效的项：`drop_fv_cycle` 循环降压关闭、`drop_fcc_para` 循环降流门槛、`quick_chg_fv_hys` 还原，以及 WebUI 的满充截止电压（`dtbofv` 直接读本机 dtbo 实际值生成规则）
- 需要模板里有对应节点行（逐项比对吻合才写）的项：快充电流、断充温度、关机电压

### 新增工具

- `tools/k70-probe.sh`：在已 root 的红米 K70 上运行，**只读不写**，导出 `dtbo.img`、DT 节点清单、AVB 尾部（salt / digest）和现成的 `stock.list` 行，用来补齐真正的原厂模板。用法见 [`tools/k70-probe-readme.md`](tools/k70-probe-readme.md)
- `tools/ftd-parse.py`：PC 端解析同一个 dtbo，`--emit-tpl` / `--emit-avb` 生成模板草稿

### 未完成（需要真机 dtbo）

- 红米 K70 / K70 Pro 的原厂 `dtbo/8550/<代号>_os*.tpl`、`dtbo/8650/<代号>_os*.tpl` 与 `<代号>.avb` 还没有。这些必须从真机原厂镜像生成，不能凭空编造，否则会写坏分区
- 拿到 `tools/k70-probe.sh` 的输出后即可补全；补全后这两款机型升级为完整模式（电流 / 温度 / 关机电压都能改）

### 仓库维护

- 新增 `.gitattributes`（`* text=auto eol=lf`）：仓库里全是安卓 shell 脚本，工作区若被 Windows 的 `core.autocrlf` 转成 CRLF，`sh` 解析会直接坏掉（heredoc、`case` 分支都会失效，打出来的 zip 也是废的）。已把现有 64 个文本文件统一成 LF
- 新增 `tools/build-zip.py`，刷入包可以一条命令复现，并自带条目校验（关键文件齐全、无反斜杠、无 `./` 前缀、zip 完整）
- 关于 `<代号>.avb` 的一个实测结论：712 字节模板 = `[8 字节 dtbo 分区大小(大端 u64)][64 字节 AVB footer][vbmeta]`，仓库现有 15 个模板的这 8 字节正好是 8 / 18 / 22 MiB；而 **15 个模板的 salt 各不相同**，所以 salt 确实是按机型走的，不能拿别的机型的模板顶替 —— 这也正是 K70 必须从真机取的原厂材料

## v8.7.3（2026-11-14）

- 修复部分系统（如 ColorOS 移植包）刷入失败：「mkdir: can't create directory '/': Invalid argument」。这类系统上 mkdir("/") 返回 EINVAL，`mkdir -p` 从根目录逐级创建时直接失败，导致 dtbo 数据目录被判为不可写。所有用到 `mkdir -p` 的脚本改为跳过已存在的目录、只创建缺的那一级
- 其它功能与 v8.7.2 相同

刷入包：[`releases/Micharge-boost_v8.7.3.zip`](releases/Micharge-boost_v8.7.3.zip)　md5：`795353b6201b32d00a6ce5e2f3f532b5`

## v8.7.2（2026-11-14）

合并 v8.7.0 / v8.7.1 / v8.7.2 的全部改动（相比 v8.6.5）。

### 新机型适配（6.12 / 6.18 内核骁龙机型）

dtbo 模板按处理器代号分目录：

| 模板目录 | 机型（代号） | 原厂快充电流 |
| --- | --- | --- |
| `dtbo/8750/`（骁龙8至尊版） | 小米15 dada、小米15 Pro haotian、红米K80 Pro miro、红米K90 annibale、红米K90至尊版 warsaw | 原有机型 |
| `dtbo/8850/`（6.12） | 小米17 pudding、小米17 Max byron、红米K90 Pro Max myron、红米K100 Pro athens、红米K100 Pro Max songyuan | 18.4A |
| `dtbo/8850/`（6.12） | 小米17 Pro pandora、小米17 Pro Max popsicle | 18A |
| `dtbo/8850/`（6.12） | 小米17 Ultra nezha | 15.6A |
| `dtbo/8950/`（6.18） | 小米18 Pro hongkong | 18.2A |
| `dtbo/8975/`（6.18） | 小米18 Pro Max madrid | 18A |

- 新机型模板由官方 OS4 卡刷包里的原厂 dtbo 生成，电流上限 20.5A；新机型暂不提供私有协议可选功率档
- 补红米K90至尊版 OS4.0.8 模板（warsaw_os4c），60 项全部可写
- 6.12 起 dtbo 有多个内容相同的 entry：新增 dtbomulti 逐个 entry 打补丁并重算 AVB 哈希（与原厂一致）
- real_curr_max / curr_monitor_current 保持原厂差值，non_mi_pps_max_curr 跟随所选电流；quick_charge 的 max_power 改为可选
- 屏幕超频 165Hz、高刷切换仍只限小米15；其它机型刷入时不出现超频选项，WebUI 也隐藏
- 小米15 / K90 / K90至尊版的写入结果与旧版逐字节一致

### 刷入校验

- 先校验品牌：非小米 / 红米机型退出安装。按底包判断，依次看机型代号、HyperOS 底包版本、底包指纹，最后才看品牌属性，移植包（如 ColorOS）不会被误判；POCO 放行
- 再校验处理器：只适配骁龙 SM8750 / SM8850 / SM8950 / SM8975，其它处理器提示「非适配机型」后退出安装；天玑、玄戒不做适配
- 内核版本只识别显示，不拦截；刷入页显示「处理器 / 内核」
- 同处理器的未收录机型按通用模式安装（dtbo 逐项比对，只写吻合的项）
- dtbo 刷入失败直接退出安装：模块不刷入，充电监测软件也不装；dtbo 全部选「不修改」不算失败
- 充电监测软件照常可选，但只在 dtbo 刷入成功之后安装

### dtbo 写入

- 数据目录不可写时显示真实报错与诊断信息（属主、SELinux 标签、属性、剩余空间），路径上有同名文件会自动挪开

- [`releases/Micharge-boost_v8.7.2.zip`](releases/Micharge-boost_v8.7.2.zip)　md5 `d362de42f8c4b095c1ace87c922f4fb9`

## v8.6.5（2026-11-14）

本版起只发布 Micharge-boost 一个刷入包（Mi8Elite 专版停止更新）。

- WebUI「充电配置」页调整：「解除温控降速」移到 DTBO 配置正下方，去掉实验性标；「实时充电电流」连同断充温控墙移入「实验性功能」区（排在快充断流秒恢复之后），标题加实验性标
- 新增「充电泵过压放宽」（仅小米15，WebUI → DTBO 配置）：sc8585 电池过压 4700→4750mV、告警 4650→4700mV，只放宽 50mV、不关闭；用于提高满充截止电压后避免电荷泵提前触发 CpVbatOvp 来回跳
- dtbo 原版备份、写入参数、模板按 A/B 槽位分开保存，备哪个槽只还哪个槽；旧版单份备份按写入记录自动归槽，无法确认归属的隔离保留为 stock.unclaimed.img，绝不删除
- 写入校验失败自动回滚：先回写入前的分区内容，不行再回本槽原版备份；回滚也失败时明确提示「请勿重启，先手动刷回原厂 dtbo」
- 写入记录损坏时状态显示「无法确认分区状态」，不再误删备份；分区被 OTA 刷新后旧备份改名 .old.img 保留
- 高刷切换：残留锁自动接管、失败冷却后可重试，兼容 165.00 / 165.000000 等档位格式，逐级切换间隔改为 280ms
- 日志时间在部分系统 date 不可用时改用 toybox date

- [`releases/Micharge-boost_v8.6.5.zip`](releases/Micharge-boost_v8.6.5.zip)　md5 `dcd4fba8542d6afe910025ec320d2d0c`

## v8.6.4（2026-11-01）

两个刷入包改动相同，刷入区分沿用 v8.6.0：Mi8Elite 为五款机型专版（刷入校验机型），Micharge 为通用版（不校验机型，dtbo 逐项比对）。

- 新增满充截止电压调节（WebUI → DTBO 配置）：带开关，默认关闭并置灰，不改原厂；打开后可在 4490–4650mV 调整，默认显示本机原厂值（从本机 dtbo 读取，各机型不同）
- 满充截止电压按本机 dtbo 实际值平移有线 FFC 相关电压（quick_charge / gbl / jeita_para_ffc 等），不超过设定值；调高时 FFC 过压阈值同步上调，调低时保持原厂；无线充电参数不改
- WebUI 新增「修改内核关机电压」开关，关闭时保持原厂并置灰防误触
- WebUI 各项默认显示本机原厂值，等于原厂值的项不写入
- 去掉 quick_chg_fv_hys 开关，固定原厂值 1（旧版改成 80 的，重新写入时自动改回 1）
- 刷入流程与 v8.6.3 相同；刷入时选「不修改关机电压」，低电量延迟关机默认按本机原厂关机电压
- 修复：关机电压未修改时，低电量延迟关机的电压下限读取错误

注意：小米15 充电泵过压告警为 4650mV，满充截止电压设到 4650mV 时请留意是否提前断充。

- [`releases/Mi8Elite-charge-boost_v8.6.4.zip`](releases/Mi8Elite-charge-boost_v8.6.4.zip)　md5 `0f2869aae8bbf10fc5418607b6837bea`
- [`releases/Micharge-boost_v8.6.4.zip`](releases/Micharge-boost_v8.6.4.zip)　md5 `9b8a77d093945524faee23f6901ae7a2`

## v8.6.3（2026-10-22）

- Mi8Elite 专版：去掉 dtbo 整包哈希校验，改为「机型校验 + 逐项比对」。仍只允许五款已适配机型刷入；当前 dtbo 是已收录原厂镜像时按机型模板写入，不是（官改包、新版本底包等）时自动备份当前分区并逐项比对原厂值，只写吻合的项，不再弹「原厂镜像校验未通过」
- Micharge 通用版：功能与 v8.6.2 相同，仅同步版本号

- [`releases/Mi8Elite-charge-boost_v8.6.3.zip`](releases/Mi8Elite-charge-boost_v8.6.3.zip)　md5 `8c772ffe3a60f41ea2a85fcc6b8305ef`
- [`releases/Micharge-boost_v8.6.3.zip`](releases/Micharge-boost_v8.6.3.zip)　md5 `d6df1b747eab69ab6a477d49dfc17f5d`

## v8.6.2（2026-10-21）

两个刷入包改动相同，刷入区分沿用 v8.6.0：Mi8Elite 为五款机型专版（刷入校验机型），Micharge 为通用版（不校验机型，dtbo 逐项比对）。

- 关闭循环降压：DTBO 修改时把 drop_fv_cycle 三处（快充 mca_strategy_quick_charge、buck 充电 mca_strategy_buckchg_class、电量计 strategy-fg）改为 0，所有机型都改；OS3 原厂为 301（循环 301 次后降截止电压），OS4 原厂已是 0
- 关闭循环降流：drop_fcc_para 的循环门槛全部改为 65535（永不触发），降流值不动。已收录三种原厂布局：小米15 系列 400/800/65535 三档、红米K90 300/400/800/65535 四档、红米K90至尊版 300/800/65535 三档；其它布局保持本机原样
- 节点不存在时自动跳过；卸载模块还原原厂 dtbo 即恢复

- [`releases/Mi8Elite-charge-boost_v8.6.2.zip`](releases/Mi8Elite-charge-boost_v8.6.2.zip)　md5 `1e96a7db2a847c7559ef71150ddbd002`
- [`releases/Micharge-boost_v8.6.2.zip`](releases/Micharge-boost_v8.6.2.zip)　md5 `1758a13a991cda717c1d5e2bbcada7ec`

## v8.6.1（2026-10-21）

两个刷入包改动相同，刷入区分沿用 v8.6.0：Mi8Elite 为五款机型专版（刷入校验机型），Micharge 为通用版（不校验机型，dtbo 逐项比对）。

- 内核关机电压改为只给 2800mV 一档（另可选不修改），不再按原厂值给两档
- 新增双电芯显示：识别小米 xm_power 主/副电量计和 qcom-battery fg1/fg2（如小米平板 8 Pro），WebUI 分别显示每节电芯的电压、电流、QMAX
- 输入电流读不到 input_current_now 时改读 ibus_total；读取 power_max 用于电池简称
- 电池名过长时显示简称（设计容量mah_标称功率w）
- WebUI 首页卡片防止长文字撑破布局
- 内置充电监测 App 更新到 v5.9

- [`releases/Mi8Elite-charge-boost_v8.6.1.zip`](releases/Mi8Elite-charge-boost_v8.6.1.zip)　md5 `80c7e9f43d321a554a9881b5db82b2b8`
- [`releases/Micharge-boost_v8.6.1.zip`](releases/Micharge-boost_v8.6.1.zip)　md5 `a70cca68478f30b3e14721d0548cc93d`

## v8.6.0（2026-10-20）

本版起分两个刷入包，功能相同，区别只在机型适配：

| 刷入包 | 适用 | 区别 |
| --- | --- | --- |
| `Mi8Elite-charge-boost_v8.6.0.zip` | 小米15、小米15 Pro、红米K80 Pro、红米K90、红米K90至尊版 | 机型专版：刷入先校验机型，其它机型直接拒绝；dtbo 按收录的原厂镜像整包校验，官改/未收录镜像可选「以当前镜像修改刷入」 |
| `Micharge-boost_v8.6.0.zip` | 上面五款 + 其它带原厂 MCA 快充的小米/红米机型 | 通用版：不校验机型，五款已适配机型照常用表内参数；其它机型通用安装，dtbo 逐项比对原厂值只写吻合的项，FFC 截止电压保持本机原厂 |

五款已适配机型两个包都能刷，想要严格校验选 Mi8Elite，其它机型只能刷 Micharge。

更新内容（两包共有）：
- 「快充断流秒恢复」不再限小米15，所有带原厂 MCA 快充驱动（mca_strategy_quickchg）的机型都能开；挂载点自检不过就不触发
- WebUI 对应提示和「本机不支持」判断同步修改

- [`releases/Mi8Elite-charge-boost_v8.6.0.zip`](releases/Mi8Elite-charge-boost_v8.6.0.zip)　md5 `bc56a481cb696bd0746c8c4043f07a69`
- [`releases/Micharge-boost_v8.6.0.zip`](releases/Micharge-boost_v8.6.0.zip)　md5 `177c294f1913891a2b113d5560cad4c0`

## v8.5.9（2026-10-20）

- 取消机型校验：已适配机型照常用表内参数，其它机型按通用模式安装
- 通用模式和未收录的 dtbo 镜像改为逐项比对：对照已收录机型的原厂值，只写吻合的项，快充表节点整组判断，FFC 截止电压保持本机原厂；不吻合或不存在的项列出并跳过
- 当前 dtbo 是别的机型原厂镜像时只提示，不再拒绝写入
- 去掉「原厂镜像校验未通过」时的手动选择，统一走逐项比对

刷入包：[`releases/Micharge-boost_v8.5.9.zip`](releases/Micharge-boost_v8.5.9.zip)　md5 `f52d523f04470d55c98f8dd88e751357`

## v8.5.8（2026-10-19，含 v8.5.7 的改动）

- 新增「快充断流秒恢复」（仅小米15，默认关闭）：内置 mi_qc_retry.ko，快充停止后约 0.5 秒让原厂驱动重新判断进快充，不改电流、电压和保护阈值；WebUI 可看停充 / 已恢复次数和运行记录
- DTBO 修改新增 quick_chg_fv_hys 开关：打开写入 80，关闭写回原厂 1（默认）；本机 dtbo 没有该属性时跳过。小米15 模板不再默认写 80
- 私有协议开关、状态显示同步支持 fv_hys

刷入包：[`releases/Mi8Elite-charge-boost_v8.5.8.zip`](releases/Mi8Elite-charge-boost_v8.5.8.zip)　md5 `b9761c2d2fe5e3a74b8154eada45ac8c`

## v8.5.6（2026-10-18）

- 机型名识别改为 vendor / odm 优先：移植包把 system 机型名改成「Xiaomi for arm64」等通用值时，也能显示真实机型；都读不到时按机型代号显示
- 底包显示规则调整：system、vendor、odm 都是 HyperOS / MIUI 时不显示底包，只有识别到移植系统才显示
- 内置充电监测 App 更新

刷入包：[`releases/Mi8Elite-charge-boost_v8.5.6.zip`](releases/Mi8Elite-charge-boost_v8.5.6.zip)　md5 `d852725c39e3c2e2f02265532878e2d9`

## v8.5.5（2026-10-17，含 v8.5.4 的改动）

- 低电量延迟关机：设定电压的下限改为 DTBO 内核关机电压（已修改用修改值，未修改用本机原厂值），低于它的设定不再生效；滑块步进改为 10mV
- 实时充电电流：未开启时电流上限、断充温控墙、按温度限流等选项锁定变灰，层级更清楚
- 修正剩余容量（RM）/ charge_counter 的单位换算，部分机型显示的 mAh 不再偏大 1000 倍
- 内置充电监测 App 更新

刷入包：[`releases/Mi8Elite-charge-boost_v8.5.5.zip`](releases/Mi8Elite-charge-boost_v8.5.5.zip)　md5 `09109eeae153c50d056d63344a400c5d`

## v8.5.3（2026-10-16，含 v8.5.0–v8.5.2 的改动）

- 公版 PPS 解锁改为内置 FreePPS v1.7.0（Seyud / 酷安@瓦力喀，GPL-3.0），只改了路径常量，附带许可证、声明、补丁和修改后的源码
- 已安装并启用 FreePPS 模块时，内置 FreePPS 自动让出，停用或卸载后恢复
- 内置 FreePPS 无法运行时改用 shell 兜底
- WebUI 的 PPS 页新增「守护方式」显示；金标动画由 FreePPS 对公版头自动处理，去掉手动开关
- 原装头握手重试可与公版 PPS 解锁同时开启
- 充放电日志页新增充电 / 放电切换
- 内置充电监测 v5.5

刷入包：[`releases/Mi8Elite-charge-boost_v8.5.3.zip`](releases/Mi8Elite-charge-boost_v8.5.3.zip)　md5 `2549a1b955a91e789910775a73bf2426`

## v8.4.9（2026-10-16）

- 打包名改为 `Mi8Elite-charge-boost`
- 新增多机型适配：小米15 Pro（haotian）、红米K80 Pro（miro）、红米K90（annibale）、红米K90至尊版（warsaw），连同小米15（dada）共 5 款；安装时按底包属性识别机型，模块名随机型显示
- 各机型独立 dtbo 模板和原厂参数，按原厂镜像哈希自动选模板
- 其它机型的快充电流可选原厂值或模块上限（K80 Pro 22A，其余 20.5A）
- 关机电压选项按原厂值往下给两档：K90 / K90至尊版为 2700 / 2800mV
- 私有协议功率档位按机型：小米15 / 15 Pro 100/120W，K90 系列 120W，K80 Pro 原厂已 120W 不提供
- 屏幕超频与高刷切换仅小米15
- 无 MCA 电流节点的机型，实时充电电流守护不启动，WebUI 显示不支持
- WebUI 按机型显示电流上限、原厂功率和超频入口
- 内置充电监测 v5.1

刷入包：[`releases/Mi8Elite-charge-boost_v8.4.9.zip`](releases/Mi8Elite-charge-boost_v8.4.9.zip)　md5 `6b23ac841c21b648e43ae967c7311d6c`

## v8.4.8（2026-10-15）

- 新增放电日志：拔掉充电器后记录电量、电压、电流、功率、温度，结束时汇总平均/峰值功率和最高温
- 放电日志保留 15 次、20MB；日志管理页合并为「充放电日志管理」
- 内置充电监测 v5.0

刷入包：[`releases/小米15充电加速_v8.4.8.zip`](releases/小米15充电加速_v8.4.8.zip)　md5 `ab18b672a700f844941160e2a697ad69`

## v8.4.7（2026-10-15）

- 低电量延迟关机重写：完全屏蔽小米 30 秒关机倒计时，电压连续 3 次低于设定值才直接内核关机
- 卸载时还原倒计时开关
- 内置充电监测 v4.9

刷入包：[`releases/小米15充电加速_v8.4.7.zip`](releases/小米15充电加速_v8.4.7.zip)　md5 `f6fb570d373d73ddb661c2ad50679de1`

## v8.4.6（2026-10-15）

- WebUI 细节调整
- 内置充电监测 v4.8

刷入包：[`releases/小米15充电加速_v8.4.6.zip`](releases/小米15充电加速_v8.4.6.zip)　md5 `32d42b03d8e8d8ea1f0f6b4636b773f4`

## v8.4.5（2026-10-15）

- WebUI 细节调整
- 内置充电监测 v4.7

刷入包：[`releases/小米15充电加速_v8.4.5.zip`](releases/小米15充电加速_v8.4.5.zip)　md5 `39910bbd529ac90277f21537ba0d5aa9`

## v8.4.4（2026-10-15）

- 读取脚本与 WebUI 小修
- 内置充电监测 v4.6

刷入包：[`releases/小米15充电加速_v8.4.4.zip`](releases/小米15充电加速_v8.4.4.zip)　md5 `f40e3d39a85647b636bd4a749a81138f`

## v8.4.3（2026-10-14）

- 公版 PPS 守护按充电头区分：公版头（SVID 0000）充电中被清 0 立即锁回 1，小米原装头（2717）完全不碰
- 内置充电监测 v4.5

刷入包：[`releases/小米15充电加速_v8.4.3.zip`](releases/小米15充电加速_v8.4.3.zip)　md5 `65766ae54a2b32226db371b765d23a7b`

## v8.4.2（2026-10-14）

- 新增「原装头握手失败自动重试」（实验性，默认关）：插入 20 秒仍未进快充时暂停再恢复充电，每次插入最多 2 次
- 实时电流插入 20 秒内不写节点，让协议认证先完成
- 拔出小米原装头后 pd_verifed 保持 0，不干扰私有协议认证
- 内置充电监测 v4.4

刷入包：[`releases/小米15充电加速_v8.4.2.zip`](releases/小米15充电加速_v8.4.2.zip)　md5 `7a543e27c647542ab48528bc26333ba4`

## v8.4.1（2026-10-14）

- 断充温度设置增加已保存提示
- 内置充电监测 v4.3

刷入包：[`releases/小米15充电加速_v8.4.1.zip`](releases/小米15充电加速_v8.4.1.zip)　md5 `6fe304407310f606ae25d26f1a372887`

## v8.4.0（2026-10-14）

- 断充温度上限跟随 DTBO 写入的满速/断充温度
- 内置充电监测 v4.2

刷入包：[`releases/小米15充电加速_v8.4.0.zip`](releases/小米15充电加速_v8.4.0.zip)　md5 `d95d714055117eee152eb46b09125465`

## v8.3.9（2026-10-14）

- 移除旧的软断充功能，升级时自动清理旧配置并恢复充电
- 实时电流加入按温度限流（两档）和断充温度：到达即停充，降 3°C 恢复
- 内置充电监测 v4.1

刷入包：[`releases/小米15充电加速_v8.3.9.zip`](releases/小米15充电加速_v8.3.9.zip)　md5 `3965753ad5b791567b6c79b21a325e0c`

## v8.3.8（2026-10-14）

- 充电中调节电流改为拔出充电器 3 秒后生效，未充电时立即保存
- 内置充电监测 v4.0

刷入包：[`releases/小米15充电加速_v8.3.8.zip`](releases/小米15充电加速_v8.3.8.zip)　md5 `9a9cc4fe346c6c116d64a029e1fe54d8`

## v8.3.7（2026-10-14）

- WebUI 细节调整
- 内置充电监测 v3.9

刷入包：[`releases/小米15充电加速_v8.3.7.zip`](releases/小米15充电加速_v8.3.7.zip)　md5 `93eeb187c05b83deba9cde8c6c5902ee`

## v8.3.6（2026-10-14）

- 实时充电电流上限跟随 DTBO 已写入的快充电流（未修改按原厂 15500mA）
- 内置充电监测 v3.8

刷入包：[`releases/小米15充电加速_v8.3.6.zip`](releases/小米15充电加速_v8.3.6.zip)　md5 `f1f837c3c64614c517d3ba0e6b00e665`

## v8.3.5（2026-10-14）

- 实时充电电流说明文案优化
- 内置充电监测 v3.7

刷入包：[`releases/小米15充电加速_v8.3.5.zip`](releases/小米15充电加速_v8.3.5.zip)　md5 `129df6502dacd00c2434e36b325733db`

## v8.3.4（2026-10-14）

- 新增「实时充电电流」：免重启，充电中拖动即时生效（写 wired_chg_curr），被系统温控改写会自动补写
- 卸载时写回最大值交还系统温控
- 内置充电监测 v3.6

刷入包：[`releases/小米15充电加速_v8.3.4.zip`](releases/小米15充电加速_v8.3.4.zip)　md5 `ecbc5f2a8cdd2852cae47f0cc26d88f8`

## v8.3.3（2026-10-14）

- 内置充电监测 v3.5

刷入包：[`releases/小米15充电加速_v8.3.3.zip`](releases/小米15充电加速_v8.3.3.zip)　md5 `ba2fe8d3ba1d8d1d8a471e0a69fdf16e`

## v8.3.2（2026-10-14）

- 充电曲线支持多次充电首尾相接，去掉中间空白
- 充电记录可按日期筛选

刷入包：[`releases/小米15充电加速_v8.3.2.zip`](releases/小米15充电加速_v8.3.2.zip)　md5 `5b1499538674534ecb6393c0c697601d`

## v8.3.1（2026-10-14）

- 修复多层弹窗返回手势被 WebView 跳过的问题

刷入包：[`releases/小米15充电加速_v8.3.1.zip`](releases/小米15充电加速_v8.3.1.zip)　md5 `2f8a4489bd5b49d11d413cd8f37d3f6a`

## v8.3.0（2026-10-14）

- WebUI 返回手势：先关弹窗、再回监控页，最后才退出
- 内置充电监测 v3.4

刷入包：[`releases/小米15充电加速_v8.3.0.zip`](releases/小米15充电加速_v8.3.0.zip)　md5 `6f7aa61fdfb274722f5605b5725944bc`

## v8.2.9-proto（2026-10-14）

- 测试版：新增小米私有协议功率开关（proto.sh），可写入 100W / 120W 或恢复原厂 90W（参考 K80 Pro 原厂 dtbo），重启生效
- WebUI 增加协议功率选项与修改日志

刷入包：[`releases/小米15充电加速_v8.2.9_协议开关.zip`](releases/小米15充电加速_v8.2.9_协议开关.zip)　md5 `6ef501d407bd7782a8479bc945b38436`

## v8.2.9（2026-10-13）

- 当前 dtbo 不在原厂哈希名单时提示「原厂镜像校验未通过」
- 安装默认不刷入；可选「以当前镜像修改刷入」：备份当前 dtbo 为 stock.img 后直接修改，保留原 AVB salt

刷入包：[`releases/小米15充电加速_v8.2.9.zip`](releases/小米15充电加速_v8.2.9.zip)　md5 `e04f9ab9e357404587f9f93c9e017820`

## v8.2.8（2026-10-13）

- PPS 卡片文案精简

刷入包：[`releases/小米15充电加速_v8.2.8.zip`](releases/小米15充电加速_v8.2.8.zip)　md5 `0710978769dd3d7ebd3bb5a7891cd2d7`

## v8.2.7（2026-10-13）

- 撤回 v8.2.3 的 OS3 专用改动，OS3 与 OS4 统一使用 4530mV / fv_hys 80
- OS3 的 vstep_para 保持原厂

刷入包：[`releases/小米15充电加速_v8.2.7.zip`](releases/小米15充电加速_v8.2.7.zip)　md5 `875193fbf00f99da77693a367ac53f71`

## v8.2.6（2026-10-13）

- 致谢更名为「刷新率APP · 酷安@久保Sama（高刷切换思路）」，安装日志同步致谢
- 内置充电监测 v3.3

刷入包：[`releases/小米15充电加速_v8.2.6.zip`](releases/小米15充电加速_v8.2.6.zip)　md5 `3ade6fdcc628c4051653e22b54cb9f09`

## v8.2.5（2026-10-13）

- 高刷切换的切换过程和内核日志改为折叠
- 内置充电监测 v3.2

刷入包：[`releases/小米15充电加速_v8.2.5.zip`](releases/小米15充电加速_v8.2.5.zip)　md5 `dda3c8f55fcd73def82343efae7f7f9d`

## v8.2.4（2026-10-13）

- WebUI 温控解除 / 软断充运行记录改为折叠

刷入包：[`releases/小米15充电加速_v8.2.4.zip`](releases/小米15充电加速_v8.2.4.zip)　md5 `2ca9595fdb62014a09af041f884695f6`

## v8.2.3（2026-10-13）

- 仅 OS3 旧布局：普通充电截止电压 4530→4500mV、quick_chg_fv_hys 80→1，避开 vbat OVP

刷入包：[`releases/小米15充电加速_v8.2.3.zip`](releases/小米15充电加速_v8.2.3.zip)　md5 `43841ed41d9316f8f1135bbbb328fed4`

## v8.2.2（2026-10-13）

- DTBO 模板微调

刷入包：[`releases/小米15充电加速_v8.2.2.zip`](releases/小米15充电加速_v8.2.2.zip)　md5 `9716bfa23835869062faeb48a31ba448`

## v8.2.1（2026-10-12）

- 充电日志自动记录截止电压 / FFC 相关节点（xm_power、battery 下最多 14 个）

刷入包：[`releases/小米15充电加速_v8.2.1.zip`](releases/小米15充电加速_v8.2.1.zip)　md5 `94d81d8d9276483d0a3d69da6d50593d`

## v8.2.0（2026-10-12）

- 内置充电监测 v3.1（新增公版 PPS 控制中心磁贴）
- 签名不一致时自动卸载旧版再安装

刷入包：[`releases/小米15充电加速_v8.2.0.zip`](releases/小米15充电加速_v8.2.0.zip)　md5 `67bcd5ec32a6e5167864053e4ef66324`

## v8.1.2（2026-10-12）

- 高刷切换页增加致谢：屏幕刷新率 App · 酷安@久保Sama（思路参考）

刷入包：[`releases/小米15充电加速_v8.1.2.zip`](releases/小米15充电加速_v8.1.2.zip)　md5 `3b5249bb86d70f5d2e0ab94094eda221`

## v8.1.1（2026-10-12）

- PPS 运行记录默认折叠
- 模块描述精简为致谢信息
- 实机确认公版 SVID 0000 90W 充电头可放行

刷入包：[`releases/小米15充电加速_v8.1.1.zip`](releases/小米15充电加速_v8.1.1.zip)　md5 `5acd7610941875030635f15497216227`

## v8.1.0（2026-10-12）

- 新增「公版 PPS 解锁」：拔出充电器时写入 pd_verifed=1，让第三方 PPS 充电头走高功率快充
- 检测到已安装 FreePPS 时本项自动停用，避免冲突
- 可选金标动画
- 安装界面与 WebUI 增加 PPS 开关、状态卡片和致谢

刷入包：[`releases/小米15充电加速_v8.1.0.zip`](releases/小米15充电加速_v8.1.0.zip)　md5 `319849af5060cba3bed44f53c5add3b4`

## v8.0.7（2026-10-12）

- 模块正式更名为「小米15充电加速」
- vstep_para 改用新模板（800mV 档位）
- 安装时校验机型，非小米15（dada）直接中止
- 运行日志去重、限速，节点变化才记录快照，日志总量上限 60MB
- WebUI 支持导出 Toast 提示

刷入包：[`releases/小米15充电加速_v8.0.7.zip`](releases/小米15充电加速_v8.0.7.zip)　md5 `1abaa1671341d443c11555a1c8cc9e36`
