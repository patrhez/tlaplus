# 07. 实战方法论：AI + TLA+ 新系统设计工作流与业界案例参考

在完成了 Phase 1 ~ Phase 5 的动手建模之后，一个很现实的工程问题是：
> **以后从零设计一个新系统时，如果纯手工写 TLA+、硬啃 TLC 输出，门槛太高；实际团队里该如何低成本、高收益地把 AI + TLA+ 用起来？**

本文沉淀一套可直接复用于技术方案评审（RFC）的 **「人 + AI + TLA+」5 步设计工作流**，并整理工业界最具代表性的实战案例与必读资料。

---

## 1. 为什么「人 + AI + TLA+」是天作之合？

| 角色 | 核心长板 | 核心短板 | 在工作流中的职责 |
| :--- | :--- | :--- | :--- |
| **人类架构师** | 理解业务边界、资损底线、工程权衡与取舍成本 | 脑推深层并发交织极易漏掉边界条件 | 定义系统边界、持久化状态、故障假设、核心不变量与最终设计决策 |
| **AI（LLM）** | 秒级将自然语言设计翻译成 TLA+，将冗长 Trace 翻译成业务时序图 | 容易产生幻觉，直接靠推理找深层并发 Bug 不可靠 | 编写/迭代 `.tla` 与 `.cfg`、解释 TLC 反例、提出候选修复方案 |
| **TLC 模型检测器** | 绝对客观、零幻觉，穷举小模型下全部交织路径并给出最短反例 | 语法与输出对人类不够友好 | 担任唯一可信的**数学裁判（Ground-Truth Oracle）** |

**一句话总结**：人定规矩与底线，AI 干语法翻译与苦力活，TLC 负责毫不留情地找出设计漏洞。

---

## 2. 从零设计新系统的「人 + AI + TLA+」5 步工作流

### Step 1（人主导）：切出最危险的 5% 核心协议，写 1 页纸架构草稿
* **黄金铁律**：绝不用 TLA+ 建模整个 CRUD 业务系统，只抽取出**最容易引发资损、数据不一致、死锁或脑裂的核心状态机与跨服务交互**（例如：下单扣库存 + 异步发奖 + 关单、资金清结算、分布式锁续期、Saga/TCC 补偿、缓存与 DB 双写）。
* 给 AI 的结构化输入清单（建议在写技术方案 RFC 时直接填表）：
  1. **参与者 / 服务**：有哪些独立进程或服务？（如订单服务、下游发奖服务、异步补偿 Worker）
  2. **持久化状态**：每个服务各自管理哪张表/哪些状态字段？哪些修改在同一个本地事务内？
  3. **接口与行为**：每个接口的入参、幂等键、成功/明确失败/超时未知语义分别是什么？
  4. **故障与并发模型**：允许哪些异常同时发生？（并发请求、网络丢包、乱序、回包丢失、客户端超时、服务重启）

### Step 2（人必须严格把关）：先定死“业务底线”（Safety & Liveness）
* **最大防坑点（LLM 假阳性 / Reward Hacking）**：如果把不变量也完全甩给 AI，AI 很容易写出偏弱甚至永真的不变量，或者在建模时偷偷把并发窗口省掉，导致 TLC 报 `No error found` 带来虚假安全感。
* **本项目的亲身教训**：
  - Phase 1：`StockConservation`（`stock + ActiveOrders = InitStock`）在超卖 `stock = -1` 时依然为 `TRUE`，必须人明确补上 `NoOversell (stock >= 0)`；
  - Phase 2：超时误回滚时，前 4 条不变量全部通过，直到人明确写出 `NoFreeReward`（“取消态绝不能已发奖”）才揪出白嫖资损。
* **原则**：业务上“绝对不能发生的坏事（Safety）”与“最终必须收敛的好事（Liveness）”必须由人类逐条审定，AI 只负责把它们精准翻译成 TLA+ 表达式。

### Step 3（AI 执笔 + TLC 自检）：生成初版模型，并故意“种一个已知 Bug”
* 让 AI 生成 `.tla` + `.cfg` 并立即通过 `SANY`（语法检查）和 `TLC`（模型检查）。
* **每次建模必做的 2 项反验证（Sanity Check）**：
  1. **故意注入一个已知漏洞**（例如关掉幂等校验或拆开原子锁），确认 **TLC 真的能抓出对应的反例**——证明你的模型和不变量确实有效，不是空壳；
  2. **检查覆盖率 / 状态数**：确认所有关键业务分支（成功、明确业务失败、超时丢包、并发取消等）都确实被探索到了。

### Step 4（TLC 找 Bug → AI 翻译反例 → 人拍板改设计）
* 当 TLC 抛出反例 Trace 时，不要手动硬啃几十行原始状态快照，直接让 AI：
  1. 把反例翻译成**中文业务时序步骤**（每一步只突出变化字段的 Diff）；
  2. 给出 2~3 种可选的工程修复方案及其代价（如“引入中间态 `CANCELLING` + 下游关单” vs “放宽业务约束禁止取消”）。
* 由**人拍板架构方案**，AI 更新 TLA+ 模型并重跑 TLC，循环迭代直到 Safety 与 Liveness 全部通过。

### Step 5（落地编码）：把 TLA+ 沉淀为“可执行的技术方案文档”
* 业界共识：**不必强求 TLA+ 自动生成生产代码**，也不必盲目搭建重型的全链路日志 Trace 校验流水线；
* 最高 ROI 的做法是：将验证通过的状态机流转表、本地事务原子边界、下游线性化裁决点与核心不变量，直接写入**技术方案（RFC）**，并把 TLC 的关键路径转化为**集成测试 / 混沌测试 / 并发单测用例**。

---

