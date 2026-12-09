# 学习进度与跨 Session 交接文档

> **用途**：记录当前学习进展、已敲定的约定以及下一步的具体计划。换新 Session 继续学习时，直接让助手阅读本文件和 [`docs/README.md`](./README.md) 即可无缝衔接。

---

## 1. 当前状态快照

- **最后更新**：2026-12-09
- **当前已完成**：Phase 0（环境与工具链）、Phase 1（理想同步世界 + 并发超卖反例 + 原子修复）
- **下一步目标**：**Phase 2（`specs/02_network_fault/`）** — 引入不可靠网络、超时未知与下游明确业务失败，用 TLC 抓出“超时误回滚导致白嫖资损”和“无幂等键导致重复发奖”两个经典分布式 Bug。

---

## 2. 已敲定的学习偏好与约束（新 Session 请直接沿用，无需重复确认）

1. **语法路线**：先用 **PlusCal** 建模（便于直觉理解业务流程），每阶段顺带对照自动生成的纯 TLA+；到 **Phase 4** 再手写纯 TLA+ 深入对比两者差异。
2. **业务模型要求**：
   - 订单系统负责本地订单创建、库存扣减与状态流转。
   - 下游发奖系统通过远程 RPC 调用，携带**幂等键（Idempotency Key，如 `orderId`）**。
   - 下游必须建模 **3 种结果**：
     1. **明确成功**（已发奖）
     2. **明确业务失败**（未发奖，如风控/资格不足 → 订单系统需取消订单并**回滚库存**）
     3. **超时 / 未知结果**（请求丢失，或下游已发奖但回包丢失）
3. **运行环境（已就绪）**：
   - JDK：Homebrew OpenJDK 27（`/opt/homebrew/opt/openjdk/bin/java`，keg-only）
   - TLA+：`tools/tla2tools.jar`（TLC 2026.12.06 + `pcal.trans` 1.12）
   - 统一通过根目录 `Makefile` 运行：`make translate`、`make check`、`make run SPEC=...`
4. **文档沉淀要求**：
   - 每个阶段结束后，必须：① 用 `make run` 实测所有 `.tla` 模型（包括故意触发 Bug 的反例模型与修复模型）；② 在 `docs/` 新增该阶段的学习笔记；③ 更新 `docs/README.md` 的阶段状态和本文件 `docs/PROGRESS.md`。

---

## 3. 各阶段检查清单

- [x] **Phase 0：环境与工具链搭建**
  - 产物：`Makefile`、`.gitignore`、`tools/tla2tools.jar`、`docs/01-setup-and-tooling.md`
  - 验证：`make version` 通过（OpenJDK 27 + TLC + PlusCal）
- [x] **Phase 1：理想同步世界与并发超卖（`specs/01_naive/`）**
  - 产物：
    - `specs/01_naive/OrderNaive.tla` + `.cfg`（预期失败：TLC 5 步反例抓出 `NoOversell` 违例，`stock = -1`）
    - `specs/01_naive/OrderAtomic.tla` + `.cfg`（预期通过：9 个不同状态，5 条 Safety 不变量全通过）
    - `docs/02-phase1-naive-and-atomic.md`
    - `docs/phase1-bfs-visualizer.html`（交互式 BFS 状态图可视化，基于真实 TLC `-dump dot` 数据）
- [ ] **Phase 2：引入网络故障与下游语义（`specs/02_network_fault/`）** ← **NEXT**
  - 计划产物：
    1. `OrderTimeoutBug.tla` + `.cfg`：建模请求丢失 / 回包丢失（超时）/ 明确成功 / 明确业务失败；模拟错误直觉“超时后回滚库存并取消订单” → 让 TLC 抓出**资损反例**（下游已发奖，但上游超时误退库存，违背账实一致/无白嫖不变量）。
    2. `OrderNoIdemBug.tla` + `.cfg`：模拟“超时不回滚、改为直接重试”，但下游**未做幂等校验** → 让 TLC 抓出**重复发奖反例**（违背 `NoDuplicateReward`）。
    3. `docs/03-phase2-network-faults.md`：详解非确定性（`either ... or`）、网络消息抽象与两条经典反例 Trace。
- [ ] **Phase 3：工程级正确方案 — 本地事务 + 幂等键 + 异步补偿重试（`specs/03_outbox_retry/`）**
  - 计划内容：
    - 本地事务原子扣库存并写 `PENDING` 订单；
    - 下游用 `idempotencyKey` 持久化去重并缓存终态结果（成功/明确失败）；
    - 超时/未知时绝不回滚库存，由补偿任务带同一个幂等键持续重试；
    - 仅收到明确成功才 `COMPLETED`，仅收到明确业务失败才 `CANCELLED` + 归还库存；
    - 引入 `fair process` 与时序逻辑，同时验证 **Safety（全部不变量）+ Liveness（最终一致性，无永久卡死）**。
- [ ] **Phase 4：手写纯 TLA+ 对比（`specs/04_pure_tla/`）**
  - 计划内容：脱离 PlusCal，手写一份精简版纯 TLA+ 状态机，深度理解 `Init` / `Next` / `UNCHANGED` / `WF_vars` 与 PlusCal 翻译结果的对应关系。
- [ ] **Phase 5（可选进阶）：用户主动取消 vs 异步重试并发竞态（`specs/05_concurrent_cancel/`）**
  - 计划内容：分析“用户点取消退库存”与“补偿任务重试发奖”同时发生时的竞态漏洞，并验证关单/状态互斥方案。

---

## 4. Session 日志

| 日期 | 阶段 | 本次完成摘要 |
| :--- | :--- | :--- |
| 2026-12-08 ~ 09 | Phase 0 & Phase 1 | 明确订单+扣库存+下游幂等发奖（含明确失败退库存）建模路线；安装 OpenJDK 27 与 `tla2tools.jar`；完成 `OrderNaive`（抓超卖）与 `OrderAtomic`（原子修复）；沉淀 `docs/01`、`docs/02` 与交接文档。 |

---

## 5. 下次新开 Session 可以直接发送的开场白

> 请先阅读 `docs/PROGRESS.md` 和 `docs/README.md`，我们继续推进下一阶段（Phase 2：`specs/02_network_fault/`）。
