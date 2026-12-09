-------------------------- MODULE OrderCancelFixed --------------------------
\* Phase 5B (工程级修复): 下游关单互斥协议（Close-First Linearization Protocol）
\* 核心思想：
\*   1. 用户点取消时，订单系统绝不直接退库存，而是把订单改为 CANCELLING（继续锁住库存），
\*      并向下游发送 CLOSE(orderId) 请求。
\*   2. 下游的幂等表 idemResult[u] 作为全局唯一的“线性化裁决点”（Linearization Point）：
\*      - 若 GRANT 先到并成功：idemResult[u] 锁定为 "OK"，后续 CLOSE 被拒绝并重放 "OK"；
\*      - 若 CLOSE 先到：idemResult[u] 原子锁定为 "CLOSED"，后续迟到的 GRANT 重试全部被拒！
\*   3. 订单系统只有收到下游明确返回 "CLOSED" 或 "BIZ_FAIL" 才真正 CANCELLED 并退库存；
\*      若收到 "OK"（说明发奖抢先一步成功），则把 CANCELLING 订单推进为 COMPLETED，避免资损！
EXTENDS Integers, FiniteSets, TLC

CONSTANTS
    Users,      \* 并发用户集合，例如 {"u1", "u2"}
    InitStock,  \* 初始库存，例如 1
    MaxFaults   \* 最大网络故障次数，例如 1

VARIABLES
    stock,      \* 当前剩余库存
    orders,     \* [Users -> {"NONE", "PENDING", "CANCELLING", "COMPLETED", "CANCELLED", "REJECTED"}]
    rewards,    \* [Users -> Nat]
    idemResult, \* [Users -> {"NONE", "OK", "BIZ_FAIL", "CLOSED"}] 下游线性化裁决表
    reqMsgs,    \* \subseteq [user: Users, op: {"GRANT", "CLOSE"}]
    respMsgs,   \* \subseteq [user: Users, status: {"OK", "BIZ_FAIL", "CLOSED"}]
    faults      \* 0..MaxFaults

vars == <<stock, orders, rewards, idemResult, reqMsgs, respMsgs, faults>>

OrderStates  == {"NONE", "PENDING", "CANCELLING", "COMPLETED", "CANCELLED", "REJECTED"}
ResultStates == {"NONE", "OK", "BIZ_FAIL", "CLOSED"}
ReqDomain    == [user : Users, op : {"GRANT", "CLOSE"}]
RespDomain   == [user : Users, status : {"OK", "BIZ_FAIL", "CLOSED"}]

Init ==
    /\ stock = InitStock
    /\ orders = [u \in Users |-> "NONE"]
    /\ rewards = [u \in Users |-> 0]
    /\ idemResult = [u \in Users |-> "NONE"]
    /\ reqMsgs = {}
    /\ respMsgs = {}
    /\ faults = 0

\* 1. 本地原子事务：扣库存 + 创建 PENDING 订单
ReserveStock(u) ==
    /\ orders[u] = "NONE"
    /\ IF stock > 0
          THEN /\ stock' = stock - 1
               /\ orders' = [orders EXCEPT ![u] = "PENDING"]
          ELSE /\ orders' = [orders EXCEPT ![u] = "REJECTED"]
               /\ UNCHANGED stock
    /\ UNCHANGED <<rewards, idemResult, reqMsgs, respMsgs, faults>>

\* 2. 订单处于 PENDING 时，异步发送/重试发奖请求 GRANT
SendGrantReq(u) ==
    /\ orders[u] = "PENDING"
    /\ [user |-> u, op |-> "GRANT"] \notin reqMsgs
    /\ reqMsgs' = reqMsgs \union {[user |-> u, op |-> "GRANT"]}
    /\ UNCHANGED <<stock, orders, rewards, idemResult, respMsgs, faults>>

\* 3. 用户主动发起取消：只把订单转为中间态 CANCELLING，绝不直接退库存！
RequestCancel(u) ==
    /\ orders[u] = "PENDING"
    /\ orders' = [orders EXCEPT ![u] = "CANCELLING"]
    /\ UNCHANGED <<stock, rewards, idemResult, reqMsgs, respMsgs, faults>>

\* 4. 订单处于 CANCELLING 时，异步发送/重试关单请求 CLOSE 给下游
SendCloseReq(u) ==
    /\ orders[u] = "CANCELLING"
    /\ [user |-> u, op |-> "CLOSE"] \notin reqMsgs
    /\ reqMsgs' = reqMsgs \union {[user |-> u, op |-> "CLOSE"]}
    /\ UNCHANGED <<stock, orders, rewards, idemResult, respMsgs, faults>>

