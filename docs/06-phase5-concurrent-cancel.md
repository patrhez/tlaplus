# 06. Phase 5（进阶）：用户主动取消 vs 异步重试发奖并发竞态

现实业务中，当 Phase 3/4 的“下单 + 扣库存 + 异步幂等发奖”稳定上线后，产品经理往往会提一个看似极简单的新需求：
> “如果订单还在发奖中（`PENDING`），允许用户点【取消订单】并立刻把库存退回去！”

本阶段用纯 TLA+ 演示为什么**直接本地取消会制造极其隐蔽的资损竞态**，以及支付宝/微信支付/大厂交易系统标准的**下游关单互斥协议（Close-First Linearization Protocol）**是如何从数学上根治这个问题的。

- **有竞态漏洞的版本**：[`specs/05_concurrent_cancel/OrderCancelBug.tla`](../specs/05_concurrent_cancel/OrderCancelBug.tla)
- **关单互斥修复版本**：[`specs/05_concurrent_cancel/OrderCancelFixed.tla`](../specs/05_concurrent_cancel/OrderCancelFixed.tla)

---

## 1. Bug 5A：本地直接取消 `PENDING` 订单（`OrderCancelBug.tla`）

直觉写法很简单：给系统加上一个 `UserCancelDirect(u)` 动作——只要 `orders[u] = "PENDING"`，直接改成 `"CANCELLED"` 并 `stock' = stock + 1`。

运行 TLC：
```bash
make check SPEC=specs/05_concurrent_cancel/OrderCancelBug.tla
```

哪怕在**零网络故障（`faults = 0`）**且**下游已经有完整幂等表**的前提下，TLC 依然在 5 步内（`26` 次生成 / `24` 个不同状态 / 深度 `5`）抓出致命资损：

```text
Error: Invariant NoFreeReward is violated.

State 1: Init                    -> stock = 1, orders["u1"] = "NONE"
State 2: ReserveStock("u1")      -> stock = 0, orders["u1"] = "PENDING"
State 3: SendRewardReq("u1")     -> reqMsgs = {"u1"}（发奖请求已在途！）
State 4: UserCancelDirect("u1")  -> stock = 1, orders["u1"] = "CANCELLED"（本地直接取消并退库存）
State 5: ProcessReward("u1")     -> 下游收到在途请求并执行发奖！
                                    stock = 1, orders["u1"] = "CANCELLED", rewards["u1"] = 1 💥
```

**根本原因**：订单系统和下游发奖系统分属两个独立数据库。订单系统单方面做“取消”决策时，**无法撤回已经在网络里（或已被下游执行）的发奖请求**——两个系统存在**双写脑裂**（订单认为取消了，下游认为发奖成功了）！

---

## 2. 工程级解法：下游关单互斥协议（`OrderCancelFixed.tla`）

要彻底消除双写脑裂，必须让整个分布式链路**只有一个唯一的线性化裁决点（Linearization Point）**——也就是**下游发奖服务的幂等表 `idemResult[u]`**！

### 协议核心 4 条规则
1. **引入中间态 `CANCELLING`（取消中，继续锁住库存）**：
   - 用户点击取消时，订单系统**绝不退库存**，只是把 `orders[u]` 从 `PENDING` 推进到 `CANCELLING`（此时 `ActiveOrders` 依然包含 `CANCELLING`，保证 `StockConservation` 守恒）。
2. **发送关单指令 `CLOSE(orderId)` 给下游**：
   - 订单处于 `CANCELLING` 时，异步循环发送 `CLOSE` RPC（与 `GRANT` 一样支持丢包重试）。
3. **下游单表原子裁决（`idemResult[u]` 只能从 `"NONE"` 写入一次，终身不可变）**：
   - **若 `GRANT` 先到**：原子写入 `"OK"`（发奖）或 `"BIZ_FAIL"`（不发奖）；随后到达的 `CLOSE` 看到已有终态，**拒绝关单**，直接重放原结果（`"OK"` 或 `"BIZ_FAIL"`）。
   - **若 `CLOSE` 先到**：原子写入 **`"CLOSED"`**；随后任何迟到的、重试中的 `GRANT` 请求到达时，看到 `"CLOSED"` **严禁发奖**，直接返回 `"CLOSED"`！
4. **上游无条件服从下游权威裁决**：
   - 即使订单已经是 `CANCELLING`，只要收到下游返回 `"OK"`（说明发奖抢先一步成功），订单必须收敛为 **`COMPLETED`**，绝不退库存（前端提示用户“奖品已发放，无法取消”）；
   - 只有收到下游明确返回 **`"CLOSED"` 或 `"BIZ_FAIL"`**，才能把订单推进为 **`CANCELLED`** 并安全归还库存（`stock' = stock + 1`）！

---

## 3. 实测验证结果

```bash
make check SPEC=specs/05_concurrent_cancel/OrderCancelFixed.tla
```

TLC 输出：
```text
Model checking completed. No error has been found.
10603 states generated, 2873 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 19.
Finished checking temporal properties in 00s
```

在并发下单、用户任意时刻点取消、在途 `GRANT` 与 `CLOSE` 任意乱序竞争、叠加网络丢包（`MaxFaults = 1`）的全部 **2,873 个可达状态**（10,603 次转移）下：
* **7 条 Safety 不变量**（含 `NoOversell`、`NoDuplicateReward`、`StockConservation`、`NoFreeReward`、`IdemConsistentWithRewards`）：**全部通过！**
* **3 条 Liveness 最终一致性性质**（`AllOrdersTerminal`、`EventualAccountingConsistency`、`NoStockLeakEventually`）：**全部通过！**

---

## 4. 全项目 5 个阶段回顾总结

到这里，我们已经用 TLA+ / PlusCal 走完了一个真实分布式交易/营销系统的完整演进闭环：
1. **Phase 1**：并发超卖（`OrderNaive`）→ 原子本地事务（`OrderAtomic`）+ BFS 交互可视化
2. **Phase 2**：分布式超时误回滚白嫖（`OrderTimeoutBug`）+ 无幂等重复发奖（`OrderNoIdemBug`）
3. **Phase 3**：Outbox 重试 + 下游幂等锁定终态 + Fairness 证明 Safety & Liveness（`OrderOutboxRetry`）
4. **Phase 4**：纯 TLA+ 手写状态机对比 PlusCal（`OrderPureTLA`，代码更精简、状态数减半）
5. **Phase 5**：并发用户取消竞态（`OrderCancelBug`）→ 下游关单线性化协议（`OrderCancelFixed`）
