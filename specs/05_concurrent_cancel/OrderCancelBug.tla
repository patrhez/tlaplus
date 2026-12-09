--------------------------- MODULE OrderCancelBug ---------------------------
\* Phase 5A (故意保留缺陷): 在 Phase 4 的纯 TLA+ 正确模型上，新增“用户主动取消 PENDING 订单”功能
\* 错误实现：订单系统直接在本地取消 PENDING 订单并退回库存，没有与下游发奖服务做关单互斥！
EXTENDS Integers, FiniteSets, TLC

CONSTANTS
    Users,
    InitStock,
    MaxFaults

VARIABLES
    stock,
    orders,
    rewards,
    idemResult,
    reqMsgs,
    respMsgs,
    faults

vars == <<stock, orders, rewards, idemResult, reqMsgs, respMsgs, faults>>

OrderStates  == {"NONE", "PENDING", "COMPLETED", "CANCELLED", "REJECTED"}
ResultStates == {"NONE", "OK", "BIZ_FAIL"}
RespDomain   == [user : Users, status : {"OK", "BIZ_FAIL"}]

Init ==
    /\ stock = InitStock
    /\ orders = [u \in Users |-> "NONE"]
    /\ rewards = [u \in Users |-> 0]
    /\ idemResult = [u \in Users |-> "NONE"]
    /\ reqMsgs = {}
    /\ respMsgs = {}
    /\ faults = 0

ReserveStock(u) ==
    /\ orders[u] = "NONE"
    /\ IF stock > 0
          THEN /\ stock' = stock - 1
               /\ orders' = [orders EXCEPT ![u] = "PENDING"]
          ELSE /\ orders' = [orders EXCEPT ![u] = "REJECTED"]
               /\ UNCHANGED stock
    /\ UNCHANGED <<rewards, idemResult, reqMsgs, respMsgs, faults>>

SendRewardReq(u) ==
    /\ orders[u] = "PENDING"
    /\ u \notin reqMsgs
    /\ reqMsgs' = reqMsgs \union {u}
    /\ UNCHANGED <<stock, orders, rewards, idemResult, respMsgs, faults>>

\* ❌ 缺陷动作：用户点击取消时，订单系统直接本地把 PENDING 改为 CANCELLED 并退库存！
\* 忽略了可能已有在途发奖请求(reqMsgs)正在路上，或下游已经发奖成功但回包尚未抵达！
UserCancelDirect(u) ==
    /\ orders[u] = "PENDING"
    /\ orders' = [orders EXCEPT ![u] = "CANCELLED"]
    /\ stock' = stock + 1
    /\ UNCHANGED <<rewards, idemResult, reqMsgs, respMsgs, faults>>

ProcessReward(u) ==
    /\ u \in reqMsgs
    /\ reqMsgs' = reqMsgs \ {u}
    /\ IF idemResult[u] # "NONE"
          THEN /\ respMsgs' = respMsgs \union {[user |-> u, status |-> idemResult[u]]}
               /\ UNCHANGED <<rewards, idemResult>>
          ELSE \/ /\ rewards' = [rewards EXCEPT ![u] = @ + 1]
                  /\ idemResult' = [idemResult EXCEPT ![u] = "OK"]
                  /\ respMsgs' = respMsgs \union {[user |-> u, status |-> "OK"]}
               \/ /\ idemResult' = [idemResult EXCEPT ![u] = "BIZ_FAIL"]
                  /\ respMsgs' = respMsgs \union {[user |-> u, status |-> "BIZ_FAIL"]}
                  /\ UNCHANGED rewards
    /\ UNCHANGED <<stock, orders, faults>>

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

DropReq(u) ==
    /\ faults < MaxFaults
    /\ u \in reqMsgs
    /\ reqMsgs' = reqMsgs \ {u}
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
        \/ SendRewardReq(u)
        \/ UserCancelDirect(u)
        \/ ProcessReward(u)
        \/ DropReq(u)
    \/ \E r \in respMsgs :
        \/ HandleResp(r)
        \/ DropResp(r)
    \/ Terminating

Spec == Init /\ [][Next]_vars

\* ===================== Safety 不变量 =====================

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
CompletedMeansRewarded == \A u \in Users : orders[u] = "COMPLETED" => rewards[u] = 1
NoFreeReward == \A u \in Users : orders[u] \in {"NONE", "REJECTED", "CANCELLED"} => rewards[u] = 0

=============================================================================
