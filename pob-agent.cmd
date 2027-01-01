@echo off
rem Windows counterpart of the pob-agent script. Run setup.ps1 once before it.
setlocal
set "POB_AGENT_ROOT=%~dp0."
if not exist "%~dp0vendor\pob-agent-host.exe" (
    echo pob-agent: run setup.ps1 first 1>&2
    exit /b 1
)
"%~dp0vendor\pob-agent-host.exe" %*
