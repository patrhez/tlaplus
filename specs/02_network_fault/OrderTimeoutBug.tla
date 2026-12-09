-------------------------- MODULE OrderTimeoutBug --------------------------
EXTENDS Integers, FiniteSets, TLC

CONSTANTS
    Users,      \* 并发下单用户集合，例如 {"u1", "u2"}
    InitStock   \* 初始库存，例如 1

(*--algorithm OrderTimeoutBug
variables
    stock = InitStock,
    orders = [u \in Users |-> "NONE"],
    rewards = [u \in Users |-> 0],
    \* 下游发奖服务的幂等表：记录每个幂等键(这里用 user 作为 orderId)的处理结果
    idemResult = [u \in Users |-> "NONE"],
    \* 不可靠网络抽象：发往下游的请求集合 & 返回上游的响应集合
    reqMsgs = {},
    respMsgs = {};

define
    OrderStates == {"NONE", "PENDING", "COMPLETED", "CANCELLED", "REJECTED"}
    ResultStates == {"NONE", "OK", "BIZ_FAIL"}

    TypeOK ==
        /\ stock \in Int
        /\ orders \in [Users -> OrderStates]
        /\ rewards \in [Users -> Nat]
        /\ idemResult \in [Users -> ResultStates]
        /\ reqMsgs \subseteq Users
        /\ respMsgs \subseteq [user : Users, status : {"OK", "BIZ_FAIL"}]

    \* Safety 1: 绝不超卖
    NoOversell == stock >= 0

    \* Safety 2: 同一个幂等键最多只发奖一次
    NoDuplicateReward == \A u \in Users : rewards[u] <= 1

    \* Safety 3: 账实一致（剩余库存 + 占用库存的订单数 == 初始库存）
    ActiveOrders == {u \in Users : orders[u] \in {"PENDING", "COMPLETED"}}
    StockConservation == stock + Cardinality(ActiveOrders) = InitStock

    \* Safety 4: 订单完成时，下游必然已经成功发奖
    CompletedMeansRewarded ==
        \A u \in Users : orders[u] = "COMPLETED" => rewards[u] = 1

    \* Safety 5 (核心资损底线): 订单未成立/已取消/已退库存时，下游绝不能已经发奖成功（无白嫖资损）
    NoFreeReward ==
        \A u \in Users : orders[u] \in {"NONE", "REJECTED", "CANCELLED"} => rewards[u] = 0
end define;

\* 订单系统：为每个并发用户处理一次下单流程
process orderWorker \in Users
begin
    \* 1. 本地数据库原子事务：检查库存、扣减库存、创建 PENDING 订单
    ReserveStock:
        if stock > 0 then
            stock := stock - 1;
            orders[self] := "PENDING";
        else
            orders[self] := "REJECTED";
            goto Done;
        end if;

    \* 2. 发送 RPC 请求给下游发奖系统（携带幂等键 self）
    SendRewardReq:
        either
            reqMsgs := reqMsgs \union {self};
        or
            \* 网络故障：请求在半路丢包，下游压根没收到
            skip;
        end either;

    \* 3. 等待下游响应，或发生 RPC 超时
    WaitRewardResp:
        either
            \* 收到下游明确响应（成功 / 明确业务失败）
            with resp \in {r \in respMsgs : r.user = self} do
                if resp.status = "OK" then
                    orders[self] := "COMPLETED";
                else
                    \* 明确业务失败（如风控拦截/不符合发奖资格）：安全取消并退回库存
                    orders[self] := "CANCELLED";
                    stock := stock + 1;
                end if;
            end with;
        or
            \* ❌ 经典错误设计：RPC 超时了（结果未知），直接取消订单并回滚库存！
            orders[self] := "CANCELLED";
            stock := stock + 1;
        end either;
end process;

\* 下游发奖系统（带幂等表，模拟明确成功、明确业务失败、以及回包丢失）
process rewardService = "reward"
begin
    ServeLoop:
        while (\E u \in Users : orders[u] \in {"NONE", "PENDING"}) \/ reqMsgs # {} do
            with u \in reqMsgs do
                reqMsgs := reqMsgs \ {u};
                if idemResult[u] # "NONE" then
                    \* 命中幂等键：不重复发奖，直接重放历史结果（回包仍可能丢失）
                    either
                        respMsgs := respMsgs \union {[user |-> u, status |-> idemResult[u]]};
                    or
                        skip;
                    end either;
                else
                    \* 首次处理该幂等键：非确定性决定 业务成功 vs 明确业务失败
                    either
                        \* 明确成功：发奖 + 持久化幂等结果
                        rewards[u] := rewards[u] + 1;
                        idemResult[u] := "OK";
                        either
                            respMsgs := respMsgs \union {[user |-> u, status |-> "OK"]};
                        or
                            \* 💥 发奖已经成功，但回包在网络中丢失！
                            skip;
                        end either;
                    or
                        \* 明确业务失败（风控/资格校验不通过）：不发奖 + 持久化失败结果
                        idemResult[u] := "BIZ_FAIL";
                        either
                            respMsgs := respMsgs \union {[user |-> u, status |-> "BIZ_FAIL"]};
                        or
                            skip;
                        end either;
                    end either;
                end if;
            end with;
        end while;
end process;

end algorithm; *)
\* BEGIN TRANSLATION (chksum(pcal) = "be4bfe99" /\ chksum(tla) = "870182d0")
VARIABLES pc, stock, orders, rewards, idemResult, reqMsgs, respMsgs

