# 红米 K70（vermeer）原厂 dtbo 逆向分析

> 结论先行：**新固件里确实有充电配置，但它不是上游模块用的那套 `mca_*` 节点，而是 `xm_battmngr` 的 `xm,*` 属性。**
> 这解释了为什么三个「免重启」功能在 K70 上不可用，同时说明 dtbo 充电参数**理论上可以改**，但需要另写一套模板，不能复用上游模板。

## 分析对象

| 项 | 值 |
| --- | --- |
| 固件包 | `vermeer-ota_full-OS4.0.2.0.XNKCNXM.zip`（7.34 GB，完整 OTA） |
| 提取方式 | `payload.bin` → 分区 `dtbo`，XZ 解压 8 段 |
| dtbo 大小 | 16 777 216 字节（16 MiB 分区） |
| 整文件 sha256 | `a65c02784a0d9a0eb2a22cc50b32d672f13951408d965068aef3994789c995d5` |
| manifest 校验 | ✅ 与 payload manifest 记录的 hash 完全一致 |
| DT table magic | `d7b7ab1e` ✅ |
| DT table total_size | 14 726 354 字节 |
| **total_size sha256** | **`af39a8d91175ef8c75ba3b0d75f227a0317bf7247295b899bd9b651869f0ce55`**（`stock.list` 第一列） |
| entry 数 | **57**（多板型合包） |

AVB 尾部：

| 项 | 值 |
| --- | --- |
| footer 位置 | 16 777 152（分区末尾 64 字节） |
| original_image_size | 14 726 354 |
| vbmeta_offset / size | 14 729 216 / 640 |
| algorithm_type | 0（NONE，只存哈希，无签名块） |
| 哈希描述符 | 分区名 `dtbo`，sha256 |
| **salt** | `ef8bc780e7b9bc0b0cb8973b06788023e79cd759261dc1940bce508027de3682` |
| **digest** | `2362d3e857da5e68df993c4cf4636d44021bf988bd0f9562f26141f22c8dfe97` |
| 属性描述符 | `com.android.build.dtbo.fingerprint = Redmi/vermeer/vermeer:13/TKQ1.221114.001/OS4.0.2.0.XNKCNXM:user/release-keys` |

指纹确认这就是 **Redmi K70（vermeer）** 的原厂 dtbo。已生成并收录 AVB 模板：`module/dtbo/8550/vermeer.avb`（712 字节，首 8 字节 = 16777216 分区大小）。

## 关键结论一：没有 `mca_*` 节点

对全部 57 个 entry 做了节点名 + 属性名全量扫描，**0 个** `mca_*` 节点。
上游模块模板依赖的这些东西 K70 一个都没有：

- `mca_strategy_quick_charge`（`div_max_curr` / `div_single_curr` / `batt_para_*` / `ffc_para_*` / `normal_para_*`）
- `mca_quick_charge_batt_para_gbl`
- `mca_buckchg_jeita*`
- `mca_charger_thermal`（`wired_thermal`）
- `strategy-fg`（`vcutoff_*` / `cc_para*` / `dod_para*`）
- `sc8585_master@6e`（充电泵过压）

→ 所以 `dtbo/8750/*.tpl`、`dtbo/8850/*.tpl` 等模板**对 K70 完全不适用**，逐项比对必然一个都匹配不上。这与真机上「逐项比对没有可写入的项」的表现一致。

## 关键结论二：充电配置在 `xm_battmngr`

entry **47 / 48 / 49** 里有节点 `/fragment@50/__overlay__/xm_battmngr`，共 25 个 `xm,*` 属性。三个 entry 内容**完全相同**（同一块板的不同 dtb 变体）。

单元约定：温度 = 0.1 °C；电流 = µA；电压 = µV（虽然属性名里写的是 `-ma` / `-mv`，实际值是 µA / µV）。

