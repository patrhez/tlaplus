# TLA+ 学习路线与项目总览

> 参考教程：[Learn TLA+](https://learntla.com/)
> 核心方法论：**先建直觉模型 → 让 TLC 自动找出反例（Bug Trace）→ 改进系统设计 → 验证安全性与活性**
> 当前进度与跨 Session 交接：见 [`PROGRESS.md`](./PROGRESS.md)

---

## 1. 业务背景与系统边界

我们通过一个贴近真实电商/营销业务的分布式场景来学习 TLA+ 与 PlusCal：

* **订单系统（Order Service）**：负责管理订单创建、本地库存扣减与状态流转。
* **下游发货/发奖系统（Reward / Fulfillment Service）**：独立的远程服务，订单系统通过 RPC 调用它完成发奖，请求携带**幂等键（Idempotency Key，如 `orderId`）**。
* **下游返回语义**：
  1. **明确成功**：发奖成功，推进订单完成。
  2. **明确业务失败**：例如用户风控拦截/不符合发奖资格，下游未发奖，订单系统需要取消订单并**回滚库存**。
  3. **超时 / 未知结果**：请求在路上丢了，或者下游已经发奖成功但回包丢了，上游无法得知真实结果。

---

## 2. 我们要验证的核心性质（Specification）

在动手写流程前，先明确系统“绝不能违背的底线”和“最终必须达成的结果”：

### Safety（安全性 / 不变量：坏事绝对不能发生）
1. **不超卖**：库存永远非负（`stock >= 0`）。
2. **不重复发奖**：同一个幂等键（`orderId`），下游最多只发奖一次。
3. **账实一致（无白嫖资损 & 无库存泄漏）**：
   - 绝不能出现“订单已取消且库存已归还，但下游其实发奖成功了”（资损）。
   - 绝不能出现“库存已被扣减，但既没有发奖、也没有处于处理中/完成态的有效订单”（库存泄漏）。
   - 订单标记为完成（`COMPLETED`）时，下游一定已经成功发奖。

### Liveness（活性 / 最终一致性：好事最终一定会发生）
- 在合理的公平性假设（Fairness，例如网络不会永久断网、后台补偿任务最终会执行）下，每一笔发起的下单请求最终都必须进入终态：
  - 要么订单 `COMPLETED` + 库存已扣 + 下游已发奖（恰好 1 次）；
  - 要么订单 `FAILED/CANCELLED` + 库存未扣/已归还 + 下游未发奖。
  - 不能永久卡死在中间态 `PENDING`。

---

## 3. 分阶段演进计划

| 阶段 | 目录 / 模型 | 核心目标 | 学习到的 TLA+ / PlusCal 概念 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| **Phase 0** | `tools/`, `Makefile`, `docs/` | 搭建命令行 JDK + `tla2tools.jar` 环境，了解 VS Code 插件能力 | `pcal.trans` 翻译、`tlc2.TLC` 检测、`.tla` & `.cfg` 结构 | 已完成 |
| **Phase 1** | `specs/01_naive/` | 理想同步世界 + 并发用户抢库存 → 让 TLC 抓出**超卖 Bug**，并用原子事务修复 | PlusCal 进程（`process`）、标签（Label / 原子边界）、`TypeOK`、不变量、读懂反例 Trace | 已完成 |
| **Phase 2** | `specs/02_network_fault/` | 引入网络丢包、回包丢失（超时未知）、明确业务失败 → 抓出**超时误回滚导致白嫖资损**与**无幂等重复发奖** | 非确定性选择（`either ... or`）、消息队列/网络抽象、Safety 违规分析 | 已完成 |
| **Phase 3** | `specs/03_outbox_retry/` | 落地正确架构：本地事务（扣库存 + `PENDING` 订单）+ 幂等键 + 异步重试/补偿；区分“超时重试”与“明确失败退库存” | Fairness（`fair process`）、时序逻辑（`<>`、`[]`、`~>`）、Liveness 验证 | 已完成 |
| **Phase 4** | `specs/04_pure_tla/` | 将核心模型用**纯 TLA+** 重写一遍，与 PlusCal 自动生成的 TLA+ 对照 | `Init`、`Next`、`UNCHANGED`、状态机数学本质 | 已完成 |
| **Phase 5** | `specs/05_concurrent_cancel/`（可选进阶） | 引入“用户主动取消订单”与“异步补偿重试”并发竞态，验证关单/状态互斥协议 | 复杂并发竞态、协议设计 | 已完成 |

---

## 4. 学习记录索引

- [01-setup-and-tooling.md](./01-setup-and-tooling.md)：命令行工具链配置、常用命令与 VS Code TLA+ 插件功能说明
- [02-phase1-naive-and-atomic.md](./02-phase1-naive-and-atomic.md)：Phase 1 — 并发超卖反例分析、原子事务修复与 PlusCal → TLA+ 翻译对照
- [phase1-bfs-visualizer.html](./phase1-bfs-visualizer.html)：Phase 1 交互式可视化 — 基于本地真实 TLC 输出对比 `OrderNaive` 与 `OrderAtomic` 的完整 BFS 探索过程、FIFO 队列、指纹去重与最短反例路径
- [03-phase2-network-faults.md](./03-phase2-network-faults.md)：Phase 2 — 不可靠网络建模、超时误回滚白嫖资损（`OrderTimeoutBug`）与无幂等重复发奖（`OrderNoIdemBug`）反例剖析
- [04-phase3-outbox-retry.md](./04-phase3-outbox-retry.md)：Phase 3 — 本地事务 + 下游幂等锁定终态 + 异步重试，配合 `fair process` 验证 Safety & Liveness（含无 Fairness 活性违例对照）
- [05-phase4-pure-tla.md](./05-phase4-pure-tla.md)：Phase 4 — 手写纯 TLA+ 状态机（`OrderPureTLA`）与 PlusCal 深度对比（状态数从 801 降至 414）
- [06-phase5-concurrent-cancel.md](./06-phase5-concurrent-cancel.md)：Phase 5 — 用户主动取消 vs 异步重试并发竞态（`OrderCancelBug`）与下游关单线性化协议修复（`OrderCancelFixed`）
- [07-ai-workflow-and-industry-cases.md](./07-ai-workflow-and-industry-cases.md)：实战方法论 — 新系统设计中的「人 + AI + TLA+」5 步工作流、Prompt 模板与业界经典案例（AWS / MongoDB / Confluent / Cosmos DB / PolarDB 等）