\* 5. 下游原子处理 GRANT 或 CLOSE（idemResult[u] 作为唯一裁决点）
ProcessReq(req) ==
    /\ req \in reqMsgs
    /\ reqMsgs' = reqMsgs \ {req}
    /\ LET u == req.user IN
       IF idemResult[u] # "NONE"
          THEN \* 已有终态（OK / BIZ_FAIL / CLOSED）：严禁修改，直接重放裁决结果！
               /\ respMsgs' = respMsgs \union {[user |-> u, status |-> idemResult[u]]}
               /\ UNCHANGED <<rewards, idemResult>>
          ELSE IF req.op = "CLOSE"
                  THEN \* 关单抢先到达：原子写入 CLOSED，永久拦截后续任何迟到的 GRANT！
                       /\ idemResult' = [idemResult EXCEPT ![u] = "CLOSED"]
                       /\ respMsgs' = respMsgs \union {[user |-> u, status |-> "CLOSED"]}
                       /\ UNCHANGED rewards
                  ELSE \* 发奖抢先到达：非确定性决定 OK（发奖）或 BIZ_FAIL（风控/资格不足）
                       \/ /\ rewards' = [rewards EXCEPT ![u] = @ + 1]
                          /\ idemResult' = [idemResult EXCEPT ![u] = "OK"]
                          /\ respMsgs' = respMsgs \union {[user |-> u, status |-> "OK"]}
                       \/ /\ idemResult' = [idemResult EXCEPT ![u] = "BIZ_FAIL"]
                          /\ respMsgs' = respMsgs \union {[user |-> u, status |-> "BIZ_FAIL"]}
                          /\ UNCHANGED rewards
    /\ UNCHANGED <<stock, orders, faults>>

\* 6. 订单系统根据下游权威裁决结果收敛终态（PENDING 与 CANCELLING 均遵循下游裁决）
HandleResp(r) ==
    /\ r \in respMsgs
    /\ orders[r.user] \in {"PENDING", "CANCELLING"}
    /\ respMsgs' = respMsgs \ {r}
    /\ IF r.status = "OK"
          THEN \* 即便用户曾发起取消(CANCELLING)，下游已发奖成功也必须收敛为 COMPLETED
               /\ orders' = [orders EXCEPT ![r.user] = "COMPLETED"]
               /\ UNCHANGED stock
          ELSE \* 收到明确的 CLOSED 或 BIZ_FAIL：下游保证永不发奖，安全取消并归还库存！
               /\ orders' = [orders EXCEPT ![r.user] = "CANCELLED"]
               /\ stock' = stock + 1
    /\ UNCHANGED <<rewards, idemResult, reqMsgs, faults>>

\* 故障注入：请求或响应丢包
DropReq(req) ==
    /\ faults < MaxFaults
    /\ req \in reqMsgs
    /\ reqMsgs' = reqMsgs \ {req}
    /\ faults' = faults + 1
    /\ UNCHANGED <<stock, orders, rewards, idemResult, respMsgs>>

DropResp(r) ==
    /\ faults < MaxFaults
    /\ r \in respMsgs
    /\ respMsgs' = respMsgs \ {r}
    /\ faults' = faults + 1
    /\ UNCHANGED <<stock, orders, rewards, idemResult, reqMsgs>>

AllTerminal == \A u \in Users : orders[u] \in {"COMPLETED", "CANCELLED", "REJECTED"}
Terminating == AllTerminal /\ reqMsgs = {} /\ UNCHANGED vars

Next ==
    \/ \E u \in Users :
        \/ ReserveStock(u)
        \/ SendGrantReq(u)
        \/ RequestCancel(u)
        \/ SendCloseReq(u)
    \/ \E req \in reqMsgs :
        \/ ProcessReq(req)
        \/ DropReq(req)
    \/ \E r \in respMsgs :
        \/ HandleResp(r)
        \/ DropResp(r)
    \/ Terminating

\* 注意：不给 RequestCancel 施加公平性（用户“可以”取消，但并非“必须”取消）
Fairness ==
    /\ \A u \in Users :
        /\ WF_vars(ReserveStock(u))
        /\ WF_vars(SendGrantReq(u))
        /\ WF_vars(SendCloseReq(u))
    /\ \A req \in ReqDomain : WF_vars(ProcessReq(req))
    /\ \A r \in RespDomain : WF_vars(HandleResp(r))

Spec == Init /\ [][Next]_vars /\ Fairness

\* ===================== Safety（安全性 / 不变量） =====================

TypeOK ==
    /\ stock \in Int
    /\ orders \in [Users -> OrderStates]
    /\ rewards \in [Users -> Nat]
    /\ idemResult \in [Users -> ResultStates]
    /\ reqMsgs \subseteq ReqDomain
    /\ respMsgs \subseteq RespDomain
    /\ faults \in 0..MaxFaults

NoOversell == stock >= 0

NoDuplicateReward == \A u \in Users : rewards[u] <= 1

\* CANCELLING 期间仍占用库存，确保账实守恒
ActiveOrders == {u \in Users : orders[u] \in {"PENDING", "CANCELLING", "COMPLETED"}}
StockConservation == stock + Cardinality(ActiveOrders) = InitStock

CompletedMeansRewarded ==
    \A u \in Users : orders[u] = "COMPLETED" => rewards[u] = 1

NoFreeReward ==
    \A u \in Users : orders[u] \in {"NONE", "REJECTED", "CANCELLED"} => rewards[u] = 0

IdemConsistentWithRewards ==
    \A u \in Users :
        /\ (idemResult[u] = "OK" => rewards[u] = 1)
        /\ (idemResult[u] \in {"NONE", "BIZ_FAIL", "CLOSED"} => rewards[u] = 0)

\* ===================== Liveness（活性 / 最终一致性） =====================

AllOrdersTerminal == <>AllTerminal

EventualAccountingConsistency ==
    <>(\A u \in Users :
        \/ (orders[u] = "COMPLETED" /\ rewards[u] = 1)
        \/ (orders[u] \in {"CANCELLED", "REJECTED"} /\ rewards[u] = 0))

NoStockLeakEventually ==
    <>(stock = InitStock - Cardinality({u \in Users : orders[u] = "COMPLETED"}))

=============================================================================
