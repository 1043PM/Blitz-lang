@echo off
REM blz.cmd — Windows (cmd.exe / PowerShell) shim for the Blitz CLI.
REM
REM The engine is a single bash implementation shared across all platforms.
REM On Windows the toolchain (gcc, git) ships via Git-Bash / MSYS2 / WSL, so
REM this shim just forwards to the bash launcher next to it. Put this bin\
REM directory on your PATH and `blz <command>` works from any cmd/PowerShell.
bash "%~dp0blz" %*
