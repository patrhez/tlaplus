------------------------- MODULE OrderOutboxRetry -------------------------
EXTENDS Integers, FiniteSets, TLC

CONSTANTS
    Users,      \* 并发下单用户集合，例如 {"u1", "u2"}
    InitStock,  \* 初始库存，例如 1
    MaxFaults   \* 模型中最多注入的网络故障次数（丢包 / 回包丢失 / 提前超时），例如 2

(*--algorithm OrderOutboxRetry
variables
    stock = InitStock,
    orders = [u \in Users |-> "NONE"],
    rewards = [u \in Users |-> 0],
    \* 下游持久化幂等表：锁定每个幂等键的首次处理终态（OK 或 BIZ_FAIL）
    idemResult = [u \in Users |-> "NONE"],
    \* 不可靠网络抽象
    reqMsgs = {},
    respMsgs = {},
    \* 已注入的网络故障计数（保证在有限次故障后网络恢复正常，从而验证 Liveness）
    faults = 0;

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
        /\ faults \in 0..MaxFaults

    \* ===================== Safety（安全性 / 不变量） =====================

    \* Safety 1: 绝不超卖
    NoOversell == stock >= 0

    \* Safety 2: 同一个幂等键最多只发奖一次
    NoDuplicateReward == \A u \in Users : rewards[u] <= 1

    \* Safety 3: 账实一致（剩余库存 + 占用库存的有效订单 == 初始库存）
    ActiveOrders == {u \in Users : orders[u] \in {"PENDING", "COMPLETED"}}
    StockConservation == stock + Cardinality(ActiveOrders) = InitStock

    \* Safety 4: 订单完成时，下游必然已经成功发奖
    CompletedMeansRewarded ==
        \A u \in Users : orders[u] = "COMPLETED" => rewards[u] = 1

    \* Safety 5: 订单未成立/已取消退库存时，下游绝不能已经发奖成功（无白嫖资损）
    NoFreeReward ==
        \A u \in Users : orders[u] \in {"NONE", "REJECTED", "CANCELLED"} => rewards[u] = 0

    \* Safety 6: 下游幂等表与实际发奖次数严格一致
    IdemConsistentWithRewards ==
        \A u \in Users :
            /\ (idemResult[u] = "OK" => rewards[u] = 1)
            /\ (idemResult[u] \in {"NONE", "BIZ_FAIL"} => rewards[u] = 0)

    \* ===================== Liveness（活性 / 最终一致性） =====================

    \* Liveness 1: 所有订单最终都会收敛到明确终态，绝不会永久卡死在 PENDING
    AllOrdersTerminal ==
        <>(\A u \in Users : orders[u] \in {"COMPLETED", "CANCELLED", "REJECTED"})

    \* Liveness 2: 最终账实与发奖完全一致（成功态恰好发奖1次，失败/取消/拒绝态发奖0次）
    EventualAccountingConsistency ==
        <>(\A u \in Users :
            \/ (orders[u] = "COMPLETED" /\ rewards[u] = 1)
            \/ (orders[u] \in {"CANCELLED", "REJECTED"} /\ rewards[u] = 0))

    \* Liveness 3: 最终无库存泄漏（剩余库存 == 初始库存 - 最终完成订单数）
    NoStockLeakEventually ==
        <>(stock = InitStock - Cardinality({u \in Users : orders[u] = "COMPLETED"}))
end define;

\* fair process：公平性假设——订单与异步补偿任务不会永久宕机，只要可执行最终都会推进
fair process orderWorker \in Users
begin
    \* 1. 本地数据库原子事务：扣库存 + 落 PENDING 订单（等价于写入 Outbox 本地消息表）
    ReserveStock:
        if stock > 0 then
            stock := stock - 1;
            orders[self] := "PENDING";
        else
            orders[self] := "REJECTED";
            goto Done;
        end if;

    \* 2. 异步重试 / 对账循环：只要订单还是 PENDING，就持续携带同一幂等键 self 重试
    RetryLoop:
        while orders[self] = "PENDING" do
    SendReq:
            either
                \* 正常发送 RPC 请求到下游
                reqMsgs := reqMsgs \union {self};
            or
                \* 故障注入：请求在半路丢包
                await faults < MaxFaults;
                faults := faults + 1;
            end either;

    WaitResp:
            either
                \* 收到下游明确响应（OK 或 BIZ_FAIL）
                with resp \in {r \in respMsgs : r.user = self} do
                    if resp.status = "OK" then
                        orders[self] := "COMPLETED";
                    else
                        \* 仅收到下游【明确业务失败】才安全取消订单并退还库存！
                        orders[self] := "CANCELLED";
                        stock := stock + 1;
                    end if;
                end with;
            or
                \* 上次请求或回包确实丢了（既不在 reqMsgs 也无 resp），超时触发下一轮重试
                await self \notin reqMsgs /\ ~(\E r \in respMsgs : r.user = self);
                skip;
            or
                \* 故障注入：请求/回包还在路上，但客户端提前触发 RPC 超时
                \* ✅ 关键：超时绝不回滚库存，保持 PENDING 进入下一轮重试！
                await faults < MaxFaults;
                faults := faults + 1;
            end either;
        end while;
end process;

\* fair process：下游发奖服务最终会消费队列中的请求
fair process rewardService = "reward"
begin
    ServeLoop:
        while (\E u \in Users : orders[u] \in {"NONE", "PENDING"}) \/ reqMsgs # {} do
            with u \in reqMsgs do
                reqMsgs := reqMsgs \ {u};
                if idemResult[u] # "NONE" then
                    \* ✅ 命中幂等键：绝不重复发奖，直接重放首次锁定的终态结果（OK 或 BIZ_FAIL）
                    either
                        respMsgs := respMsgs \union {[user |-> u, status |-> idemResult[u]]};
                    or
                        \* 故障注入：重放回包丢失
                        await faults < MaxFaults;
                        faults := faults + 1;
                    end either;
                else
                    \* 首次处理该幂等键：业务成功 vs 明确业务失败（风控/资格不足）
                    either
                        rewards[u] := rewards[u] + 1;
                        idemResult[u] := "OK";
                        either
                            respMsgs := respMsgs \union {[user |-> u, status |-> "OK"]};
                        or
                            \* 故障注入：发奖成功但回包丢失
                            await faults < MaxFaults;
                            faults := faults + 1;
                        end either;
                    or
                        \* 明确业务失败：不发奖，同时持久化 BIZ_FAIL 到幂等表防止结果翻转
                        idemResult[u] := "BIZ_FAIL";
                        either
                            respMsgs := respMsgs \union {[user |-> u, status |-> "BIZ_FAIL"]};
                        or
                            await faults < MaxFaults;
                            faults := faults + 1;
                        end either;
                    end either;
                end if;
            end with;
        end while;
end process;

end algorithm; *)
\* BEGIN TRANSLATION (chksum(pcal) = "4f70ec6" /\ chksum(tla) = "12cbd9f")
VARIABLES pc, stock, orders, rewards, idemResult, reqMsgs, respMsgs, faults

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




