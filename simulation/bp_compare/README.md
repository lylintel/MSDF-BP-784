# 第四章：组合归约与全 MSDF 在线归约的 BP 训练实验

[Excel 汇总表](../../docs/chapter4-experiments.xlsx) · [可编辑 Word 表格](../../docs/chapter4-experiments.docx) · [单页 PDF](../../docs/chapter4-experiments.pdf)

每条连接共用 [MSDF 乘加器](../../code/new/MSDF_MUL_ADD.v)，训练时分时执行前向、反传和更新。参数为 9 位有符号字，缩放因子 128；接口为 8 个正负双轨数位，乘加器内部宽度为 16。两版均采用 Clip ReLU、学习率 1/4 和相同的初值及样本序列。在线前缀和整字舍入并不逐位等价。

| 方案 | 代码 | 归约与调度 |
|---|---|---|
| A 组合归约 | [顶层](bp_train.sv)、[训练层](bp_layer.sv)、[测试台](tb_train.sv) | 同拍合并各路数字，跨拍移位累加，整字量化后启动下一层。 |
| B 全 MSDF 在线归约 | [顶层](online_train.sv)、[训练层](online_layer.sv)、[在线树](online_tree.sv)、[测试台](tb_online.sv) | 数位流在层间传递，反传与部分写回重叠。更新仍保留重放所需的历史数位。 |

## 运行

在仓库根目录打开 PowerShell。仿真使用 Node.js 24、Icarus Verilog（`iverilog` 和 `vvp` 在 PATH），无 npm 依赖。最小自检：

```powershell
Set-Location simulation/bp_compare
node run.mjs test 10-3-1
node compare.mjs test 10-3-1
```

[基线入口](run.mjs) 先生成 A 的结果，[对照入口](compare.mjs) 再按拓扑、种子和学习率选择本地最近的 A 批次，核对向量指纹、逐样本得分与时序。每次运行写入独立的 `runs/` 子目录。切换源码或工具设置后请重新生成 A 和 B。两条命令均可接多个拓扑名，省略拓扑名即按表中顺序运行五组。

| 拓扑 | 训练延迟 A/B（拍） | 连续接收间隔 A/B（拍） | 100 MHz 独立布线 |
|---|---:|---:|---|
| 10-3-1 | 85 / 83 | 86 / 84 | 两版通过 |
| 4-5-3 | 85 / 80 | 86 / 81 | 两版通过 |
| 10-50-1 | 85 / 95 | 86 / 96 | 两版通过 |
| 10-6-3-2 | 127 / 109 | 128 / 110 | 两版通过 |
| 30-30-10-2 | 127 / 124 | 128 / 125 | A 超出 LUT 容量，B 缺完整报告及检查点 |

仅 `4-5-3` 运行 [UCI Iris](https://doi.org/10.24432/C56C76) 分类实验。首次运行由 [整数参考模型](reference.mjs) 通过 `curl` 获取原始数据，可预置于 `runs/iris.data`。实验数据 SHA-256 为 `6f608b71a7317216319b4d27b4d9bc84e6abd734eda7872b71a458569e2656c0`。种子 20261215，分层划分 75/30/45，训练 20 轮并分别按验证误差选模，冻结测试均为 42/45。其余四组仅做 6 次训练及 2 次冻结推理的数值回归。

## 硬件实验

使用 Windows Vivado 2024.2、Kintex UltraScale 器件支持、`xcku060-ffva1156-2-i` 和 [10 ns 约束](clock.xdc)。默认路径为 `C:\Xilinx\Vivado\2024.2\bin\vivado.bat`，可设置 `VIVADO_BAT`。以下在上述目录执行，同一组拓扑须使用相同源代码和约束：

```powershell
node run.mjs synth 10-3-1
node compare.mjs synth 10-3-1
node compare.mjs route 10-3-1
```

[A 综合流程](synth.tcl) 完成后，[B 综合与配对布线流程](compare_hw.tcl) 保留检查点。`route` 使用最近一个有汇总记录的 `compare-synth-*` 批次，校验设计指纹，重新综合 A 并加载 B 检查点。必要时可用 `node compare.mjs synth --resume compare-synth-时间戳` 指定本地已有的综合批次继续未完成项。单次 Vivado 进程限时 4 小时；大规模实验需充足内存并保持系统唤醒。估计频率由布线后建立余量反推，不是实板最高频率。未提供 Vivado 生成目录、波形、DCP、原始日志或数据集。

## 单层时序对照

[对照测试台](tb_reduce_timing.sv) 支持 3、10 和 50 路扇入，示例如下。它比较单层前向的数位到达时间，不代表整网训练延迟。

```powershell
iverilog -g2012 -s tb_reduce_timing "-Ptb_reduce_timing.LANES=50" "-Ptb_reduce_timing.MAC_WIDTH=8" -y ../../code/new -o timing.vvp tb_reduce_timing.sv bp_layer.sv ../../code/mac_test2/mac_test2.srcs/sources_1/new/RELU_MSDF.v
vvp timing.vvp
```

[![50 路点积时序](reduce_timing.png)](reduce_timing.svg)