(* define statement *)
OrderStates == {"NONE", "PENDING", "COMPLETED", "CANCELLED", "REJECTED"}
ResultStates == {"NONE", "OK", "BIZ_FAIL"}

TypeOK ==
    /\ stock \in Int
    /\ orders \in [Users -> OrderStates]
    /\ rewards \in [Users -> Nat]
    /\ idemResult \in [Users -> ResultStates]
    /\ reqMsgs \subseteq Users
    /\ respMsgs \subseteq [user : Users, status : {"OK", "BIZ_FAIL"}]


NoOversell == stock >= 0


NoDuplicateReward == \A u \in Users : rewards[u] <= 1


ActiveOrders == {u \in Users : orders[u] \in {"PENDING", "COMPLETED"}}
StockConservation == stock + Cardinality(ActiveOrders) = InitStock


CompletedMeansRewarded ==
    \A u \in Users : orders[u] = "COMPLETED" => rewards[u] = 1


NoFreeReward ==
    \A u \in Users : orders[u] \in {"NONE", "REJECTED", "CANCELLED"} => rewards[u] = 0


vars == << pc, stock, orders, rewards, idemResult, reqMsgs, respMsgs >>

ProcSet == (Users) \cup {"reward"}

Init == (* Global variables *)
        /\ stock = InitStock
        /\ orders = [u \in Users |-> "NONE"]
        /\ rewards = [u \in Users |-> 0]
        /\ idemResult = [u \in Users |-> "NONE"]
        /\ reqMsgs = {}
        /\ respMsgs = {}
        /\ pc = [self \in ProcSet |-> CASE self \in Users -> "ReserveStock"
                                        [] self = "reward" -> "ServeLoop"]

ReserveStock(self) == /\ pc[self] = "ReserveStock"
                      /\ IF stock > 0
                            THEN /\ stock' = stock - 1
                                 /\ orders' = [orders EXCEPT ![self] = "PENDING"]
                                 /\ pc' = [pc EXCEPT ![self] = "SendRewardReq"]
                            ELSE /\ orders' = [orders EXCEPT ![self] = "REJECTED"]
                                 /\ pc' = [pc EXCEPT ![self] = "Done"]
                                 /\ stock' = stock
                      /\ UNCHANGED << rewards, idemResult, reqMsgs, respMsgs >>

SendRewardReq(self) == /\ pc[self] = "SendRewardReq"
                       /\ \/ /\ reqMsgs' = (reqMsgs \union {self})
                          \/ /\ TRUE
                             /\ UNCHANGED reqMsgs
                       /\ pc' = [pc EXCEPT ![self] = "WaitRewardResp"]
                       /\ UNCHANGED << stock, orders, rewards, idemResult, 
                                       respMsgs >>

WaitRewardResp(self) == /\ pc[self] = "WaitRewardResp"
                        /\ \/ /\ \E resp \in {r \in respMsgs : r.user = self}:
                                   IF resp.status = "OK"
                                      THEN /\ orders' = [orders EXCEPT ![self] = "COMPLETED"]
                                           /\ stock' = stock
                                      ELSE /\ orders' = [orders EXCEPT ![self] = "CANCELLED"]
                                           /\ stock' = stock + 1
                           \/ /\ orders' = [orders EXCEPT ![self] = "CANCELLED"]
                              /\ stock' = stock + 1
                        /\ pc' = [pc EXCEPT ![self] = "Done"]
                        /\ UNCHANGED << rewards, idemResult, reqMsgs, respMsgs >>

orderWorker(self) == ReserveStock(self) \/ SendRewardReq(self)
                        \/ WaitRewardResp(self)

ServeLoop == /\ pc["reward"] = "ServeLoop"
             /\ IF (\E u \in Users : orders[u] \in {"NONE", "PENDING"}) \/ reqMsgs # {}
                   THEN /\ \E u \in reqMsgs:
                             /\ reqMsgs' = reqMsgs \ {u}
                             /\ IF idemResult[u] # "NONE"
                                   THEN /\ \/ /\ respMsgs' = (respMsgs \union {[user |-> u, status |-> idemResult[u]]})
                                           \/ /\ TRUE
                                              /\ UNCHANGED respMsgs
                                        /\ UNCHANGED << rewards, idemResult >>
                                   ELSE /\ \/ /\ rewards' = [rewards EXCEPT ![u] = rewards[u] + 1]
                                              /\ idemResult' = [idemResult EXCEPT ![u] = "OK"]
                                              /\ \/ /\ respMsgs' = (respMsgs \union {[user |-> u, status |-> "OK"]})
                                                 \/ /\ TRUE
                                                    /\ UNCHANGED respMsgs
                                           \/ /\ idemResult' = [idemResult EXCEPT ![u] = "BIZ_FAIL"]
                                              /\ \/ /\ respMsgs' = (respMsgs \union {[user |-> u, status |-> "BIZ_FAIL"]})
                                                 \/ /\ TRUE
                                                    /\ UNCHANGED respMsgs
                                              /\ UNCHANGED rewards
                        /\ pc' = [pc EXCEPT !["reward"] = "ServeLoop"]
                   ELSE /\ pc' = [pc EXCEPT !["reward"] = "Done"]
                        /\ UNCHANGED << rewards, idemResult, reqMsgs, respMsgs >>
             /\ UNCHANGED << stock, orders >>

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
