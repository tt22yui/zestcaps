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

### 分发形态说明（聚合，而非组合作品）

本项目源码（`.ahk`）是**以 AutoHotkey 为运行环境的独立作品**，不是 AutoHotkey 的衍生作品；
`Ahk2Exe` 生成的 exe 只是把「解释器」与「脚本」打包在同一个可执行文件里，属于把两个相互独立的
程序聚合到一起分发（GPL-2.0 第 2 条末段：仅仅把作品放在同一存储介质上，并不使它们成为组合作品）。
因此两部分**各自适用其自身许可**：

| 部分 | 授权 |
|------|------|
| 本项目的脚本与源码 | GNU AGPL-3.0（本仓库 [LICENSE](LICENSE)） |
| 内嵌的 AutoHotkey 解释器 | GNU GPL-2.0（全文见 [licenses/GPL-2.0.txt](licenses/GPL-2.0.txt)） |

- 本项目**未修改** AutoHotkey 的任何代码，因此不产生「修改版解释器」的源码提供义务；如需
  AutoHotkey 对应版本的源码，可直接取自上游发布页（上方链接）。
- 若希望完全避开这一聚合分发的判定问题，可不使用编译版：直接从源码运行（本机安装 AutoHotkey
  作为运行环境即可），此时仓库内容仅受 AGPL-3.0 约束。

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
- 位置：`src/Lib/Gdip_All_v2.ahk`
- 许可：原作者声明可自由用于商业与非商业分发（"can be distributed for
  commercial and non-commercial use"）；原文件未随附正式许可文本。
- 上游参考：<https://www.autohotkey.com/boards/viewtopic.php?t=6517>

## 4. pinyin-data（拼音数据，仅提取读音）

- 组件：pinyin-data（汉字拼音数据），版本 v0.16.0
- 许可：MIT License
- 上游与数据源：<https://github.com/mozillazg/pinyin-data>
  原始数据文件：<https://raw.githubusercontent.com/mozillazg/pinyin-data/master/pinyin.txt>
- 本项目用它生成的文件：`src/Launcher/PinyinData.ahk`
  （生成脚本 `scripts/gen-pinyin-data.ps1`；改数据请改脚本重跑，勿手工编辑产物）
- 用途与提取范围：**只提取「汉字 → 第一个读音」的读音数据**，生成时去掉声调、把 ü 写作 v、
  只保留 GB2312 常用字（6763 个），供应用启动器做拼音首字母（`wx` → 微信）与全拼（`weixin`）搜索。
  未包含上游仓库的代码、文档或其它数据文件，也未对读音内容作语义修改（仅做上述格式归一化）。
- 许可全文：<https://github.com/mozillazg/pinyin-data/blob/master/LICENSE>
