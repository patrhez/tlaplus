--------------------------- MODULE OrderNoIdemBug ---------------------------
EXTENDS Integers, FiniteSets, TLC

CONSTANTS
    Users,          \* 并发下单用户集合，例如 {"u1", "u2"}
    InitStock,      \* 初始库存，例如 1
    MaxAttempts     \* 单个订单最大调用下游次数（首调 + 重试），例如 2

(*--algorithm OrderNoIdemBug
variables
    stock = InitStock,
    orders = [u \in Users |-> "NONE"],
    rewards = [u \in Users |-> 0],
    attempts = [u \in Users |-> 0],
    workerDone = [u \in Users |-> FALSE],
    \* 不可靠网络抽象：每次重试都是一个独立的 RPC 请求包
    reqMsgs = {},
    respMsgs = {};

define
    OrderStates == {"NONE", "PENDING", "COMPLETED", "CANCELLED", "REJECTED"}

    TypeOK ==
        /\ stock \in Int
        /\ orders \in [Users -> OrderStates]
        /\ rewards \in [Users -> Nat]
        /\ attempts \in [Users -> 0..MaxAttempts]
        /\ workerDone \in [Users -> BOOLEAN]
        /\ reqMsgs \subseteq [user : Users, attempt : 1..MaxAttempts]
        /\ respMsgs \subseteq [user : Users, attempt : 1..MaxAttempts, status : {"OK", "BIZ_FAIL"}]

    \* Safety 1: 绝不超卖
    NoOversell == stock >= 0

    \* Safety 2 (本模型核心检验点): 同一个订单最多只能发奖一次
    NoDuplicateReward == \A u \in Users : rewards[u] <= 1

    \* Safety 3: 账实一致
    ActiveOrders == {u \in Users : orders[u] \in {"PENDING", "COMPLETED"}}
    StockConservation == stock + Cardinality(ActiveOrders) = InitStock

    \* Safety 4: 订单完成时必须已经发奖
    CompletedMeansRewarded ==
        \A u \in Users : orders[u] = "COMPLETED" => rewards[u] >= 1

    \* Safety 5: 订单未成立/已取消时，下游绝不能发过奖（无白嫖资损）
    NoFreeReward ==
        \A u \in Users : orders[u] \in {"NONE", "REJECTED", "CANCELLED"} => rewards[u] = 0
end define;

\* 订单系统：吸取 OrderTimeoutBug 教训，超时后绝不回滚库存，改为继续重试！
process orderWorker \in Users
begin
    ReserveStock:
        if stock > 0 then
            stock := stock - 1;
            orders[self] := "PENDING";
        else
            orders[self] := "REJECTED";
            workerDone[self] := TRUE;
            goto Done;
        end if;

    RetryLoop:
        while orders[self] = "PENDING" /\ attempts[self] < MaxAttempts do
    SendReq:
            attempts[self] := attempts[self] + 1;
            either
                reqMsgs := reqMsgs \union {[user |-> self, attempt |-> attempts[self]]};
            or
                \* 网络故障：本次请求丢包
                skip;
            end either;

    WaitResp:
            either
                \* 收到下游明确响应（成功 or 明确业务失败）
                with resp \in {r \in respMsgs : r.user = self} do
                    if resp.status = "OK" then
                        orders[self] := "COMPLETED";
                    else
                        \* 仅收到下游明确业务失败时，才取消订单并退回库存
                        orders[self] := "CANCELLED";
                        stock := stock + 1;
                    end if;
                end with;
            or
                \* ✅ 正确做法：RPC 超时不回滚库存，保持 PENDING 进入下一轮重试
                skip;
            end either;
        end while;

    MarkWorkerDone:
        workerDone[self] := TRUE;
end process;

\* ❌ 存在缺陷的下游发奖系统：没有校验幂等键，每次收到请求都独立重新执行！
process rewardService = "reward"
begin
    ServeLoop:
        while (\E u \in Users : ~workerDone[u]) \/ reqMsgs # {} do
            with req \in reqMsgs do
                reqMsgs := reqMsgs \ {req};
                either
                    \* ❌ 无幂等校验：直接再次发奖！
                    rewards[req.user] := rewards[req.user] + 1;
                    either
                        respMsgs := respMsgs \union {[user |-> req.user, attempt |-> req.attempt, status |-> "OK"]};
                    or
                        \* 发奖成功但回包丢失
                        skip;
                    end either;
                or
                    \* 明确业务失败（不发奖）
                    either
                        respMsgs := respMsgs \union {[user |-> req.user, attempt |-> req.attempt, status |-> "BIZ_FAIL"]};
                    or
                        skip;
                    end either;
                end either;
            end with;
        end while;
end process;

end algorithm; *)
\* BEGIN TRANSLATION (chksum(pcal) = "fa5af9b9" /\ chksum(tla) = "f53dd9b2")
VARIABLES pc, stock, orders, rewards, attempts, workerDone, reqMsgs, respMsgs

(* define statement *)
OrderStates == {"NONE", "PENDING", "COMPLETED", "CANCELLED", "REJECTED"}

TypeOK ==
    /\ stock \in Int
    /\ orders \in [Users -> OrderStates]
    /\ rewards \in [Users -> Nat]
    /\ attempts \in [Users -> 0..MaxAttempts]
    /\ workerDone \in [Users -> BOOLEAN]
    /\ reqMsgs \subseteq [user : Users, attempt : 1..MaxAttempts]
    /\ respMsgs \subseteq [user : Users, attempt : 1..MaxAttempts, status : {"OK", "BIZ_FAIL"}]


NoOversell == stock >= 0


NoDuplicateReward == \A u \in Users : rewards[u] <= 1