AllOrdersTerminal ==
    <>(\A u \in Users : orders[u] \in {"COMPLETED", "CANCELLED", "REJECTED"})


EventualAccountingConsistency ==
    <>(\A u \in Users :
        \/ (orders[u] = "COMPLETED" /\ rewards[u] = 1)
        \/ (orders[u] \in {"CANCELLED", "REJECTED"} /\ rewards[u] = 0))


NoStockLeakEventually ==
    <>(stock = InitStock - Cardinality({u \in Users : orders[u] = "COMPLETED"}))


vars == << pc, stock, orders, rewards, idemResult, reqMsgs, respMsgs, faults
        >>

ProcSet == (Users) \cup {"reward"}

Init == (* Global variables *)
        /\ stock = InitStock
        /\ orders = [u \in Users |-> "NONE"]
        /\ rewards = [u \in Users |-> 0]
        /\ idemResult = [u \in Users |-> "NONE"]
        /\ reqMsgs = {}
        /\ respMsgs = {}
        /\ faults = 0
        /\ pc = [self \in ProcSet |-> CASE self \in Users -> "ReserveStock"
                                        [] self = "reward" -> "ServeLoop"]

ReserveStock(self) == /\ pc[self] = "ReserveStock"
                      /\ IF stock > 0
                            THEN /\ stock' = stock - 1
                                 /\ orders' = [orders EXCEPT ![self] = "PENDING"]
                                 /\ pc' = [pc EXCEPT ![self] = "RetryLoop"]
                            ELSE /\ orders' = [orders EXCEPT ![self] = "REJECTED"]
                                 /\ pc' = [pc EXCEPT ![self] = "Done"]
                                 /\ stock' = stock
                      /\ UNCHANGED << rewards, idemResult, reqMsgs, respMsgs, 
                                      faults >>

