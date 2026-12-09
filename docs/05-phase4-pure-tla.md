# 05. Phase 4：手写纯 TLA+ 与 PlusCal 深度对比

本阶段完全脱离 PlusCal，用**纯 TLA+** 重写了与 Phase 3（`OrderOutboxRetry.tla`）等价的完整分布式系统规约：
- **纯 TLA+ 模型**：[`specs/04_pure_tla/OrderPureTLA.tla`](../specs/04_pure_tla/OrderPureTLA.tla)
- **TLC 检查配置**：[`specs/04_pure_tla/OrderPureTLA.cfg`](../specs/04_pure_tla/OrderPureTLA.cfg)

运行验证（纯 TLA+ 不需要 `make translate`，直接 `parse` + `check`）：
```bash
make parse SPEC=specs/04_pure_tla/OrderPureTLA.tla
make check SPEC=specs/04_pure_tla/OrderPureTLA.tla
```

---

## 1. 实测数据对比：PlusCal vs 纯 TLA+

在完全相同的参数（`Users = {"u1", "u2"}`、`InitStock = 1`、`MaxFaults = 2`）、相同的 7 条 Safety 不变量与相同的最终一致性 Liveness 性质下：

| 对比维度 | Phase 3：`OrderOutboxRetry.tla`（PlusCal） | Phase 4：`OrderPureTLA.tla`（纯 TLA+） |
| :--- | :--- | :--- |
| 文件总行数 | 343 行（含自动生成的 170+ 行翻译代码） | **157 行**（全部人类手写，零冗余） |
| 是否需要程序计数器 `pc` | 需要（自动生成 `pc[self]`） | **不需要**（直接由业务状态驱动） |
| 探索的不同状态数（Distinct） | 801 | **414（直接减少 ~48%！）** |
| 生成转移次数（Generated） | 1,922 | **1,019** |
| 状态图最大深度 | 19 | **17** |
| Safety & Liveness 结果 | 全部通过（00s） | 全部通过（00s） |

---

## 2. 为什么纯 TLA+ 状态数几乎减半、代码反而更清晰？

### ① 去掉人为控制流 `pc`，回归“状态驱动”的本质
在 PlusCal 中，因为要写 `while` 循环，必须引入 `RetryLoop → SendReq → WaitResp → RetryLoop` 这些仅改变 `pc` 却没改变业务数据的中间状态。

在纯 TLA+ 中，**系统本身就是一组独立的状态转移动作（Actions）**，只要前提条件（Enabling Condition）满足，动作就可以触发：
- `ReserveStock(u)`：前提 `orders[u] = "NONE"`
- `SendRewardReq(u)`：前提 `orders[u] = "PENDING" /\ u \notin reqMsgs`（天然涵盖首次发送与超时重试！）
- `ProcessReward(u)`：前提 `u \in reqMsgs`（下游幂等处理 `OK` / `BIZ_FAIL`）
- `HandleResp(r)`：前提 `r \in respMsgs /\ orders[r.user] = "PENDING"`
- `DropReq(u)` / `DropResp(r)`：独立的网络故障动作，与业务逻辑完全解耦！

### ② 显式 `UNCHANGED`：把并发影响范围暴露在明面上
在纯 TLA+ 中，每个 Action 都必须显式写出哪些变量没变，例如 `HandleResp(r)`：
```tla
/\ UNCHANGED <<rewards, idemResult, reqMsgs, faults>>
```
看似比伪代码啰嗦，但在设计分布式协议时其实是一个**巨大的优势**：Review 任何一个 Action，一眼就能看出它只改了哪张表/哪个服务的状态（例如订单系统绝不可能直接改 `rewards` 或 `idemResult`）。

### ③ 精确粒度的公平性（`Fairness`）
在 PlusCal 中，`fair process` 是以“整个进程”为单位施加弱公平性。而在纯 TLA+ 中，我们可以**精确地只对正常业务动作施加 `WF_vars`，不对故障动作施加公平性**：
```tla
Fairness ==
    /\ \A u \in Users :
        /\ WF_vars(ReserveStock(u))
        /\ WF_vars(SendRewardReq(u))
        /\ WF_vars(ProcessReward(u))
    /\ \A r \in RespDomain : WF_vars(HandleResp(r))
```
这读起来就是一句精确的架构契约：“下单、补偿重试、下游消费、响应处理只要就绪最终都会执行；而丢包动作 `DropReq`/`DropResp` 允许发生，但不要求它必须发生。”

### ④ TLA+ 常用惯用写法速记
- `@` 符号：`[rewards EXCEPT ![u] = @ + 1]` 中的 `@` 代表该键原本的值 `rewards[u]`。
- `\/` 表示非确定性分支（类似 PlusCal 的 `either ... or`），例如 `ProcessReward` 里用 `\/` 表示下游可能返回 `OK` 或 `BIZ_FAIL`。
- `\E u \in Users : Action(u)` 表示每一步非确定性地任选一个用户推进。

---

## 3. 工程实战中该选 PlusCal 还是纯 TLA+？

| 适用场景 | 推荐选择 |
| :--- | :--- |
| 建模**强顺序步骤**的算法（如锁协议、多线程临界区、带局部变量的复杂过程） | **PlusCal**（像写伪代码，Label 控制原子粒度极直观） |
| 建模**事件驱动 / 分布式服务协议**（如状态机、消息队列、RPC、共识协议、对账补偿） | **纯 TLA+**（无 `pc` 膨胀、故障与业务解耦、状态空间更小、表达更优雅） |

我们的建议与 `learntla.com` 一致：**用 PlusCal 跨过第一道门槛，一旦习惯了状态机思维，写分布式业务协议直接上纯 TLA+ 会越来越顺手！**
