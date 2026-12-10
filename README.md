<div align="center">

# ⚡ Xiaomi-charge-boost 充电加速 · 红米 K70 适配分支

**小米 / 红米 骁龙系列充电增强模块**

衍生自 [`aichiyunan/Xiaomi-charge-boost`](https://github.com/aichiyunan/Xiaomi-charge-boost) v8.7.3，本分支专注把 **红米 K70 / K70 Pro（`vermeer` / `manet`，SM8550 / SM8650）** 纳入支持

![version](https://img.shields.io/badge/version-v8.9.2--k70-orange)
![k70](https://img.shields.io/badge/Redmi%20K70-vermeer%20%7C%20manet-critical)
![soc](https://img.shields.io/badge/SoC-SM8550%20%7C%20SM8650%20%7C%20SM8750%20%7C%20SM8850%20%7C%20SM8950%20%7C%20SM8975-blue)
![kernel](https://img.shields.io/badge/kernel-5.15%20%7C%206.6%20%7C%206.12%20%7C%206.18-blueviolet)
![root](https://img.shields.io/badge/root-KernelSU%20%7C%20Magisk-green)
![author](https://img.shields.io/badge/author-酷安@鱼楠-red)

</div>

---

## 📦 下载

| 文件 | 说明 |
| --- | --- |
| [`releases/Micharge-boost_v8.9.2-k70.zip`](releases/Micharge-boost_v8.9.2-k70.zip) | 刷入包：已适配机型按模板写入；红米 K70 / K70 Pro 与同处理器其它小米/红米机型按通用模式安装（dtbo 逐项比对） |
| [`module/`](module/) | 模块完整源码 |
| [`tools/`](tools/) | K70 原厂 dtbo 采集工具 + 打包脚本 |
| [`CHANGELOG.md`](CHANGELOG.md) | 全部版本更新日志（v8.0.7 起，历史刷入包在 `releases/`） |

md5：`b398725817e9449b3b4444b712db7b65`（2,090,210 字节）

> 更新渠道：模块已内置 `updateJson`，Magisk / KernelSU 的模块页会提示新版本并可直接下载。清单在 [`update.json`](update.json)，由打包脚本自动生成。

> 打包可复现：`python tools/build-zip.py`（条目用正斜杠、权限按安卓常规、时间戳固定）

---

## 🔧 红米 K70 适配状态

| 机型 | 代号 | 处理器 | 当前状态 |
| --- | --- | --- | --- |
| 红米 K70（同 POCO F6 Pro） | `vermeer` | SM8550 骁龙 8 Gen 2 | ✅ 可刷入（无模板模式）· dtbo 改动已撤回（见下） |
| 红米 K70 Pro | `manet` | SM8650 骁龙 8 Gen 3 | ✅ 可刷入（通用模式）· ⏳ 原厂 dtbo 待解析 |
| 红米 K70E（`duchamp`）、K70 至尊版（`rothko`） | — | 联发科天玑 | ❌ 不做适配，刷入时提示后退出 |

**已生效**：模块本体、充电监测 WebUI、充电记录、公版 PPS 解锁、低电量延迟关机。

### ⚠️ v8.9.0 的 dtbo 温控模板已撤回

真机实测（vermeer / OS4.0.2.0.XNKCNXM / KernelSU）发现：模块的 `dtbomulti` 为了消除"同名节点出现 3 次"的歧义，会把其它 entry 的 phandle 清零再还原；K70 的 57 个 entry 是**异构**的，还原不干净 —— **39/57 个 entry 的 phandle 被打断**。有启动风险，所以模板已删除，**请不要刷 v8.9.0**。

另外实机 `/proc/device-tree` 里**没有** `xm_battmngr`，改 dtbo 那 3 个 entry 是否真的生效尚未确认。

**好消息**：「解除温控降速」不是做不了 —— K70 有 QTI 的运行时节点 `/sys/class/qcom-battery/thermal_remove`（以及 `restrict_cur`、`restrict_chg`、`charging_suspend_battery`），免重启可写，比改 dtbo 安全得多。下一版适配。

### 📄 K70 原厂 dtbo 已从官方固件解析完成

从 `vermeer-ota_full-OS4.0.2.0.XNKCNXM.zip` 提取真原厂 dtbo（16 MiB，sha256 与 payload manifest 一致），完整逆向结果见 [`docs/vermeer-dtbo-analysis.md`](docs/vermeer-dtbo-analysis.md)。

**最重要的一条**：K70 的 dtbo 里 **一个 `mca_*` 节点都没有**，充电配置在 `xm_battmngr` 的 `xm,*` 属性上。所以上游那套模板对 K70 完全不适用，需要另做一套。

原厂值（entry 47/48/49，三份相同）：

| 项 | 原厂值 |
| --- | --- |
| 满速快充电流（15.1–47.9 °C） | **12.1 A** |
| 断充温度 | **58.0 °C** |
| FFC 恒压 / 非 FFC 恒压 | 4530 mV / 4480 mV |
| `fcc-max-ua` / `icl-max-ua` | 12.3 A / 2.8 A |
| 关机电压（本 entry 组） | 3350 mV |

已收录 `module/dtbo/8550/vermeer.avb`（712 字节 AVB 模板，与真实 dtbo 的 footer+vbmeta 逐字节一致）。

**还没做**：`vermeer_os4.tpl`（把 `xm_battmngr` 属性写成模板）+ `models.sh` 机型条目 + 根节点关机电压支持。原因见分析文档。

**dtbo 侧**（当前通用模式，逐项比对）：

- 不依赖机型模板就会写的项：`drop_fv_cycle`（关闭循环降压）、`drop_fcc_para`（循环降流门槛）、`quick_chg_fv_hys` 还原、WebUI 满充截止电压
- 需要模板里存在对应节点行才写的项：快充电流、断充温度、关机电压
- 刷入时这三项的菜单默认都是「不修改」，保证第一次一定能装上模块本体；想试逐项比对可在第 1 步选第 2 项，失败会退出安装但**分区不改动**

### ❌ K70 上用不了的三个功能（硬件框架原因）

充电配置页里「解除温控降速」「实时充电电流」「快充断流秒恢复」会显示**本机不支持**。

这三个功能不是改 dtbo，而是直接读写小米 **MCA 充电框架**的 sysfs 节点：

| 功能 | 需要的节点 / 模块 |
| --- | --- |
| 解除温控降速 | `/sys/class/xm_power/charger/charger_thermal/wired_thermal_remove` |
| 实时充电电流 | `/sys/class/xm_power/charger/charger_thermal/wired_chg_curr` |
| 快充断流秒恢复 | 内核模块 `/sys/module/mca_strategy_quickchg` |

红米 K70 走的是高通 **`qcom-battery`** 布局（所以 PPS 能读到 `pd_verifed`），没有 MCA 的 `/sys/class/xm_power` 节点树，因此这三个功能在本机无法实现。这与 K70 适配无关，也不是 bug —— 模块已正确识别并优雅降级。

想确认/想看有没有别名节点，跑一次诊断（**只读**）：

```sh
su -c 'sh /sdcard/Download/k70-nodes.sh'
```

详见 [`tools/k70-nodes-readme.md`](tools/k70-nodes-readme.md)。

**怎么补完整适配**：在已 root 的 K70 上跑一次采集脚本，把产物提过来即可生成真正的原厂模板：

```sh
su -c 'sh /sdcard/Download/k70-probe.sh'
```

详见 [`tools/k70-probe-readme.md`](tools/k70-probe-readme.md)。脚本**只读，不写任何分区**。

---

## ✨ 功能一览

### 🔋 DTBO 充电参数修改（重启生效）
| 选项 | 可选值 | 说明 |
| --- | --- | --- |
| 快充电流 | 原厂值 / 模块上限 / 不修改 | 小米15 为 15.5A / 20.5A；K80 Pro 上限 22A；6.12 / 6.18 新机型上限 20.5A |
| 满速/断充温度 | 55°C / 不修改 | 设定温度以下满速，超过才停充（原厂 48°C） |
| 内核关机电压 | 2800mV / 不修改 | 电池电压降到 2800mV 才关机 |
| 屏幕超频 | 165Hz / 不超频 | 仅小米15：华星屏添加 132 / 144 / 155 / 165Hz 档位 |

- 模板按处理器代号分目录：`dtbo/8750/`、`dtbo/8850/`、`dtbo/8950/`、`dtbo/8975/`（SM8550 / SM8650 暂无模板目录，走通用模式逐项比对）
- 关闭循环降压与降流：drop_fv_cycle 改 0，drop_fcc_para 循环门槛改 65535
- 刷入前自动按 A/B 槽位备份当前 dtbo 为原厂镜像，卸载模块即还原；写入校验失败自动回滚
- 已收录原厂镜像按机型模板写入；未收录镜像（官改包、新底包）自动备份并逐项比对原厂值，只写吻合的项
- 6.12 起多 entry 的 dtbo 逐个 entry 修改并重算 AVB 哈希，保留原厂签名结构与 salt
- WebUI 可调满充截止电压；小米15 可选充电泵过压放宽 50mV

### 🔌 公版 PPS 解锁
内置 FreePPS v1.7.0（Seyud / 酷安@瓦力喀，GPL-3.0），第三方 PPS 充电头放行高功率快充，小米原装头照常走私有协议。已启用 FreePPS 模块时内置版自动让出。

### 🌡️ 免重启调节
- **温控解除**：关闭有线充电温控降速（`wired_thermal_remove`）
- **私有协议功率**：小米15 / 15 Pro 可切 100W / 120W，K90 系列 120W，K80 Pro 原厂已 120W；6.12 / 6.18 新机型暂不提供
- **实验性功能**：快充断流秒恢复、原装头握手重试、实时充电电流与断充温控墙

### 🪫 低电量延迟关机
电量锁定 2%，屏蔽 0% 关机与 30 秒倒计时，电池电压降到设定值后才关机。

### 🖥️ 高刷切换
仅小米15：WebUI「高刷切换」页一键切换 120 / 132 / 144 / 156 / 165Hz。

### 📊 WebUI 与充电监测
- 实时功率、电流、电压、温度曲线与协议详情
- 双电芯机型分别显示每节电芯的电压、电流、QMAX
- 充电记录、功率与温度极值统计（只在充电时记录）
- 内置 **充电监测 App**（含公版 PPS 控制中心磁贴）

---

## 📱 适用范围

| 处理器 | 内核 | 已适配机型 |
| --- | --- | --- |
| SM8550 骁龙 8 Gen 2 | 5.15 / 6.1 | — 无收录模板，红米 K70 `vermeer` / K70 Pro `manet` 走通用模式 |
| SM8650 骁龙 8 Gen 3 | 5.15 / 6.1 | — 无收录模板，通用模式 |
| SM8750 骁龙8至尊版 | 6.6 | 小米15、小米15 Pro、红米K80 Pro、红米K90、红米K90至尊版 |
| SM8850 第五代骁龙8至尊版 | 6.12 | 小米17、17 Pro、17 Pro Max、17 Ultra、17 Max，红米K90 Pro Max、K100 Pro、K100 Pro Max |
| SM8950 | 6.18 | 小米18 Pro |
| SM8975 | 6.18 | 小米18 Pro Max |

- 刷入时校验：非小米 / 红米机型、非以上六款处理器（含天玑、玄戒）直接退出安装，模块不刷入；内核版本只识别显示
- 以上处理器的其它小米 / 红米机型按通用模式安装，dtbo 逐项比对原厂值，只写吻合的项
- SM8550 / SM8650 目前**没有**已收录的原厂 dtbo 模板与 AVB 模板：能装、能改满充截止电压，但快充电流 / 断充温度 / 关机电压要等原厂 dtbo 采集完成（见上面的 K70 适配状态）
- 天玑、玄戒处理器不做适配（红米 K70E、K70 至尊版属于这一类）
- 小米15 系统：HyperOS OS4.0.0.6 / 7 / 8 / 16 / 19，OS3.0.2 / 301 / 302 / 303 / 305 / 307；支持 ColorOS 16.1 移植包（自动识别官改 dtbo）
- Root：KernelSU / Magisk

---

## 🛠️ 安装

1. 在 KernelSU / Magisk 中选择刷入包安装
2. 按 **音量+** 切换选项，**音量-** 确认，15 秒不操作选默认
3. 确认结果后重启生效；不想重启可在 WebUI 设置里点「启动」

---

## ⚠️ 风险提示

修改 DTBO 与充电参数存在风险，大电流、高温充电会加速电池老化。请确认机型与系统版本后再刷入，作者不对任何损坏负责。

- 刷入前会自动按 A/B 槽备份当前 dtbo，写入校验失败会自动回滚；卸载模块会还原原厂 dtbo
- 红米 K70 / K70 Pro 没有原厂 AVB 模板，借用通用模板重算 AVB 哈希。**解锁 BL 的设备可以正常用；想锁回 BL 之前必须先卸载模块还原原厂 dtbo**
- 通用模式下若逐项比对一项都不吻合，脚本会报错退出而且**不碰分区**，不会写进不可预期的值

---

## 🙏 致谢

- 酷安@低线阻狂魔
- 酷安@花橋桥（PPS 节点）
- [FreePPS](https://github.com/Seyud/FreePPS)（Seyud / 酷安@瓦力喀，GPL-3.0，已内置）
- 酷安@久保Sama / 刷新率 APP（高刷切换思路）
