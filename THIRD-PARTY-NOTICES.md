# 第三方组件与许可声明

ZestCaps 项目自身代码以 [GNU Affero General Public License v3.0](LICENSE) 授权。
本项目在源码或发布产物中包含/依赖以下第三方组件，其版权与许可归各自作者所有，
**各自适用其自身许可**。

## 1. AutoHotkey v2（编译产物内嵌）

- 组件：AutoHotkey v2（解释器运行时）
- 许可：GNU General Public License v2.0（GPL-2.0）
- 位置/形态：`output\zestcaps_v*.exe` 由 Ahk2Exe 编译，**内嵌 AutoHotkey v2 解释器**；
  因此发布的可执行文件整体包含 GPL-2.0 代码。本项目对 AutoHotkey 本身未作任何修改。
- 许可全文：[licenses/GPL-2.0.txt](licenses/GPL-2.0.txt)
- 项目主页与源码：<https://github.com/AutoHotkey/AutoHotkey>
- 许可说明：<https://www.autohotkey.com/docs/v2/license.htm>

## 2. Yunit（单元测试框架）

- 组件：Yunit（AutoHotkey v2 分支），源自 [Uberi/Yunit](https://github.com/Uberi/Yunit)
- 许可：GNU AGPL-3.0（与本项目同协议）
- 位置：`test/lib/Yunit/`（`Yunit.ahk` + `Stdout.ahk` + `JUnit.ahk` + `README.md`）
- 本项目对其中的 `JUnit.ahk` / `Stdout.ahk` 做过本地适配（见该目录 `README.md`），
  `Yunit.ahk` 核心未改动。
- 许可全文：本仓库根目录 [LICENSE](LICENSE)（AGPL-3.0 全文）即涵盖本组件。

## 3. GDI+ standard library（Gdip_All）

- 组件：GDI+ standard library by tic (Tariq Porter) 及后续维护者
  （Rseding91、fincs、nnnik、Bartlomiej Uliasz、ysquare 等，详见文件内修订记录）
- 位置：`src/Common/Gdip_All_v2.ahk`
- 许可：原作者声明可自由用于商业与非商业分发（"can be distributed for
  commercial and non-commercial use"）；原文件未随附正式许可文本。
- 上游参考：<https://www.autohotkey.com/boards/viewtopic.php?t=6517>
