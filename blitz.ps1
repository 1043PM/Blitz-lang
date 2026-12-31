# blitz.ps1 — DEPRECATED. The Blitz CLI is now a single bash engine (blitz.sh)
# fronted by `blz` (see bin/blz). This former parallel PowerShell implementation
# had drifted (it lacked rebuild/recover/check/graph/doc/lint), so it is now a
# thin forwarder to the bash engine — run under Git-Bash / MSYS2 / WSL.
#
# Prefer:  blz <command> [args]      (after `bin\blz link`, or via bin\blz.cmd)
bash (Join-Path $PSScriptRoot "blitz.sh") @args
exit $LASTEXITCODE
