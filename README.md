# MSDF-BP-784

基于 MSDF 双轨有符号数字的 784 → 12 → 10 全连接网络，包含前向传播、反向传播、权重与偏置更新，以及 MNIST 冻结参数评估。每个隐藏神经元使用 98 个 MMA8 和七级加法树。稳态帧周期为 84 拍，参数按 8 位位平面存储。

## 代码入口

- [网络顶层](code/mac_test2/mac_test2.srcs/sources_1/new/bp_784_12_10.v)：`bp_784_12_10_test`，`TRAIN_STEPS=0` 表示连续训练，非零值指定冻结前的训练样本数。
- [共享算子](code/new)：MSDF 加法、乘法、乘加、串并转换及延迟单元。
- [工程测试台](code/mac_test2/mac_test2.srcs/sim_1/new/TB_784_12_10.v)：验证图像预取、重读、写回和 100 张图像的地址回绕。
- [评估脚本](simulation/mnist_accuracy)：独立的 XSim 训练、回测、测试和逐图评分。

## 第四章：两种归约架构对照

[实验代码与复现步骤](simulation/bp_compare/README.md) · [Excel 总表](docs/chapter4-experiments.xlsx) · [Word 总表](docs/chapter4-experiments.docx) · [PDF 总表](docs/chapter4-experiments.pdf) · [章节正文](docs/chapter4-msdf-bp.docx)

第四章使用五组独立的小型网络，对比组合归约与全 MSDF 在线归约。其硬件目标为 XCKU060，与下文的 784 输入工程不同。五组均完成 RTL 验证，四组取得成对布线结果。

## 准备数据

环境：Vivado 2024.2、Node.js 和 PowerShell。仓库不包含 MNIST、生成的 ROM、波形或历史运行目录。将 MNIST 的四个解压后 IDX 文件放在仓库根目录下的 `MNIST/MNIST/raw/`：

```text
train-images-idx3-ubyte
train-labels-idx1-ubyte
t10k-images-idx3-ubyte
t10k-labels-idx1-ubyte
```

784 模式使用原始 28×28 像素，按 `round(pixel * 128 / 255)` 量化。每张图由 8 个 784 位字组成，最高位平面先传，像素 0 对应字的最低位。

## 重建 Vivado 工程

在仓库根目录运行。默认器件为 `xcvu19p-fsva3824-2-e`，需要安装对应的器件支持。脚本只生成工程及 ROM，不会自动综合或生成比特流。

```powershell
node .\simulation\mnist_accuracy\prepare.mjs .\build\rom 100 0 rom784
& 'C:\Xilinx\Vivado\2024.2\bin\vivado.bat' -mode batch -source .\create_project.tcl
```

生成的工程位于 `build/vivado/msdf_bp_784.xpr`。默认加载前 100 张训练图及其标签。[时钟约束](constraints/clock.xdc) 仅指定 10 ns 时钟目标，上板需要按实际硬件补充引脚和 I/O 约束；此目标不等于已完成时序签核。

## 训练与评估

以下两种运行方式使用同步仿真 ROM，不依赖已生成的 Vivado 工程。第一条为小规模流程自检，第二条为四档学习率串行对照，建议分别运行。整网展开可能需要数十 GB 内存。

```powershell
.\simulation\mnist_accuracy\run.ps1 -TrainCount 2 -Epochs 2 -TestCount 3
.\simulation\mnist_accuracy\sweep784.ps1 -TrainCount 100 -Epochs 2 -TestCount 100
```

`LRShift` 为 2、3、4、5 时，学习率分别为 1/4、1/8、1/16、1/32。默认值为 4。输出层使用第 4 个小数位组合前瞻，窗口截止仍未决时导数取 1；隐藏层使用 8 位窗口，未决取 0。这是近似导数策略。

运行目录中，`predictions.csv` 保存十路得分，`samples.csv` 保存逐样本 MSE、饱和率及参数变化，`accuracy.json` 区分在线命中率、冻结训练集回测和独立测试集 Top-1。最高分并列时选择最小类别编号，并单独报告并列率。四档对照生成 `comparison.csv`。小样本自检不能代表全量 MNIST 准确率。