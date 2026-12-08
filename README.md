# TLA+ 实战学习 Demo：订单扣库存与下游幂等发奖

通过一个贴近真实业务的分布式场景（**订单系统本地创建订单 + 扣减库存 + 调用下游发奖系统（带幂等键）**），结合 [Learn TLA+](https://learntla.com/) 的方法论，从 PlusCal 入门，逐步对比纯 TLA+，用 TLC 模型检测器验证并发与分布式容错设计。

## 快速开始

```bash
# 查看已安装的 Java / TLC / PlusCal 版本
make version

# 运行 Phase 1（有超卖 Bug 的版本，观察 TLC 抓出反例）
make run SPEC=specs/01_naive/OrderNaive.tla

# 运行 Phase 1（原子事务修复版本，全部不变量通过）
make run SPEC=specs/01_naive/OrderAtomic.tla
```

## 项目结构

```text
.
├── AGENTS.md                 # 给新 Session AI 助手的协作约定
├── Makefile                  # PlusCal 翻译、SANY 语法检查、TLC 运行快捷命令
├── tools/
│   └── tla2tools.jar         # TLA+ 工具包（git ignored，可用 make setup-jar 重下）
├── docs/
│   ├── README.md             # 总学习路线、业务边界、核心性质与文档索引
│   ├── PROGRESS.md           # 当前学习进度 & 跨 Session 交接文件（下次继续先看这里）
│   ├── 01-setup-and-tooling.md
│   └── 02-phase1-naive-and-atomic.md
└── specs/
    └── 01_naive/             # Phase 1: 理想同步世界、并发超卖与原子修复
```

## 文档入口

- **继续学习 / 恢复进度**：先看 [`docs/PROGRESS.md`](./docs/PROGRESS.md)
- **完整学习路线图**：[`docs/README.md`](./docs/README.md)
