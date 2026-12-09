--------------------------- MODULE OrderPureTLA ---------------------------
\* Phase 4: 脱离 PlusCal，用纯 TLA+ 手写完整的“下单 + 扣库存 + 幂等发奖 + 异步重试”状态机
\* 与 Phase 3 的 PlusCal 模型（OrderOutboxRetry.tla）功能等价，但完全不需要 pc 程序计数器！
EXTENDS Integers, FiniteSets, TLC

CONSTANTS
    Users,      \* 并发用户集合，例如 {"u1", "u2"}
    InitStock,  \* 初始库存，例如 1
    MaxFaults   \* 最大网络故障次数（丢请求 / 丢回包），例如 2

VARIABLES
    stock,      \* 当前剩余库存
    orders,     \* [Users -> {"NONE", "PENDING", "COMPLETED", "CANCELLED", "REJECTED"}]
    rewards,    \* [Users -> Nat] 下游实际发奖次数
    idemResult, \* [Users -> {"NONE", "OK", "BIZ_FAIL"}] 下游持久化幂等表
    reqMsgs,    \* \subseteq Users 在途发奖请求（携带幂等键 u）
    respMsgs,   \* \subseteq [user: Users, status: {"OK", "BIZ_FAIL"}] 在途响应
    faults      \* 0..MaxFaults 已注入故障计数

vars == <<stock, orders, rewards, idemResult, reqMsgs, respMsgs, faults>>

OrderStates  == {"NONE", "PENDING", "COMPLETED", "CANCELLED", "REJECTED"}
ResultStates == {"NONE", "OK", "BIZ_FAIL"}
RespDomain   == [user : Users, status : {"OK", "BIZ_FAIL"}]

\* ===================== 初始状态 Init =====================
Init ==
    /\ stock = InitStock
    /\ orders = [u \in Users |-> "NONE"]
    /\ rewards = [u \in Users |-> 0]
    /\ idemResult = [u \in Users |-> "NONE"]
    /\ reqMsgs = {}
    /\ respMsgs = {}
    /\ faults = 0

\* ===================== 业务动作（Actions） =====================

\* Action 1: 订单系统本地原子事务（检查库存 + 扣减库存 + 创建 PENDING 订单）
ReserveStock(u) ==
    /\ orders[u] = "NONE"
    /\ IF stock > 0
          THEN /\ stock' = stock - 1
               /\ orders' = [orders EXCEPT ![u] = "PENDING"]
          ELSE /\ orders' = [orders EXCEPT ![u] = "REJECTED"]
               /\ UNCHANGED stock
    /\ UNCHANGED <<rewards, idemResult, reqMsgs, respMsgs, faults>>

\* Action 2: 订单系统 / Outbox 补偿任务发送（或超时重试）发奖请求
SendRewardReq(u) ==
    /\ orders[u] = "PENDING"
    /\ u \notin reqMsgs
    /\ reqMsgs' = reqMsgs \union {u}
    /\ UNCHANGED <<stock, orders, rewards, idemResult, respMsgs, faults>>

\* Action 3: 下游发奖服务处理请求（带幂等表，支持明确成功 OK 与明确业务失败 BIZ_FAIL）
ProcessReward(u) ==
    /\ u \in reqMsgs
    /\ reqMsgs' = reqMsgs \ {u}
    /\ IF idemResult[u] # "NONE"
          THEN \* 命中幂等键：直接重放首次结果，绝不重复发奖
               /\ respMsgs' = respMsgs \union {[user |-> u, status |-> idemResult[u]]}
               /\ UNCHANGED <<rewards, idemResult>>
          ELSE \* 首次执行：非确定性决定 业务成功(OK) 或 明确业务失败(BIZ_FAIL)
               \/ /\ rewards' = [rewards EXCEPT ![u] = @ + 1]
                  /\ idemResult' = [idemResult EXCEPT ![u] = "OK"]
                  /\ respMsgs' = respMsgs \union {[user |-> u, status |-> "OK"]}
               \/ /\ idemResult' = [idemResult EXCEPT ![u] = "BIZ_FAIL"]
                  /\ respMsgs' = respMsgs \union {[user |-> u, status |-> "BIZ_FAIL"]}
                  /\ UNCHANGED rewards
    /\ UNCHANGED <<stock, orders, faults>>

