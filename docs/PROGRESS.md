# 学习进度与跨 Session 交接文档

> **用途**：记录当前学习进展、已敲定的约定以及后续可拓展方向。换新 Session 继续学习时，直接让助手阅读本文件和 [`docs/README.md`](./README.md) 即可无缝衔接。

---

## 1. 当前状态快照

- **最后更新**：2026-12-09
- **当前已完成**：**全部原定 Phase 0 ~ Phase 5 已完成并全部通过本地 TLC 实测验证！**
  - Phase 0：JDK 27 + `tla2tools.jar` + `Makefile` 工具链
  - Phase 1：`OrderNaive`（抓超卖）+ `OrderAtomic`（原子修复）+ 交互式 BFS 可视化（`docs/phase1-bfs-visualizer.html`）
  - Phase 2：`OrderTimeoutBug`（超时误回滚白嫖资损）+ `OrderNoIdemBug`（无幂等重复发奖）
  - Phase 3：`OrderOutboxRetry`（本地事务 + 下游幂等锁定终态 + 异步重试 + `fair process` 双通过 Safety & Liveness，另附无 Fairness 对照配置）
  - Phase 4：`OrderPureTLA`（手写纯 TLA+ 深度对比 PlusCal，状态数从 801 降至 414）
  - Phase 5：`OrderCancelBug`（用户取消 vs 在途发奖竞态）+ `OrderCancelFixed`（下游关单线性化协议，2,873 状态 Safety & Liveness 全通过）
- **下一步可选方向**：
  - 逐篇精读 `docs/03` ~ `docs/06` 并亲自复现各阶段 `make check` 命令；
  - 可选拓展：为 Phase 5 制作可视化交互页面、引入多商品/批量库存、或尝试用 TLC 模拟更大规模并发 / 分布式锁超时场景。

---

## 2. 已敲定的学习偏好与约束

1. **语法路线**：先用 **PlusCal** 建模（Phase 1~3），再手写 **纯 TLA+** 对比（Phase 4~5）。
2. **业务模型要求**：
   - 订单系统负责本地订单创建、库存扣减与状态流转；
   - 下游发奖系统通过远程 RPC 调用，携带**幂等键（Idempotency Key，如 `orderId`）**；
   - 下游完整建模 **3 种结果**：明确成功（`OK`）、明确业务失败（`BIZ_FAIL` → 安全退库存）、超时/未知结果（不可回滚，只能重试/对账）。
3. **运行环境**：
   - JDK：Homebrew OpenJDK 27（`/opt/homebrew/opt/openjdk/bin/java`）
   - TLA+：`tools/tla2tools.jar`（已忽略不入库，新环境运行 `make setup-jar` 一键拉取）
   - 统一通过根目录 `Makefile` 运行：`make translate`、`make parse`、`make check`、`make run SPEC=...`
4. **文档沉淀要求**：每个阶段均保留可复现的反例模型与修复模型，并在 `docs/` 配对详细学习笔记。

---

## 3. 全阶段完成检查清单

- [x] **Phase 0：环境与工具链搭建**
  - `Makefile`、`.gitignore`、`docs/01-setup-and-tooling.md`
- [x] **Phase 1：理想同步世界与并发超卖（`specs/01_naive/`）**
  - `OrderNaive.tla/.cfg`（5 步反例抓出 `NoOversell` 违例，`stock = -1`）
  - `OrderAtomic.tla/.cfg`（9 状态全通过）
  - `docs/02-phase1-naive-and-atomic.md` + `docs/phase1-bfs-visualizer.html`
- [x] **Phase 2：引入网络故障与下游语义（`specs/02_network_fault/`）**
  - `OrderTimeoutBug.tla/.cfg`（5 步反例抓出 `NoFreeReward` 违例，31 生成 / 27 不同状态）
  - `OrderNoIdemBug.tla/.cfg`（9 步反例抓出 `NoDuplicateReward` 违例，248 生成 / 143 不同状态）
  - `docs/03-phase2-network-faults.md`
- [x] **Phase 3：本地事务 + 幂等键 + 异步补偿重试（`specs/03_outbox_retry/`）**
  - `OrderOutboxRetry.tla/.cfg`（1,922 生成 / 801 不同状态 / 深度 19，7 条 Safety + 4 条 Liveness 全通过）
  - `OrderOutboxNoFairness.cfg`（对照配置：复现 Stuttering 导致 `AllOrdersTerminal` 活性违例）
  - `docs/04-phase3-outbox-retry.md`
- [x] **Phase 4：手写纯 TLA+ 对比（`specs/04_pure_tla/`）**
  - `OrderPureTLA.tla/.cfg`（1,019 生成 / 414 不同状态 / 深度 17，7 条 Safety + 3 条 Liveness 全通过）
  - `docs/05-phase4-pure-tla.md`
- [x] **Phase 5（进阶）：用户主动取消 vs 异步重试并发竞态（`specs/05_concurrent_cancel/`）**
  - `OrderCancelBug.tla/.cfg`（零网络故障下 5 步抓出 `NoFreeReward` 竞态资损，26 生成 / 24 不同状态）
  - `OrderCancelFixed.tla/.cfg`（下游关单线性化协议：10,603 生成 / 2,873 不同状态 / 深度 19，7 条 Safety + 3 条 Liveness 全通过）
  - `docs/06-phase5-concurrent-cancel.md`

---

## 4. Session 日志

| 日期 | 阶段 | 本次完成摘要 |
| :--- | :--- | :--- |
| 2026-12-08 ~ 09 | Phase 0 & Phase 1 | 明确业务建模路线；安装 OpenJDK 27 与 `tla2tools.jar`；完成 `OrderNaive`（抓超卖）与 `OrderAtomic`（原子修复）；沉淀 `docs/01`、`docs/02` 与交接文档。 |
| 2026-12-09 | Phase 1 可视化 & Phase 2 ~ 5 全套完结 | 制作基于真实 TLC `-dump dot` 数据的交互式 BFS 可视化页面 `docs/phase1-bfs-visualizer.html`；依次完成 Phase 2（超时回滚资损 + 无幂等重复发奖）、Phase 3（Outbox 异步重试 + Fairness 验证 Safety & Liveness）、Phase 4（纯 TLA+ 手写对比）以及 Phase 5（用户取消并发竞态与下游关单线性化协议），并完成全部学习笔记 `docs/03` ~ `docs/06`。 |
| 2026-12-10 | 实战方法论与业界案例沉淀 | 新增 `docs/07-ai-workflow-and-industry-cases.md`，整理从零设计新系统的「人 + AI + TLA+」5 步工作流、可复用 Prompt 模板，以及 AWS / Marc Brooker / MongoDB / Confluent / Cosmos DB / PolarDB / Elasticsearch / Hillel Wayne 等工业界经典实践案例。 |

---

## 5. 下次新开 Session 可以直接发送的开场白

> 请先阅读 `docs/PROGRESS.md` 和 `docs/README.md`，我看完了 Phase 2~5 的模型和笔记，想针对其中某个细节继续深入探讨/拓展新场景。