| 属性 | 原厂值 | 含义 |
| --- | --- | --- |
| `xm,fcc-max-ua` | 12 300 000 | 最大充电电流 12.3 A |
| `xm,fv-max-uv` | 4 530 000 | 最大浮充电压 4530 mV |
| `xm,fv-max-design-uv` | 9 000 000 | 设计上限（占位） |
| `xm,icl-max-ua` | 2 800 000 | 最大输入电流 2.8 A |
| `xm,ffc_cv` | 4 530 000 | FFC 恒压点 4530 mV |
| `xm,non_ffc_cv` | 4 480 000 | 非 FFC 恒压点 4480 mV |
| `xm,non_ffc_cc` | 3 000 000 | 非 FFC 恒流 3.0 A |
| `xm,non_ffc_iterm` | 200 000 | 截止电流 200 mA |
| `xm,step-chg-enable` | 1 | 步进充电开 |
| `xm,sw-jeita-enable` | 1 | 软件 JEITA 开 |
| `xm,charger-jeita-too-hot` | 580 | **断充温度 58.0 °C** |
| `xm,charger-jeita-too-cold` | −100（0xFFFFFF9C） | 低温截止 −10.0 °C |
| `xm,charger-jeita-hysteresis` | 20, 20 | 回差 2.0 °C / 2.0 °C |
| `xm,charger-jeita-fv-max-mv` | 4 480 000 | JEITA 恒压上限 4480 mV |

### `xm,charger-jeita-fcc-ranges`（电流分段，18 个 u32 = 6 组 `温度下界|温度上界|电流`）

| 温度区间 | 电流 |
| --- | --- |
| −10.0 ~ 0.0 °C | 0.984 A |
| 0.1 ~ 5.0 °C | 1.968 A |
| 5.1 ~ 10.0 °C | 4.92 A |
| 10.1 ~ 15.0 °C | 7.872 A |
| **15.1 ~ 47.9 °C** | **12.1 A** ← 原厂满速 |
| 48.0 ~ 58.0 °C | 4.92 A |

原始值：`0xFFFFFF9C,0,984000, 1,50,1968000, 51,100,4920000, 101,150,7872000, 151,479,12100000, 480,580,4920000`

### `xm,charger-jeita-fv-ranges`（电压分段，同为 6 组）

| 温度区间 | 恒压 |
| --- | --- |
| −10.0 ~ 47.9 °C | 4480 mV |
| 48.0 ~ 58.0 °C | 4100 mV |

原始值：`0xFFFFFF9C,0,4480000, 1,50,4480000, 51,100,4480000, 101,150,4480000, 151,479,4480000, 480,580,4100000`

### 温控降流表（16 档，单位 µA）

| 属性 | 16 档上限 |
| --- | --- |
| `xm,thermal-mitigation` | 3.0, 2.8, 2.6, 2.4, 2.2, 2.1, 2.0, 1.8, 1.6, 1.5, 1.4, 1.2, 1.0, 0.9, 0.8, 0.5 A |
| `xm,thermal-mitigation-icl` | 2.8, 2.7, 2.6, 2.4, 2.2, 2.1, 2.0, 1.8, 1.6, 1.5, 1.4, 1.3, 1.2, 1.1, 0.95, 0.75 A |
| `xm,thermal-mitigation-pd` | 6.0, 5.5, 5.0, 4.5, 4.0, 3.5, 3.0, 2.5, 2.0, 1.5, 1.2 ×5, 1.0, 0.5 A |
| `xm,thermal-mitigation-pd-cp` | 12.3, 9.9, 8.7, 7.9, 6.5, 5.9, 5.45, 4.95, 3.95, 2.97, 2.57, 2.11, 1.88, 1.48, 0.49, 0.29 A |
| `xm,thermal-mitigation-dcp` | 1.5 ×11, 1.4, 1.2, 1.1, 1.1, 1.0 A |
| `xm,thermal-mitigation-qc2` | 1.5 ×5, 1.45, 1.4, 1.35, 1.3, 1.15, 1.1, 1.0, 0.9, 0.85, 0.75, 0.65, 0.5 A |

