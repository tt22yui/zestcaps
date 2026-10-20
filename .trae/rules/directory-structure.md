---
alwaysApply: true
---

# 目录结构约定

- 入口 `Main.ahk` 固定在仓库根目录（`src/` 之外），它是编译入口与热键定义处，不得再挪回 `src/`。
- 新增功能/模块时，统一在 `src/` 目录下新建子目录，并将对应的脚本放入该子目录中。
- 子目录以功能命名（如 `InputSwitch`、`Clipboard`、`Screenshot`），与现有模块风格保持一致。
- 模块内的共享/第三方代码统一放入 `Common/` 目录中。
- 运行期数据（`config.ini`、`Data/` 剪贴板历史、`Log/` 日志）与入口同级，即 `A_ScriptDir` 下；读写路径一律由 `A_ScriptDir` 推导，不得硬编码 `src/`（入口位置已改过一次，硬编码会再次脱节）。
