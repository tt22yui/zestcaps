@echo off
REM ==================================================================
REM ZestCaps sandbox: ONE test run inside a PERSISTENT sandbox.
REM [NOTE] MUST stay CRLF + ASCII: cmd.exe misparses LF-only batch
REM        (goto/labels/if-blocks silently break, args get dropped).
REM Usage: guest_run_once.cmd <runId> <expectedSrcHash>
REM   1) kill leftover AHK + clear per-test result files (previous run junk)
REM   2) re-sync C:\src -> C:\work EVERY run (else we test stale code)
REM   3) verify the copied src tree hash equals the host-computed one
REM   4) run GUI + unit suites, collect logs / junit / tmpfiles
REM   5) run HUD flash probe (probe_hud_flash.ahk) and copy its report
REM   6) write <runId>\_done.txt so the host stops waiting
REM ==================================================================
setlocal EnableExtensions EnableDelayedExpansion
set "RUNID=%~1"
set "EXPECT=%~2"
set "AHK=C:\AHK\v2\AutoHotkey64.exe"
set "OUT=C:\out\runs\%RUNID%"
set "WORK=C:\work"
set "RC=%SystemRoot%\System32\robocopy.exe"
set "G=-1"
set "U=-1"
set "H=-1"

if "%RUNID%"=="" (
  echo ERROR=NO_RUN_ID
  exit /b 2
)
if not exist "%OUT%" mkdir "%OUT%" >nul 2>&1
echo [run %RUNID%] start %DATE% %TIME% > "%OUT%\RESULT.txt"

if not exist "%AHK%" (
  echo ERROR=AHK_NOT_FOUND at %AHK% >> "%OUT%\RESULT.txt"
  goto :done
)

REM --- 1) clean slate -------------------------------------------------
REM A crashed test can leave AutoHotkey processes, tray icons and hotkeys
REM behind. A persistent sandbox would carry them into the next run and
REM make GUI results flap, so they are killed before every run.
taskkill /F /IM AutoHotkey64.exe >nul 2>&1
del /Q "%TEMP%\_tmp_*.txt" >nul 2>&1

REM --- 2) sync sources ------------------------------------------------
REM /MIR (not rmdir+copy): keeps the copy fast and drops removed files.
if not exist "%WORK%\test" mkdir "%WORK%" >nul 2>&1
"%RC%" "C:\src" "%WORK%" /MIR /XD .git .github /NFL /NDL /NJH /NJS /R:1 /W:1 >nul
cd /d "%WORK%"

REM --- 3) stamp: guest hash must equal the host hash -------------------
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\src\test\sandbox\tree_hash.ps1" -Root "%WORK%\src" -OutFile "%OUT%\_hash.txt" >nul 2>&1
set "GOTHASH="
if exist "%OUT%\_hash.txt" set /p GOTHASH=<"%OUT%\_hash.txt"
set "MATCH=no"
if /i "!GOTHASH!"=="%EXPECT%" set "MATCH=yes"
echo SRC_HASH=!GOTHASH! >> "%OUT%\RESULT.txt"
echo SRC_HASH_EXPECTED=%EXPECT% >> "%OUT%\RESULT.txt"
echo SRC_HASH_MATCH=!MATCH! >> "%OUT%\RESULT.txt"
if not "!MATCH!"=="yes" echo WARNING=STALE_CODE >> "%OUT%\RESULT.txt"

if not exist "%WORK%\test\run_gui_tests.ahk" echo ERROR=GUI_SCRIPT_MISSING >> "%OUT%\RESULT.txt"
if not exist "%WORK%\test\run_all_tests.ahk" echo ERROR=UNIT_SCRIPT_MISSING >> "%OUT%\RESULT.txt"

REM Keep the guest cursor parked in the corner for the whole GUI suite.
REM A one-shot move does not hold: the sandbox keeps re-syncing the guest
REM pointer from the host mouse, and a cursor resting on a freshly created
REM window deadlocks GDI+ drawing (see test_pin_resize.ahk notes).
REM park_cursor.ahk re-parks on a timer and self-exits after 20 minutes.
start "park_cursor" /b "%AHK%" "C:\src\test\sandbox\park_cursor.ahk"

REM --- 4) run suites ---------------------------------------------------
echo [run %RUNID%] GUI suite...
"%AHK%" "%WORK%\test\run_gui_tests.ahk" > "%OUT%\gui_tests.log" 2>&1
set "G=!ERRORLEVEL!"
echo [run %RUNID%] unit suite...
"%AHK%" "%WORK%\test\run_all_tests.ahk" > "%OUT%\unit_tests.log" 2>&1
set "U=!ERRORLEVEL!"

"%RC%" "%WORK%\test" "%OUT%\junit" junit_unit_*.xml /S /NFL /NDL /NJH /NJS /R:1 /W:1 >nul

REM --- 5) HUD flash probe (visual timing) ----------------------------
REM Why: no suite can see "a text window flashed on screen". This probe
REM starts Main.ahk, presses F1 and asserts: (A) no text window during the
REM hover preview stage, (B) badge + hint appear only after a drag, and
REM (C) nothing is left after clicking Copy. Runs LAST: it needs the real
REM cursor, so park_cursor and any leftover AHK are killed first.
echo [run %RUNID%] hud probe...
taskkill /F /IM AutoHotkey64.exe >nul 2>&1
del /Q "C:\out\hud_probe.txt" >nul 2>&1
if not exist "%WORK%\test\sandbox\probe_hud_flash.ahk" echo ERROR=HUD_PROBE_MISSING >> "%OUT%\RESULT.txt"
if exist "%WORK%\test\sandbox\probe_hud_flash.ahk" (
  "%AHK%" "%WORK%\test\sandbox\probe_hud_flash.ahk" "%WORK%" > "%OUT%\hud_probe.log" 2>&1
  set "H=!ERRORLEVEL!"
)
if exist "C:\out\hud_probe.txt" copy /y "C:\out\hud_probe.txt" "%OUT%\hud_probe.txt" >nul 2>&1

:done
echo GUI_EXIT=!G! >> "%OUT%\RESULT.txt"
echo UNIT_EXIT=!U! >> "%OUT%\RESULT.txt"
echo HUD_EXIT=!H! >> "%OUT%\RESULT.txt"
REM [DIAG] per-test result files, for host-side debugging after the sandbox closes
if not exist "%OUT%\tmpfiles" mkdir "%OUT%\tmpfiles" >nul 2>&1
copy /y "%TEMP%\_tmp_*.txt" "%OUT%\tmpfiles\" >nul 2>&1
echo DONE %DATE% %TIME% >> "%OUT%\RESULT.txt"
copy /y "%OUT%\RESULT.txt" "%OUT%\_done.txt" >nul 2>&1
endlocal
exit /b 0
