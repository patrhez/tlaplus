----------------------------- MODULE OrderNaive -----------------------------
EXTENDS Integers, FiniteSets, TLC

CONSTANTS
    Users,      \* 并发下单的用户集合，例如 {"u1", "u2"}
    InitStock   \* 初始库存数量，例如 1

(*--algorithm OrderNaive
variables
    stock = InitStock,
    orders = [u \in Users |-> "NONE"],
    rewards = [u \in Users |-> 0];

define
    TypeOK ==
        /\ stock \in Int
        /\ orders \in [Users -> {"NONE", "CREATED", "COMPLETED", "REJECTED"}]
        /\ rewards \in [Users -> Nat]

    \* Safety 1: 绝不超卖
    NoOversell == stock >= 0

    \* Safety 2: 同一个用户(订单)最多发奖一次
    NoDuplicateReward == \A u \in Users : rewards[u] <= 1

    \* Safety 3: 账实一致（剩余库存 + 有效订单数 == 初始库存）
    ActiveOrders == {u \in Users : orders[u] \in {"CREATED", "COMPLETED"}}
    StockConservation == stock + Cardinality(ActiveOrders) = InitStock

    \* Safety 4: 订单完成时必须已经发奖
    CompletedMeansRewarded ==
        \A u \in Users : orders[u] = "COMPLETED" => rewards[u] = 1
end define;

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

end algorithm; *)
\* BEGIN TRANSLATION (chksum(pcal) = "4c54c32d" /\ chksum(tla) = "cf87ebb4")
VARIABLES pc, stock, orders, rewards

(* define statement *)
TypeOK ==
    /\ stock \in Int
    /\ orders \in [Users -> {"NONE", "CREATED", "COMPLETED", "REJECTED"}]
    /\ rewards \in [Users -> Nat]


NoOversell == stock >= 0


NoDuplicateReward == \A u \in Users : rewards[u] <= 1


ActiveOrders == {u \in Users : orders[u] \in {"CREATED", "COMPLETED"}}
StockConservation == stock + Cardinality(ActiveOrders) = InitStock


CompletedMeansRewarded ==
    \A u \in Users : orders[u] = "COMPLETED" => rewards[u] = 1


vars == << pc, stock, orders, rewards >>

ProcSet == (Users)

Init == (* Global variables *)
        /\ stock = InitStock
        /\ orders = [u \in Users |-> "NONE"]
        /\ rewards = [u \in Users |-> 0]
        /\ pc = [self \in ProcSet |-> "CheckStock"]

CheckStock(self) == /\ pc[self] = "CheckStock"
                    /\ IF stock > 0
                          THEN /\ pc' = [pc EXCEPT ![self] = "DeductAndOrder"]
                               /\ UNCHANGED orders
                          ELSE /\ orders' = [orders EXCEPT ![self] = "REJECTED"]
                               /\ pc' = [pc EXCEPT ![self] = "Done"]
                    /\ UNCHANGED << stock, rewards >>

DeductAndOrder(self) == /\ pc[self] = "DeductAndOrder"
                        /\ stock' = stock - 1
                        /\ orders' = [orders EXCEPT ![self] = "CREATED"]
                        /\ pc' = [pc EXCEPT ![self] = "GrantReward"]
                        /\ UNCHANGED rewards

GrantReward(self) == /\ pc[self] = "GrantReward"
                     /\ rewards' = [rewards EXCEPT ![self] = rewards[self] + 1]
                     /\ orders' = [orders EXCEPT ![self] = "COMPLETED"]
                     /\ pc' = [pc EXCEPT ![self] = "Done"]
                     /\ stock' = stock

user(self) == CheckStock(self) \/ DeductAndOrder(self) \/ GrantReward(self)

(* Allow infinite stuttering to prevent deadlock on termination. *)
Terminating == /\ \A self \in ProcSet: pc[self] = "Done"
               /\ UNCHANGED vars

Next == (\E self \in Users: user(self))
           \/ Terminating

Spec == Init /\ [][Next]_vars

Termination == <>(\A self \in ProcSet: pc[self] = "Done")

\* END TRANSLATION 
=============================================================================
