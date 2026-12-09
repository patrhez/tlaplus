# 03. Phase 2：不可靠网络、超时误回滚资损与无幂等重复发奖

进入 Phase 2，我们打破 Phase 1 中“调用下游就像本地赋值一样永远成功”的幻想，把 **订单系统（`orderWorker`）** 和 **下游发奖系统（`rewardService`）** 真正放在不可靠网络的两端，并完整建模下游的三种真实结果：
1. **明确成功（`OK`）**：下游已发奖，订单可安全推进为 `COMPLETED`。
2. **明确业务失败（`BIZ_FAIL`）**：下游未发奖（如风控拦截/不符合发奖资格），订单可安全 `CANCELLED` 并**回滚库存**。
3. **超时 / 未知结果（Timeout）**：请求可能半路丢包，也可能下游**其实已经发奖成功但回包丢了/慢了**。

本阶段包含两个故意保留经典架构缺陷的模型，用来让 TLC 自动抓出分布式业务里最致命的两类资损 Bug：
- **Bug 2A（超时误回滚 → 白嫖资损）**：[`specs/02_network_fault/OrderTimeoutBug.tla`](../specs/02_network_fault/OrderTimeoutBug.tla)
- **Bug 2B（超时重试但下游无幂等 → 重复发奖）**：[`specs/02_network_fault/OrderNoIdemBug.tla`](../specs/02_network_fault/OrderNoIdemBug.tla)

---

## 1. 本阶段新学到的 PlusCal / TLA+ 核心建模技巧

### ① 多角色多进程建模（双 `process`）
在 Phase 1 中只有一类进程 `process user \in Users`。到了分布式场景，我们在同一个模型中定义了两类并发进程：
- `process orderWorker \in Users`：订单系统（每个并发用户一个进程）
- `process rewardService = "reward"`：下游发奖系统（单实例服务端进程，不断消费网络里的请求）

### ② 不可靠网络的极简抽象（集合 + `either ... or`）
不需要写 TCP/HTTP 细节，在 TLA+ 里用**两个消息集合**加 **非确定性分支 `either ... or`** 就足以表达丢包、乱序、超时和慢回包：
- `reqMsgs`：在途请求集合。发送时用 `either reqMsgs := reqMsgs \union {...}; or skip; end either;` 模拟“发出成功 vs 半路丢包”。
- `respMsgs`：在途响应集合。下游处理完同样用 `either ... or skip;` 模拟“回包发出 vs 回包丢失”。
- 上游等待响应时用 `either with resp \in ... do ... or /* 超时分支 */ end either;`：即使 `respMsgs` 里已经有回包，TLC 也会探索“回包太慢、上游先触发超时”的分支！

### ③ `with x \in S do ... end with` 的含义
- 在 PlusCal 里，`with u \in reqMsgs do ...` 会翻译成 TLA+ 的存在量词 `\E u \in reqMsgs : ...`。
- 它同时具有两层语义：
  1. **非确定性乱序**：如果网络里有多个请求，TLC 会穷举任意消费顺序；
  2. **阻塞等待**：当 `reqMsgs = {}` 时该分支不可执行（Disabled），不会凭空报错，而是等上游发请求进来。

### ④ 新增最关键的资损不变量：`NoFreeReward`
```tla
\* 订单未成立 / 被拒 / 已取消退库存时，下游绝不能已经发奖成功！
NoFreeReward ==
    \A u \in Users : orders[u] \in {"NONE", "REJECTED", "CANCELLED"} => rewards[u] = 0
```

---

## 2. Bug 2A：超时就回滚库存 → 抓出“白嫖资损”（`OrderTimeoutBug.tla`）

### 常见错误直觉
很多工程师写远程调用时的第一反应是：
> “如果调用下游发奖超时了，那就当作失败，把订单改成 `CANCELLED`，再把库存 `+1` 退回去吧！”

### 运行 TLC 验证
```bash
make run SPEC=specs/02_network_fault/OrderTimeoutBug.tla
```

TLC 瞬间（`31` 次状态生成、`27` 个不同状态、深度 `5`）给出最短 5 步反例：

```text
Error: Invariant NoFreeReward is violated.

State 1: Init
  stock = 1, orders = [u1: "NONE", u2: "NONE"], rewards = [u1: 0, u2: 0]

State 2: ReserveStock("u1")
  stock = 0, orders = [u1: "PENDING", u2: "NONE"]

State 3: SendRewardReq("u1")
  reqMsgs = {"u1"}

State 4: ServeLoop (下游发奖服务)
  reqMsgs = {}, respMsgs = {[user: "u1", status: "OK"]}
  rewards = [u1: 1, u2: 0], idemResult = [u1: "OK", u2: "NONE"]   <-- 下游已经发奖成功！

State 5: WaitRewardResp("u1")  <-- 上游 RPC 超时，执行了回滚分支！
  stock = 1, orders = [u1: "CANCELLED", u2: "NONE"]
  rewards = [u1: 1, u2: 0]   <-- 💥 违背 NoFreeReward！
```

