; ==================================================================
; 剪贴板模块 —— 剪贴板历史列表（默认 Ctrl+Shift+V，热键可配置）
; 热键由 Hotkeys.ahk 动态注册（可配置，见 src\Hotkeys\Hotkeys.ahk）
;
; 分层（每层只依赖下一层，便于单测）：
;   Text.ahk    纯函数：清洗 / 落盘编解码 / 预览截断 / 排序与条数上限（无副作用，可单测）
;   Store.ahk   落盘：整份读写 + 防抖写盘 + 退出落盘
;   History.ahk 数据：采集 / 去重 / 置顶 / 编辑（不含 UI）
;   ListUI.ahk  浮窗：原生控件深色列表（行 = 点行原样粘贴 + 置顶 / 纯文本 / 编辑）
;               子模块（控件装配 / 渲染 / 落位 / 重排 / 编辑 / 事件）在 ListUI\ 下，由它 include
;
; 跨模块依赖：Common\Monitor.ahk（显示器命中 / 工作区）、Common\UiKit.ahk（光标取点、WM_MOUSELEAVE 预约）、
;             Common\Theme.ahk（深浅色判定 + 调色板；与截图工具栏共用同一来源）、
;             Common\Anim.ahk（补间与缓动：窗口形变 / 置顶重排，与工具栏过渡共用同一来源）
; ==================================================================

#Include "..\Common\Monitor.ahk" ; 显示器命中 / 工作区（浮窗按光标所在显示器的工作区夹取位置）
#Include "..\Common\UiKit.ahk"   ; 光标取点、WM_MOUSELEAVE 预约（后者与截图工具栏共用）
#Include "..\Common\Theme.ahk"   ; 深浅色判定 + 剪贴板浮窗调色板（与截图工具栏同一来源）
#Include "..\Common\Anim.ahk"    ; 补间与缓动：窗口形变 / 置顶重排（与截图工具栏过渡同一来源）

#Include "Text.ahk"       ; 纯函数层
#Include "Store.ahk"      ; 落盘层
#Include "History.ahk"    ; 数据层
#Include "ListUI.ahk"     ; 浮窗 UI 层