RetryLoop(self) == /\ pc[self] = "RetryLoop"
                   /\ IF orders[self] = "PENDING"
                         THEN /\ pc' = [pc EXCEPT ![self] = "SendReq"]
                         ELSE /\ pc' = [pc EXCEPT ![self] = "Done"]
                   /\ UNCHANGED << stock, orders, rewards, idemResult, reqMsgs, 
                                   respMsgs, faults >>

SendReq(self) == /\ pc[self] = "SendReq"
                 /\ \/ /\ reqMsgs' = (reqMsgs \union {self})
                       /\ UNCHANGED faults
                    \/ /\ faults < MaxFaults
                       /\ faults' = faults + 1
                       /\ UNCHANGED reqMsgs
                 /\ pc' = [pc EXCEPT ![self] = "WaitResp"]
                 /\ UNCHANGED << stock, orders, rewards, idemResult, respMsgs >>

WaitResp(self) == /\ pc[self] = "WaitResp"
                  /\ \/ /\ \E resp \in {r \in respMsgs : r.user = self}:
                             IF resp.status = "OK"
                                THEN /\ orders' = [orders EXCEPT ![self] = "COMPLETED"]
                                     /\ stock' = stock
                                ELSE /\ orders' = [orders EXCEPT ![self] = "CANCELLED"]
                                     /\ stock' = stock + 1
                        /\ UNCHANGED faults
                     \/ /\ self \notin reqMsgs /\ ~(\E r \in respMsgs : r.user = self)
                        /\ TRUE
                        /\ UNCHANGED <<stock, orders, faults>>
                     \/ /\ faults < MaxFaults
                        /\ faults' = faults + 1
                        /\ UNCHANGED <<stock, orders>>
                  /\ pc' = [pc EXCEPT ![self] = "RetryLoop"]
                  /\ UNCHANGED << rewards, idemResult, reqMsgs, respMsgs >>

orderWorker(self) == ReserveStock(self) \/ RetryLoop(self) \/ SendReq(self)
                        \/ WaitResp(self)

ServeLoop == /\ pc["reward"] = "ServeLoop"
             /\ IF (\E u \in Users : orders[u] \in {"NONE", "PENDING"}) \/ reqMsgs # {}
                   THEN /\ \E u \in reqMsgs:
                             /\ reqMsgs' = reqMsgs \ {u}
                             /\ IF idemResult[u] # "NONE"
                                   THEN /\ \/ /\ respMsgs' = (respMsgs \union {[user |-> u, status |-> idemResult[u]]})
                                              /\ UNCHANGED faults
                                           \/ /\ faults < MaxFaults
                                              /\ faults' = faults + 1
                                              /\ UNCHANGED respMsgs
                                        /\ UNCHANGED << rewards, idemResult >>
                                   ELSE /\ \/ /\ rewards' = [rewards EXCEPT ![u] = rewards[u] + 1]
                                              /\ idemResult' = [idemResult EXCEPT ![u] = "OK"]
                                              /\ \/ /\ respMsgs' = (respMsgs \union {[user |-> u, status |-> "OK"]})
                                                    /\ UNCHANGED faults
                                                 \/ /\ faults < MaxFaults
                                                    /\ faults' = faults + 1
                                                    /\ UNCHANGED respMsgs
                                           \/ /\ idemResult' = [idemResult EXCEPT ![u] = "BIZ_FAIL"]
                                              /\ \/ /\ respMsgs' = (respMsgs \union {[user |-> u, status |-> "BIZ_FAIL"]})
                                                    /\ UNCHANGED faults
                                                 \/ /\ faults < MaxFaults
                                                    /\ faults' = faults + 1
                                                    /\ UNCHANGED respMsgs
                                              /\ UNCHANGED rewards
                        /\ pc' = [pc EXCEPT !["reward"] = "ServeLoop"]
                   ELSE /\ pc' = [pc EXCEPT !["reward"] = "Done"]
                        /\ UNCHANGED << rewards, idemResult, reqMsgs, respMsgs, 
                                        faults >>
             /\ UNCHANGED << stock, orders >>

rewardService == ServeLoop

(* Allow infinite stuttering to prevent deadlock on termination. *)
Terminating == /\ \A self \in ProcSet: pc[self] = "Done"
               /\ UNCHANGED vars

Next == rewardService
           \/ (\E self \in Users: orderWorker(self))
           \/ Terminating

Spec == /\ Init /\ [][Next]_vars
        /\ \A self \in Users : WF_vars(orderWorker(self))
        /\ WF_vars(rewardService)

Termination == <>(\A self \in ProcSet: pc[self] = "Done")

\* END TRANSLATION 
=============================================================================
