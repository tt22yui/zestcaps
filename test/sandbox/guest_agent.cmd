@echo off
REM ==================================================================
REM ZestCaps sandbox agent: stays alive for the whole dev session.
REM [NOTE] MUST stay CRLF + ASCII: cmd.exe misparses LF-only batch.
REM
REM Started once by the .wsb LogonCommand. Windows Sandbox can only run a
REM SINGLE command at logon and exposes no API to execute commands inside a
REM running sandbox, so the mapped outbox folder doubles as the control
REM channel (host writes a request, agent polls, guest writes results).
REM
REM Protocol (all files live in C:\out == the host outbox folder):
REM   host  -> guest : _request.txt   line1 = runId, line2 = expected src hash
REM   guest -> host  : _agent.ready   written once at startup
REM                    runs\<id>\_done.txt  written when that run finished
REM   host  -> guest : _stop.txt      agent exits after the current run
REM ==================================================================
setlocal EnableExtensions EnableDelayedExpansion
set "OUT=C:\out"
set "ONE=C:\src\test\sandbox\guest_run_once.cmd"

echo %DATE% %TIME% > "%OUT%\_agent.ready"

:loop
if exist "%OUT%\_stop.txt" goto :bye
if exist "%OUT%\_request.txt" if not exist "%OUT%\_running.txt" (
    REM rename first: makes pickup atomic, a second request cannot be
    REM consumed by this same iteration
    ren "%OUT%\_request.txt" _running.txt >nul 2>&1
    if exist "%OUT%\_running.txt" (
        set "RID="
        set "RHASH="
        for /f "usebackq delims=" %%a in ("%OUT%\_running.txt") do (
            if not defined RID (set "RID=%%a") else (set "RHASH=%%a")
        )
        if defined RID (
            call "%ONE%" "!RID!" "!RHASH!"
        )
        del /Q "%OUT%\_running.txt" >nul 2>&1
    )
)
REM 1s poll: one directory read per second, keeps host wait short
timeout /t 1 /nobreak >nul
goto loop

:bye
del /Q "%OUT%\_stop.txt" >nul 2>&1
del /Q "%OUT%\_agent.ready" >nul 2>&1
endlocal
exit /b 0