\* Action 4: 订单系统收到下游明确响应，推进终态（仅明确 BIZ_FAIL 才安全退库存）
HandleResp(r) ==
    /\ r \in respMsgs
    /\ orders[r.user] = "PENDING"
    /\ respMsgs' = respMsgs \ {r}
    /\ IF r.status = "OK"
          THEN /\ orders' = [orders EXCEPT ![r.user] = "COMPLETED"]
               /\ UNCHANGED stock
          ELSE /\ orders' = [orders EXCEPT ![r.user] = "CANCELLED"]
               /\ stock' = stock + 1
    /\ UNCHANGED <<rewards, idemResult, reqMsgs, faults>>

\* ===================== 故障注入动作（网络丢包） =====================

\* Fault 1: 在途请求丢包
DropReq(u) ==
    /\ faults < MaxFaults
    /\ u \in reqMsgs
    /\ reqMsgs' = reqMsgs \ {u}
    /\ faults' = faults + 1
    /\ UNCHANGED <<stock, orders, rewards, idemResult, respMsgs>>

\* Fault 2: 在途响应丢包（模拟下游已发奖成功但回包丢失 → 上游超时重试）
DropResp(r) ==
    /\ faults < MaxFaults
    /\ r \in respMsgs
    /\ respMsgs' = respMsgs \ {r}
    /\ faults' = faults + 1
    /\ UNCHANGED <<stock, orders, rewards, idemResult, reqMsgs>>

\* 全部订单进入终态后允许停滞，避免 TLC 报告假死锁
AllTerminal == \A u \in Users : orders[u] \in {"COMPLETED", "CANCELLED", "REJECTED"}
Terminating ==
    /\ AllTerminal
    /\ reqMsgs = {}
    /\ UNCHANGED vars

\* ===================== 下一步转移关系 Next =====================
Next ==
    \/ \E u \in Users :
        \/ ReserveStock(u)
        \/ SendRewardReq(u)
        \/ ProcessReward(u)
        \/ DropReq(u)
    \/ \E r \in respMsgs :
        \/ HandleResp(r)
        \/ DropResp(r)
    \/ Terminating

\* 仅对“正常推进动作”施加弱公平性（不对故障动作 DropReq/DropResp 施加公平性）
Fairness ==
    /\ \A u \in Users :
        /\ WF_vars(ReserveStock(u))
        /\ WF_vars(SendRewardReq(u))
        /\ WF_vars(ProcessReward(u))
    /\ \A r \in RespDomain : WF_vars(HandleResp(r))

Spec == Init /\ [][Next]_vars /\ Fairness

\* ===================== Safety（安全性 / 不变量） =====================

TypeOK ==
    /\ stock \in Int
    /\ orders \in [Users -> OrderStates]
    /\ rewards \in [Users -> Nat]
    /\ idemResult \in [Users -> ResultStates]
    /\ reqMsgs \subseteq Users
    /\ respMsgs \subseteq RespDomain
    /\ faults \in 0..MaxFaults

NoOversell == stock >= 0

NoDuplicateReward == \A u \in Users : rewards[u] <= 1

ActiveOrders == {u \in Users : orders[u] \in {"PENDING", "COMPLETED"}}
StockConservation == stock + Cardinality(ActiveOrders) = InitStock

CompletedMeansRewarded ==
    \A u \in Users : orders[u] = "COMPLETED" => rewards[u] = 1

NoFreeReward ==
    \A u \in Users : orders[u] \in {"NONE", "REJECTED", "CANCELLED"} => rewards[u] = 0

IdemConsistentWithRewards ==
    \A u \in Users :
        /\ (idemResult[u] = "OK" => rewards[u] = 1)
        /\ (idemResult[u] \in {"NONE", "BIZ_FAIL"} => rewards[u] = 0)

\* ===================== Liveness（活性 / 最终一致性） =====================

AllOrdersTerminal == <>AllTerminal

EventualAccountingConsistency ==
    <>(\A u \in Users :
        \/ (orders[u] = "COMPLETED" /\ rewards[u] = 1)
        \/ (orders[u] \in {"CANCELLED", "REJECTED"} /\ rewards[u] = 0))

NoStockLeakEventually ==
    <>(stock = InitStock - Cardinality({u \in Users : orders[u] = "COMPLETED"}))

=============================================================================