### 深度洞察
1. **为什么后果极其严重？** 到 State 5 时，`u1` 已经拿到奖品（`rewards["u1"] = 1`），但库存又变回了 `1`！下一步 `u2` 再来抢这 1 个库存，也能买成功并拿到第 2 份奖品——**1 份库存发出了 2 份奖！**
2. **注意哪些不变量没有报错**：在 State 5，Phase 1 的 4 条不变量（`NoOversell`、`NoDuplicateReward`、`StockConservation`、`CompletedMeansRewarded`）居然**全部为 TRUE**！只有新增的 `NoFreeReward` 揪出了这笔资损——说明**写对不变量和写对流程一样重要**。
3. **结论（分布式铁律 #1）**：RPC 超时代表**结果未知（Unknown）**，绝不等于失败！**对未知结果绝对不能直接取消订单或回滚库存**，只有收到下游**明确的业务失败（`BIZ_FAIL`）**才能退库存。

---

## 3. Bug 2B：超时不回滚改为重试，但下游没做幂等 → 抓出“重复发奖”（`OrderNoIdemBug.tla`）

### 改进尝试与隐藏漏洞
吸取 Bug 2A 的教训后，我们改了订单系统：
- 超时时**绝不退库存**，保持订单为 `PENDING`，携带重试请求再次调用下游（限制 `MaxAttempts = 2` 防止模型状态无限增长）；
- 只有收到下游明确的 `BIZ_FAIL` 才取消并退库存。

但如果下游发奖服务**忘记校验幂等键**（每次收到请求都直接 `rewards[req.user] := rewards[req.user] + 1`），会发生什么？

### 运行 TLC 验证
```bash
make run SPEC=specs/02_network_fault/OrderNoIdemBug.tla
```

TLC 同样不到 1 秒（`248` 次状态生成、`143` 个不同状态、深度 `9`）抓出经典反例：

```text
Error: Invariant NoDuplicateReward is violated.

State 1: Init (stock = 1)
State 2: ReserveStock("u1")         -> stock = 0, orders["u1"] = "PENDING"
State 3: RetryLoop("u1")            -> 进入第 1 轮调用
State 4: SendReq("u1")              -> attempts["u1"] = 1, reqMsgs = {[u1, attempt=1]}
State 5: ServeLoop                  -> 下游处理 attempt=1，发奖成功！rewards["u1"] = 1
State 6: WaitResp("u1")             -> 上游超时（未读到回包），保持 PENDING 准备重试
State 7: RetryLoop("u1")            -> 进入第 2 轮重试
State 8: SendReq("u1")              -> attempts["u1"] = 2, reqMsgs = {[u1, attempt=2]}
State 9: ServeLoop                  -> 下游无幂等校验，再次发奖！rewards["u1"] = 2 💥
```

### 额外隐藏洞察：为什么下游连 `BIZ_FAIL` 也必须持久化进幂等表？
在 `OrderNoIdemBug` 中，如果没有幂等表，还存在另一种隐蔽资损：
- 第 1 次请求下游发奖成功（`rewards["u1"] = 1`），回包超时；
- 第 2 次重试时，假如风控规则/余额状态变化导致下游返回了 `BIZ_FAIL`；
- 订单系统收到明确的 `BIZ_FAIL` 后放心退了库存，结果同样触发 `NoFreeReward` 资损！

因此，**下游幂等表必须针对同一个 `idempotencyKey` 永久锁定首次执行的结果（无论是 `OK` 还是 `BIZ_FAIL`）**，后续所有重试只重放该结果，绝不再重新执行业务逻辑！

---

## 4. 通往 Phase 3 的完整拼图

通过 Phase 1 和 Phase 2，我们已经用 TLC 亲手证明了三个缺一不可的组件：
1. **本地原子事务**（消除并发超卖）
2. **超时不回滚 + 持续重试/对账，仅明确业务失败退库存**（消除白嫖资损）
3. **下游幂等键持久化结果（含 `OK` 与 `BIZ_FAIL`）**（消除重复发奖与结果翻转）

下一阶段（**Phase 3：`specs/03_outbox_retry/`**），我们将把这三块拼图组合成完整架构，并首次引入 **Fairness（公平性假设）** 与 **Liveness（活性 / 最终一致性）**，证明不仅“坏事绝不发生”，而且“每笔订单最终一定收敛，绝不会永久卡死在 `PENDING`”！
