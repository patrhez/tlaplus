# 02. Phase 1：理想同步世界、并发超卖与 PlusCal → TLA+ 对照

本阶段通过两个极简模型入门 PlusCal 与 TLC：
- **有 Bug 版本**：[`specs/01_naive/OrderNaive.tla`](../specs/01_naive/OrderNaive.tla)（非原子“先查库存再扣库存” → TLC 抓出超卖）
- **修复版本**：[`specs/01_naive/OrderAtomic.tla`](../specs/01_naive/OrderAtomic.tla)（合并为原子事务 → TLC 穷举全部状态通过）
- **交互式 BFS 可视化**：直接用浏览器打开 [`phase1-bfs-visualizer.html`](./phase1-bfs-visualizer.html)，逐步回放 TLC 真实的广度优先搜索队列、指纹去重与反例捕获过程。

---

## 1. 模型里定义了什么？

### 常量（`CONSTANTS`）与配置（`.cfg`）
在 `.tla` 中用 `CONSTANTS` 声明参数，在 `.cfg` 中赋予具体小规模值供 TLC 穷举（小模型原则：2 个用户抢 1 个库存就足以暴露所有并发超卖 Bug）：

```tla
CONSTANTS
    Users = {"u1", "u2"}
    InitStock = 1
```

### 状态变量（`variables`）
- `stock`：当前剩余库存，初始为 `InitStock`。
- `orders`：函数（类似 Map），记录每个用户的订单状态：`[u \in Users |-> "NONE"]`，取值范围 `{"NONE", "CREATED", "COMPLETED", "REJECTED"}`。
- `rewards`：函数（Map），记录下游给每个用户实际发奖的次数：`[u \in Users |-> 0]`。

### 核心不变量（`INVARIANTS`）
TLC 会在**每一个可达状态**上检查这些表达式是否永远为 `TRUE`：

| 不变量 | 数学表达式 | 业务含义 |
| :--- | :--- | :--- |
| `TypeOK` | `stock \in Int /\ orders \in [...] /\ rewards \in [Users -> Nat]` | 类型安全检查（TLA+ 是无类型语言，写 `TypeOK` 防止低级拼写或类型错乱） |
| `NoOversell` | `stock >= 0` | 绝不超卖 |
| `NoDuplicateReward` | `\A u \in Users : rewards[u] <= 1` | 同一个用户/订单最多发奖一次 |
| `StockConservation` | `stock + Cardinality(ActiveOrders) = InitStock` | 账实一致（剩余库存 + 有效订单数 = 初始库存） |
| `CompletedMeansRewarded` | `\A u \in Users : orders[u] = "COMPLETED" => rewards[u] = 1` | 订单完成时必须确实发了奖 |

---

## 2. 第一课：Label（标签）决定原子性边界！

在 `OrderNaive.tla` 中，我们写了 3 个 Label：

```tla
process user \in Users
begin
    CheckStock:
        if stock > 0 then
    DeductAndOrder:
            stock := stock - 1;
            orders[self] := "CREATED";
    GrantReward:
            rewards[self] := rewards[self] + 1;
            orders[self] := "COMPLETED";
        else
            orders[self] := "REJECTED";
        end if;
end process;
```

**关键规则**：在 PlusCal 里，**同一个 Label 到下一个 Label 之间的所有语句是原子执行的**；一旦跨过一个 Label，调度器（TLC）就可以任意切换到其他并发进程执行！

因为 `CheckStock:` 和 `DeductAndOrder:` 是两个分开的 Label，这在工程上等价于：
```python
# 典型的 Check-Then-Act 并发漏洞
if db.get_stock() > 0:      # Label 1: CheckStock
    # <--- 另一个并发请求可以在这里插队！
    db.deduct_stock(1)      # Label 2: DeductAndOrder
    db.create_order(user)
```

---

## 3. 运行 TLC 并读懂反例（Error Trace）

执行：
```bash
make run SPEC=specs/01_naive/OrderNaive.tla
```

TLC 在不到 1 秒内就抓出了最短反例路径：

```text
Error: Invariant NoOversell is violated.
Error: The behavior up to this point is:

State 1: <Initial predicate>
/\ pc = [u1 |-> "CheckStock", u2 |-> "CheckStock"]
/\ stock = 1
/\ orders = [u1 |-> "NONE", u2 |-> "NONE"]
/\ rewards = [u1 |-> 0, u2 |-> 0]

State 2: <CheckStock("u2")>
/\ pc = [u1 |-> "CheckStock", u2 |-> "DeductAndOrder"]
/\ stock = 1

State 3: <CheckStock("u1")>
/\ pc = [u1 |-> "DeductAndOrder", u2 |-> "DeductAndOrder"]
/\ stock = 1

State 4: <DeductAndOrder("u1")>
/\ pc = [u1 |-> "GrantReward", u2 |-> "DeductAndOrder"]
/\ stock = 0
/\ orders = [u1 |-> "CREATED", u2 |-> "NONE"]

State 5: <DeductAndOrder("u2")>
/\ pc = [u1 |-> "GrantReward", u2 |-> "GrantReward"]
/\ stock = -1
/\ orders = [u1 |-> "CREATED", u2 |-> "CREATED"]
```

