# 04. Phase 3：本地事务 + 幂等键 + 异步补偿重试（Safety & Liveness 双通过）

在 Phase 1 和 Phase 2 亲手抓出**超卖**、**超时误回滚白嫖资损**、**无幂等重复发奖**三大经典 Bug 后，本阶段将正确的工程架构落地为一个完整模型，并首次引入 **Fairness（公平性）** 与 **Liveness（活性 / 最终一致性）** 验证。

- **核心模型**：[`specs/03_outbox_retry/OrderOutboxRetry.tla`](../specs/03_outbox_retry/OrderOutboxRetry.tla)
- **标准配置（含 Fairness，Safety + Liveness 全通过）**：[`specs/03_outbox_retry/OrderOutboxRetry.cfg`](../specs/03_outbox_retry/OrderOutboxRetry.cfg)
- **对照配置（去掉 Fairness，复现 Stuttering 活性违例）**：[`specs/03_outbox_retry/OrderOutboxNoFairness.cfg`](../specs/03_outbox_retry/OrderOutboxNoFairness.cfg)

---

## 1. 工程架构的三根支柱

1. **本地数据库原子事务（`ReserveStock`）**：在同一个事务里完成“校验库存 → 扣库存 → 创建 `PENDING` 订单（等价写入 Outbox 本地消息表）”，彻底杜绝并发超卖。
2. **超时永不回滚 + 异步重试循环（`RetryLoop`）**：
   - 只要订单处于 `PENDING`，后台补偿任务就持续携带**同一个幂等键（`orderId = self`）**重试调用下游；
   - **只有收到下游明确的 `BIZ_FAIL`（如风控拦截/不符合发奖资格）**，才取消订单（`CANCELLED`）并归还库存（`stock := stock + 1`）；
   - 遇到网络丢包、回包丢失或提前超时，**绝不退库存**，保持 `PENDING` 继续下一轮重试。
3. **下游持久化幂等表（`idemResult[u]`）**：
   - 首次处理幂等键时，原子记录结果（无论是 `"OK"` 还是 `"BIZ_FAIL"`）；
   - 后续收到同一幂等键的重试请求时，**绝不重新执行发奖逻辑**，只按幂等表重放历史终态结果。

---

## 2. 本阶段新学到的核心概念：Liveness、Fairness 与有限故障注入

### ① Safety vs Liveness 的本质区别
- **Safety（不变量，`INVARIANTS`）**：“坏事绝对不能发生”。检查的是**单个可达状态**是否满足条件，反例是一条有限路径。
- **Liveness（时序性质，`PROPERTIES`）**：“好事最终一定会发生”。用时序算子 `<>`（Eventually，最终）表达，例如：
  ```tla
  \* 所有订单最终都会进入终态，绝不会永久卡死在 PENDING
  AllOrdersTerminal ==
      <>(\A u \in Users : orders[u] \in {"COMPLETED", "CANCELLED", "REJECTED"})

  \* 最终账实与发奖严格一致
  EventualAccountingConsistency ==
      <>(\A u \in Users :
          \/ (orders[u] = "COMPLETED" /\ rewards[u] = 1)
          \/ (orders[u] \in {"CANCELLED", "REJECTED"} /\ rewards[u] = 0))

  \* 最终无库存泄漏
  NoStockLeakEventually ==
      <>(stock = InitStock - Cardinality({u \in Users : orders[u] = "COMPLETED"}))
  ```

### ② 为什么验证 Liveness 必须加 `fair process`？
在 TLA+ 里，基础规约 `Init /\ [][Next]_vars` 允许系统在任意时刻永远“停滞不动”（**Stuttering**，模拟机器永久宕机）。如果不做公平性假设，即便响应已经在 `respMsgs` 里了，系统也可以永远卡在 `PENDING`！

你可以运行对照配置亲自验证这一点：
```bash
/opt/homebrew/opt/openjdk/bin/java -cp tools/tla2tools.jar tlc2.TLC \
  -config specs/03_outbox_retry/OrderOutboxNoFairness.cfg \
  specs/03_outbox_retry/OrderOutboxRetry.tla
```
TLC 会立刻报：
```text
Error: Temporal property AllOrdersTerminal was violated.
...
State 9: respMsgs = {[user |-> "u1", status |-> "OK"]}, orders = [u1 |-> "PENDING", ...]
State 10: Stuttering
```

加上 `fair process` 后，PlusCal 会自动把 **弱公平性（Weak Fairness, `WF_vars`）** 编译进 `Spec`：
```tla
Spec == /\ Init /\ [][Next]_vars
        /\ \A self \in Users : WF_vars(orderWorker(self))
        /\ WF_vars(rewardService)
```
含义是：**只要一个进程有可执行的动作且持续可执行，它最终一定会被调度执行（不会永久宕机）**。

### ③ 为什么要加 `MaxFaults`（有限次故障注入）？
如果允许网络**无限次**丢包（100% 永久断网），任何分布式协议都不可能满足 Liveness（因为消息永远发不出去）。通过 `faults < MaxFaults` 限制任意一次执行中最多发生 `MaxFaults = 2` 次网络丢包/回包丢失/提前超时：
- 所有 0~2 次任意位置、任意组合的故障交织都会被 TLC 穷举检验；
- 同时保证了“网络最终会恢复”，从而能严格证明 Liveness！

---

## 3. 实测验证结果

```bash
make run SPEC=specs/03_outbox_retry/OrderOutboxRetry.tla
```

TLC 输出：
```text
Model checking completed. No error has been found.
1922 states generated, 801 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 19.
Finished checking temporal properties in 00s
```

* **7 条 Safety 不变量**（`TypeOK`、`NoOversell`、`NoDuplicateReward`、`StockConservation`、`CompletedMeansRewarded`、`NoFreeReward`、`IdemConsistentWithRewards`）：**全部通过！**
* **4 条 Liveness 性质**（`AllOrdersTerminal`、`EventualAccountingConsistency`、`NoStockLeakEventually`、`Termination`）：**全部通过！**
