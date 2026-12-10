# TLA+ 实战学习 Demo：订单扣库存与下游幂等发奖

通过一个贴近真实业务的分布式场景（**订单系统本地创建订单 + 扣减库存 + 调用下游发奖系统（带幂等键，含明确业务失败退库存与并发取消）**），结合 [Learn TLA+](https://learntla.com/) 的方法论，从 PlusCal 入门，逐步过渡到手写纯 TLA+，用 TLC 模型检测器系统验证并发与分布式容错设计。

## 快速开始

```bash
# 首次拉取 tla2tools.jar（如本地尚无 tools/tla2tools.jar）
make setup-jar

# 查看已安装的 Java / TLC / PlusCal 版本
make version

# Phase 1: 并发超卖反例 vs 原子事务修复（另可用浏览器打开 docs/phase1-bfs-visualizer.html）
make check SPEC=specs/01_naive/OrderNaive.tla
make check SPEC=specs/01_naive/OrderAtomic.tla

# Phase 2: 分布式超时误回滚资损 vs 无幂等重复发奖（均会触发 TLC 反例）
make check SPEC=specs/02_network_fault/OrderTimeoutBug.tla
make check SPEC=specs/02_network_fault/OrderNoIdemBug.tla

# Phase 3: 本地事务 + 幂等键 + 异步补偿重试（Safety & Liveness 全部通过）
make check SPEC=specs/03_outbox_retry/OrderOutboxRetry.tla

# Phase 4: 纯 TLA+ 手写版本（无需 PlusCal，状态数减少近一半）
make check SPEC=specs/04_pure_tla/OrderPureTLA.tla

# Phase 5: 用户主动取消 vs 异步重试竞态（Bug 复现 vs 下游关单线性化协议修复）
make check SPEC=specs/05_concurrent_cancel/OrderCancelBug.tla
make check SPEC=specs/05_concurrent_cancel/OrderCancelFixed.tla
```

## 项目结构

```text
.
├── AGENTS.md                        # 给新 Session AI 助手的协作约定
├── Makefile                         # PlusCal 翻译、SANY 语法检查、TLC 运行快捷命令
├── tools/
│   └── tla2tools.jar                # TLA+ 工具包（git ignored，可用 make setup-jar 重下）
├── docs/
│   ├── README.md                    # 总学习路线、业务边界、核心性质与文档索引
│   ├── PROGRESS.md                  # 学习进度总览 & 跨 Session 交接文件
│   ├── 01-setup-and-tooling.md      # Phase 0: 工具链与 VS Code 插件指南
│   ├── 02-phase1-naive-and-atomic.md# Phase 1: 并发超卖、原子修复与 PlusCal→TLA+ 对照
│   ├── phase1-bfs-visualizer.html   # Phase 1: 交互式 TLC BFS 状态图可视化
│   ├── 03-phase2-network-faults.md  # Phase 2: 超时误回滚白嫖资损与无幂等重复发奖
│   ├── 04-phase3-outbox-retry.md    # Phase 3: Outbox 重试 + Fairness 验证 Safety & Liveness
│   ├── 05-phase4-pure-tla.md        # Phase 4: 纯 TLA+ 与 PlusCal 深度对比
│   ├── 06-phase5-concurrent-cancel.md # Phase 5: 并发取消竞态与下游关单互斥协议
│   └── 07-ai-workflow-and-industry-cases.md # 实战方法论: AI+TLA+ 工作流与业界案例参考
└── specs/
    ├── 01_naive/                    # Phase 1: OrderNaive & OrderAtomic
    ├── 02_network_fault/            # Phase 2: OrderTimeoutBug & OrderNoIdemBug
    ├── 03_outbox_retry/             # Phase 3: OrderOutboxRetry (+ NoFairness 对照配置)
    ├── 04_pure_tla/                 # Phase 4: OrderPureTLA (纯 TLA+)
    └── 05_concurrent_cancel/        # Phase 5: OrderCancelBug & OrderCancelFixed
```

## 文档入口

- **进度总览 / 跨 Session 交接**：[`docs/PROGRESS.md`](./docs/PROGRESS.md)
- **完整学习路线图与笔记索引**：[`docs/README.md`](./docs/README.md)
- **交互式 BFS 可视化页面**：[`docs/phase1-bfs-visualizer.html`](./docs/phase1-bfs-visualizer.html)