### 附：可直接复用的新系统 AI + TLA+ 启动 Prompt 模板

```text
我准备设计一个新系统的核心分布式流程，请你帮我用 TLA+（或 PlusCal）建模并用 TLC 验证设计漏洞：

1. 系统与职责：
   - 服务 A（持有状态：...，本地事务边界：...）
   - 服务 B（持有状态：...，提供接口：...，幂等策略：...）
2. 正常与异常流程：
   - 流程步骤：...
   - 故障假设：并发请求 / 网络丢包 / 乱序 / 响应超时（结果未知） / 进程重启
3. 必须满足的业务底线（Safety 不变量）：
   - 底线 1：...
   - 底线 2：...
4. 最终一致性要求（Liveness）：
   - 在有限次故障恢复与公平调度下，最终必须...

要求：
- 先按我的初版直觉设计建模，不要私自帮我“悄悄修好”潜在漏洞；
- 运行 TLC 后，如果发现反例，把 Trace 翻译成清晰的中文时序步骤并给出候选修复架构；
- 如果初版直接通过，请先通过故意破坏某个约束来证明不变量确实能生效。
```

---

## 3. 业界经典落地实践与必读案例文章

### 1. Amazon Web Services（AWS）——工业界 TLA+ 落地里程碑
* **论文**：*How Amazon Web Services Uses Formal Methods*（Chris Newcombe, Tim Rath, Fan Zhang, Bogdan Munteanu, Marc Brooker, Michael Deardeuff — *Communications of the ACM*, 2015）
  - [Amazon Science 官方页面](https://www.amazon.science/publications/how-amazon-web-services-uses-formal-methods)
  - [Leslie Lamport 官网托管 PDF](https://lamport.azurewebsites.net/tla/formal-methods-amazon.pdf)
* **核心经验**：
  - 广泛应用于 **DynamoDB、S3、EBS** 及内部分布式锁管理器；
  - 抓出过逃过严密 Code Review 与高强度压测、需要 **35 步** 才触发的深层并发数据丢失 Bug；
  - 关键推广心法：不要向工程师推销“形式化数学证明”，而要定位为 **“Debugging Designs（给架构设计 Debug）”**；实践证明它不仅减少线上事故，还因为给了团队重构信心而**加快了研发与性能优化速度**。

### 2. AWS 资深工程师 Marc Brooker 博客——最接地气的团队落地心得
* **博客主页**：[brooker.co.za](https://brooker.co.za/)（站内推荐重点阅读以下文章）：
  - ***Getting into Formal Specification, and Getting My Team Into It Too***（2022）：如何带普通工程团队上手 TLA+，用可运行模型替代白板状态转移表；
  - ***Formal Methods Only Solve Half My Problems***（2022）：清醒界定 TLA+ 的能力边界——它解决**协议正确性**，但不解决延迟分布、硬件扩容与成本建模；
  - ***Formal Methods: Just Good Engineering Practice?***（2024）：讨论在什么阶段、什么类型的问题上投入形式化设计最划算。

### 3. MongoDB——极其诚实的正反面教训：模型如何与真实代码对齐？
* **论文**：*eXtreme Modelling in Practice*（VLDB 2020，A. Jesse Jiryu Davis, Max Hirschhorn, Judah Schvimer）
  - [arXiv:2006.00915](https://arxiv.org/abs/2006.00915)
* **核心经验与避坑**：
  - MongoDB 长期使用 TLA+ 验证复制集协议（Raft 变种）与分布式事务；
  - 团队对比了两种“代码与 TLA+ 对齐”的工程实践：
    1. **基于模型生成测试用例（Model-Based Test Generation）→ 大获成功**：在 MongoDB Realm Sync 上实现高分支覆盖并抓出真实 Bug；
    2. **生产 C++ 日志全量 Trace 校验（Model-Based Trace Checking）→ 最终放弃**：因为高层抽象 Spec 与底层 C++ 实现存在巨大“细节鸿沟（Verifiability Gap）”，维护日志映射胶水代码的成本超过了收益。

### 4. Confluent / Kafka / BookKeeper / RabbitMQ——Jack Vanlightly 实战系列
* **博客主页**：[jack-vanlightly.com](https://jack-vanlightly.com/)
  - 例如状态空间优化实战：[An introduction to symmetry in TLA+](https://jack-vanlightly.com/blog/2024/12/5/an-introduction-to-symmetry-in-tla)
* **核心经验**：系统记录了用 TLA+ 反向建模和验证 Apache Kafka 副本协议、Apache BookKeeper、RabbitMQ 与 Viewstamped Replication 的完整实战过程，并总结了迭代编写 Spec 的 *TLA+ Specification Cycle*。

### 5. 其他代表性工业界案例
* **Microsoft Azure Cosmos DB**：使用 TLA+ 形式化精确定义了 5 种对外承诺的一致性模型（Strong / Bounded Staleness / Session / Consistent Prefix / Eventual）及多活写入协议，不仅验证内部算法，还借此发现了公开文档中的语义模糊之处。
* **阿里云 PolarDB**：使用 TLA+ 验证分布式存储底层共识与复制协议 **PRaft**，并探索了组合抽象（Interaction-Preserving Abstraction）技术来缓解大型工业协议的状态爆炸问题。
* **Elasticsearch**：用 TLA+ 验证集群选主（Master Election）与协调层，防止网络分区与节点频繁上下线时的脑裂与集群状态损坏。
* **Hillel Wayne（`learntla.com` 作者）的业务小案例库**：[hillelwayne.com](https://hillelwayne.com) —— 专门收集了许多**非数据库底层**的实用软件工程模型（如零停机发布、批处理安装器、交易撮合、前端 Redux 状态机等），证明 TLA+ 同样适用于日常互联网业务系统设计。