`xm,charger-jeita-fcc-max-ma` = 121 000 000 —— 与 `xm,fcc-max-ua`（12.3 A）不自洽，疑似厂商笔误或另有单位；**不要把这一项当作电流上限的依据**。

## 关键结论三：关机电压在根节点

`qcom,shutdown-voltage` 共出现 21 次，分布在 4 个 entry 组的 `/fragment@N/__overlay__` 上（该节点就是该板 DTB 的**根节点**，`target = 0xFFFFFFFF`）：

| 值 | entry |
| --- | --- |
| 3200 mV | 0, 1, 2 |
| 3150 mV | 3–8 |
| 3350 mV | 44–52（含带 `xm_battmngr` 的 47/48/49） |
| 3100 mV | 53, 54, 55 |

**待改的 entry 组（47/48/49）原厂关机电压 = 3350 mV**，不是 3000/3050。

## 这对模块意味着什么

| 功能 | 是否可行 | 依据 |
| --- | --- | --- |
| 解除温控降速 | ❌ 不可行 | 需要 `wired_thermal_remove`，dtbo 里没有 `mca_charger_thermal` 节点；这是 MCA 驱动运行时 sysfs，K70 内核没这套 |
| 实时充电电流 | ❌ 不可行 | 需要 `wired_chg_curr`，同上 |
| 快充断流秒恢复 | ❌ 不可行 | 需要内核模块 `mca_strategy_quickchg`，K70 无 |
| dtbo 快充电流 | ⚠️ 可行但需新模板 | 目标是 `xm,charger-jeita-fcc-ranges`（不是 `div_max_curr`） |
| dtbo 断充温度 | ⚠️ 可行但需新模板 | 目标是 `xm,charger-jeita-too-hot` + 两个 ranges 的末组上界 |
| dtbo 满充截止电压 | ⚠️ 可行但需新模板 | 目标是 `xm,ffc_cv` / `xm,charger-jeita-fv-ranges` |
| dtbo 关机电压 | ⚠️ 需改代码 | `qcom,shutdown-voltage` 在**根节点**，现有模板按节点名匹配，根节点无名字 |

## 还没做的（需要决定后再动）

1. `module/dtbo/8550/vermeer_os4.tpl` —— 需要把上面的 `xm_battmngr` 值写成模板行，并把要随菜单变化的数字换成 `{I}` / `{T}` 等占位符
2. `models.sh` 里给 vermeer 加机型条目（`MI=12100`、`VQ=4530`、`V0=3350`、`PW0=120`），并定 `MX`（模块允许上限）
3. `apply.sh` 支持「根节点属性」的关机电压写入（现有模板机制只按节点名匹配）
4. `stock.list` 加这一行（**必须和 tpl 同时加**，否则会走到「缺少模板」报错）：
   ```
   af39a8d91175ef8c75ba3b0d75f227a0317bf7247295b899bd9b651869f0ce55 vermeer vermeer_os4 OS4.0.2.0.XNKCNXM
   ```

### 没做的原因

- `dtbopatch` / `dtbopatch.bin` 是 **arm64 ELF**，只能在设备上跑，PC 上无法端到端验证模板是否真的能打上
- 原厂满速已经是 **12.1 A**、断充 **58.0 °C**，往上加的空间比小米 15 那些机型小得多，`MX` 定多少需要先确认电池与充电泵余量
- 写 dtbo 有变砖风险，需要先明确目标值再动手

## 复现方式

```sh
# 1. 从 OTA 提取 dtbo（纯标准库，不用第三方工具）
python tools/payload_extract.py dtbo      # 需放在固件包同目录，或用仓库里的 payload 提取脚本

# 2. 解析 / 生成 AVB 模板
python ftd-parse.py dtbo.img
python ftd-parse.py dtbo.img --emit-avb vermeer.avb

# 3. 真机上也可用 k70-probe.sh 导出同一份 dtbo 做交叉验证
```