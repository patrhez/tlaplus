# 01. 环境搭建、命令行工具与 VS Code 插件

## 1. TLA+ 命令行核心工具链

TLA+ 的核心工具全部打包在单个 JAR 文件 **`tla2tools.jar`** 中，依赖 Java（JDK 11+）。

我们最常用的三个命令行入口：

| 工具类 | 作用 | 示例命令 |
| :--- | :--- | :--- |
| `pcal.trans` | **PlusCal 翻译器**：读取 `.tla` 文件中的 PlusCal 注释块，生成标准 TLA+ 数学规约并写回同一个 `.tla` 文件的 `\* BEGIN TRANSLATION ... \* END TRANSLATION` 区域 | `java -cp tools/tla2tools.jar pcal.trans specs/01_naive/OrderNaive.tla` |
| `tla2sany.SANY` | **语法与语义检查器**：检查 `.tla` 文件是否有语法或引用错误 | `java -cp tools/tla2tools.jar tla2sany.SANY specs/01_naive/OrderNaive.tla` |
| `tlc2.TLC` | **TLC 模型检测器**：穷举状态空间，检查不变量（Safety）与时序性质（Liveness），发现违例时输出最短反例路径 | `java -cp tools/tla2tools.jar tlc2.TLC -config OrderNaive.cfg OrderNaive.tla` |

### 本项目快捷命令（Makefile）

项目根目录提供了 `Makefile`，自动探测 Homebrew 的 OpenJDK（`/opt/homebrew/opt/openjdk/bin/java`）或系统 `java`：

```bash
# 下载/更新 tla2tools.jar
make setup-jar

# 1. 将 PlusCal 翻译成 TLA+
make translate SPEC=specs/01_naive/OrderNaive.tla

# 2. 运行 TLC 模型检查（默认查找同名 .cfg 文件）
make check SPEC=specs/01_naive/OrderNaive.tla

# 3. 翻译 + 检查一键执行
make run SPEC=specs/01_naive/OrderNaive.tla

# 4. 检查单个纯 TLA+ 文件（不运行 PlusCal 翻译）
make check SPEC=specs/04_pure_tla/OrderPure.tla
```

---

## 2. VS Code 的 TLA+ 插件有什么特殊功能？

官方插件名称为 **TLA+**（Publisher: `alygin`，Extension ID: `alygin.vscode-tlaplus`）。它本质上也是调用底层的 `tla2tools.jar`，但在**开发体验与排障效率**上有几个命令行无法替代的强项：

1. **可视化反例追踪器（Error-Trace Explorer）——最值钱的功能**
   - 命令行里 TLC 报反例时，会打印一大段纯文本的状态快照，变量一多很难看出“第 4 步到第 5 步到底改了哪个字段”。
   - VS Code 插件会把反例渲染成**可折叠树状结构**，自动**高亮每一步发生变化的变量（Diff）**，并且支持你在反例上直接输入临时 TLA+ 表达式（Trace Expression）实时求值排查原因。
2. **模型检查实时面板（Model Checking Results View）**
   - 实时展示已探索状态数、队列深度、状态图直径、各个 Action 的命中次数（Coverage / Profiling），帮你一眼发现某个分支是不是从来没被走到（写模型最常见的假阳性坑）。
3. **一键 PlusCal 翻译与自动同步**
   - 快捷键（`Cmd+Shift+P` → `TLA+: Parse module` / `Translate PlusCal`）即可翻译，并自动定位语法错误行号。
4. **语法高亮、跳转定义与格式化预览**
   - 支持 `.tla` 和 `.cfg` 的语法高亮、符号大纲、跳转到 Operator 定义。
   - 支持导出 PDF（Pretty-Print，把 `/\`、`\in`、`[]` 渲染成数学符号 $\land$、$\in$、$\square$，看复杂公式非常舒服）。
5. **内置最新 `tla2tools.jar` & 表达式求值器（Evaluate Expression）**
   - 可以不用写完整状态机，直接用 `TLA+: Evaluate expression` 当交互式 REPL 练习 TLA+ 的集合、函数、记录语法。

> **推荐工作流**：用 **VS Code 插件** 写代码和看反例 Diff，用 **命令行 / Makefile** 做自动化批量检查和脚本验证，两者完全共享同一套 `.tla` + `.cfg` 文件，互不冲突。

---

## 3. PlusCal vs 纯 TLA+ 速览（学习过程中持续补充）

* **PlusCal**：像伪代码（`variables`、`process`、`while`、`if/else`、`either/or`），通过 **Label（标签）** 显式定义原子操作边界。特别适合建模**业务流程、RPC 调用、多线程/多服务交互**。
* **纯 TLA+**：直接写数学公式描述初始状态 `Init` 和状态转移关系 `Next`（`x' = x + 1`）。PlusCal 翻译后生成的正是纯 TLA+，所以在同一个文件里就能对照学习两者的映射关系！
