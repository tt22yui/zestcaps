---
alwaysApply: true
---

# 目录结构约定

- 入口 `Main.ahk` 固定在仓库根目录（`src/` 之外），**只做指令声明与 `#Include` 清单**，不得再挪回 `src/`。
- 固定热键与启动动作在 `src/App/Boot.ahk`（`*$CapsLock::` 与 `AppStart()`）；后台 worker 分流在
  `src/App/Entry.ahk`，必须第一个 include（它的顶层分支要先于任何模块的顶层初始化执行）。
- 新增功能/模块时，统一在 `src/` 目录下新建子目录，并将对应的脚本放入该子目录中。
- 子目录以功能命名（如 `InputSwitch`、`Clipboard`、`Screenshot`），与现有模块风格保持一致。
- 第三方库统一放 `src/Lib/`（如 `Gdip_All_v2.ahk`）；自研共享代码放 `src/Common/`，两者不得混放。
- 运行期数据（`config.ini`、`Data/` 剪贴板历史、`Log/` 日志）与入口同级，即 `A_ScriptDir` 下；读写路径一律由 `A_ScriptDir` 推导，不得硬编码 `src/`（入口位置已改过一次，硬编码会再次脱节）。