**怎么读这个反例**：
1. **State 1**：初始库存 `1`，`u1` 和 `u2` 的程序计数器 `pc` 都在 `"CheckStock"`。
2. **State 2**：`u2` 检查 `stock > 0` 通过，进入 `"DeductAndOrder"`（此时还没扣库存）。
3. **State 3**：`u1` 插队检查 `stock > 0`，同样通过，也进入 `"DeductAndOrder"`！
4. **State 4**：`u1` 扣库存，`stock` 变为 `0`。
5. **State 5**：`u2` 继续执行扣库存，`stock` 变成 **`-1`**，直接触发 `NoOversell` 违例！

---

## 4. PlusCal 是如何翻译成纯 TLA+ 的？

打开 `OrderNaive.tla` 下半部分的 `\* BEGIN TRANSLATION ... \* END TRANSLATION`，就能看到 PlusCal 的本质：**它只是把伪代码编译成了一个标准的状态机数学公式！**

1. **自动引入程序计数器 `pc`**
   - `pc` 是一个函数，记录每个进程当前停在哪个 Label（初始全部为 `"CheckStock"`，结束后为 `"Done"`）。
2. **初始状态 `Init`**
   - 用合取 `/\`（逻辑与）描述所有变量的初始取值。
3. **每个 Label 翻译成一个带参数的 Action（状态转移公式）**
   - 带撇号的变量（如 `stock'`、`orders'`、`pc'`）表示**下一个状态的值**，不带撇号表示**当前状态的值**。
   - **重要差异**：TLA+ 是数学公式而不是赋值语句，**没变化的变量必须显式声明 `UNCHANGED`**（否则下一状态可以是任意值！），PlusCal 帮我们自动补全了所有 `UNCHANGED`。
   ```tla
   DeductAndOrder(self) ==
       /\ pc[self] = "DeductAndOrder"
       /\ stock' = stock - 1
       /\ orders' = [orders EXCEPT ![self] = "CREATED"]
       /\ pc' = [pc EXCEPT ![self] = "GrantReward"]
       /\ UNCHANGED rewards
   ```
   - 其中 `[orders EXCEPT ![self] = "CREATED"]` 表示“构造一个新函数，除了 `self` 位置改为 `"CREATED"` 外，其余键值与 `orders` 相同”。
4. **全局一步转移 `Next`**
   - `Next == (\E self \in Users: user(self)) \/ Terminating`
   - 含义：每一步，存在某个用户 `self` 执行他当前可执行的某一步 Action（`\E` = 存在量词，`\/` = 逻辑或）；或者所有进程都已 `"Done"`，保持不变（`Terminating` 防止 TLC 报假死锁）。
5. **完整规约 `Spec`**
   - `Spec == Init /\ [][Next]_vars`
   - 含义：从满足 `Init` 的状态出发，之后每一步要么满足 `Next`，要么所有变量保持不变（Stuttering）。

---

## 5. 修复并发超卖：`OrderAtomic.tla`

把 `CheckStock:` 和 `DeductAndOrder:` 合并为同一个 Label `ReserveStock:`（对应工程中的本地数据库事务，如 `UPDATE inventory SET stock = stock - 1 WHERE stock > 0` + `INSERT INTO orders ...`）：

```tla
process user \in Users
begin
    ReserveStock:
        if stock > 0 then
            stock := stock - 1;
            orders[self] := "CREATED";
    GrantReward:
            rewards[self] := rewards[self] + 1;
            orders[self] := "COMPLETED";
        else
            orders[self] := "REJECTED";
        end if;
end process;
```

运行验证：
```bash
make run SPEC=specs/01_naive/OrderAtomic.tla
```

结果：
```text
Model checking completed. No error has been found.
13 states generated, 9 distinct states found, 0 states left on queue.
The depth of the complete state graph search is 4.
```

所有 9 个可达状态全部满足 5 条不变量！

---

## 6. 留给 Phase 2 的思考

`OrderAtomic` 之所以现在能全通过，是因为我们做了一个**极不现实的理想假设**：
`GrantReward`（调用下游发奖）被当成了**永远成功、绝不超时、绝不丢包、绝不返回业务失败**的本地内存赋值！

下一阶段（Phase 2），我们要打破这个幻想，把订单系统和下游发奖系统真正隔在不可靠网络两边，看看 TLC 会帮我们揪出什么惊人的资损 Bug！