ActiveOrders == {u \in Users : orders[u] \in {"PENDING", "COMPLETED"}}
StockConservation == stock + Cardinality(ActiveOrders) = InitStock


CompletedMeansRewarded ==
    \A u \in Users : orders[u] = "COMPLETED" => rewards[u] >= 1


NoFreeReward ==
    \A u \in Users : orders[u] \in {"NONE", "REJECTED", "CANCELLED"} => rewards[u] = 0


vars == << pc, stock, orders, rewards, attempts, workerDone, reqMsgs, 
           respMsgs >>

ProcSet == (Users) \cup {"reward"}

Init == (* Global variables *)
        /\ stock = InitStock
        /\ orders = [u \in Users |-> "NONE"]
        /\ rewards = [u \in Users |-> 0]
        /\ attempts = [u \in Users |-> 0]
        /\ workerDone = [u \in Users |-> FALSE]
        /\ reqMsgs = {}
        /\ respMsgs = {}
        /\ pc = [self \in ProcSet |-> CASE self \in Users -> "ReserveStock"
                                        [] self = "reward" -> "ServeLoop"]

ReserveStock(self) == /\ pc[self] = "ReserveStock"
                      /\ IF stock > 0
                            THEN /\ stock' = stock - 1
                                 /\ orders' = [orders EXCEPT ![self] = "PENDING"]
                                 /\ pc' = [pc EXCEPT ![self] = "RetryLoop"]
                                 /\ UNCHANGED workerDone
                            ELSE /\ orders' = [orders EXCEPT ![self] = "REJECTED"]
                                 /\ workerDone' = [workerDone EXCEPT ![self] = TRUE]
                                 /\ pc' = [pc EXCEPT ![self] = "Done"]
                                 /\ stock' = stock
                      /\ UNCHANGED << rewards, attempts, reqMsgs, respMsgs >>

RetryLoop(self) == /\ pc[self] = "RetryLoop"
                   /\ IF orders[self] = "PENDING" /\ attempts[self] < MaxAttempts
                         THEN /\ pc' = [pc EXCEPT ![self] = "SendReq"]
                         ELSE /\ pc' = [pc EXCEPT ![self] = "MarkWorkerDone"]
                   /\ UNCHANGED << stock, orders, rewards, attempts, 
                                   workerDone, reqMsgs, respMsgs >>

SendReq(self) == /\ pc[self] = "SendReq"
                 /\ attempts' = [attempts EXCEPT ![self] = attempts[self] + 1]
                 /\ \/ /\ reqMsgs' = (reqMsgs \union {[user |-> self, attempt |-> attempts'[self]]})
                    \/ /\ TRUE
                       /\ UNCHANGED reqMsgs
                 /\ pc' = [pc EXCEPT ![self] = "WaitResp"]
                 /\ UNCHANGED << stock, orders, rewards, workerDone, respMsgs >>

WaitResp(self) == /\ pc[self] = "WaitResp"
                  /\ \/ /\ \E resp \in {r \in respMsgs : r.user = self}:
                             IF resp.status = "OK"
                                THEN /\ orders' = [orders EXCEPT ![self] = "COMPLETED"]
                                     /\ stock' = stock
                                ELSE /\ orders' = [orders EXCEPT ![self] = "CANCELLED"]
                                     /\ stock' = stock + 1
                     \/ /\ TRUE
                        /\ UNCHANGED <<stock, orders>>
                  /\ pc' = [pc EXCEPT ![self] = "RetryLoop"]
                  /\ UNCHANGED << rewards, attempts, workerDone, reqMsgs, 
                                  respMsgs >>

MarkWorkerDone(self) == /\ pc[self] = "MarkWorkerDone"
                        /\ workerDone' = [workerDone EXCEPT ![self] = TRUE]
                        /\ pc' = [pc EXCEPT ![self] = "Done"]
                        /\ UNCHANGED << stock, orders, rewards, attempts, 
                                        reqMsgs, respMsgs >>

orderWorker(self) == ReserveStock(self) \/ RetryLoop(self) \/ SendReq(self)
                        \/ WaitResp(self) \/ MarkWorkerDone(self)

ServeLoop == /\ pc["reward"] = "ServeLoop"
             /\ IF (\E u \in Users : ~workerDone[u]) \/ reqMsgs # {}
                   THEN /\ \E req \in reqMsgs:
                             /\ reqMsgs' = reqMsgs \ {req}
                             /\ \/ /\ rewards' = [rewards EXCEPT ![req.user] = rewards[req.user] + 1]
                                   /\ \/ /\ respMsgs' = (respMsgs \union {[user |-> req.user, attempt |-> req.attempt, status |-> "OK"]})
                                      \/ /\ TRUE
                                         /\ UNCHANGED respMsgs
                                \/ /\ \/ /\ respMsgs' = (respMsgs \union {[user |-> req.user, attempt |-> req.attempt, status |-> "BIZ_FAIL"]})
                                      \/ /\ TRUE
                                         /\ UNCHANGED respMsgs
                                   /\ UNCHANGED rewards
                        /\ pc' = [pc EXCEPT !["reward"] = "ServeLoop"]
                   ELSE /\ pc' = [pc EXCEPT !["reward"] = "Done"]
                        /\ UNCHANGED << rewards, reqMsgs, respMsgs >>
             /\ UNCHANGED << stock, orders, attempts, workerDone >>

rewardService == ServeLoop

(* Allow infinite stuttering to prevent deadlock on termination. *)
Terminating == /\ \A self \in ProcSet: pc[self] = "Done"
               /\ UNCHANGED vars

Next == rewardService
           \/ (\E self \in Users: orderWorker(self))
           \/ Terminating

Spec == Init /\ [][Next]_vars

Termination == <>(\A self \in ProcSet: pc[self] = "Done")

\* END TRANSLATION 
=============================================================================
