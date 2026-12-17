' RODECaster Lights Out - hidden launcher for Task Scheduler.
' Starts the daemon with no console window; output goes to %TEMP%\rodecaster-lights-out.log.
' Expects the repo at %USERPROFILE%\.local\share\rodecaster-lights-out and
' node.exe on PATH (the standard Node.js installer puts it there).

Option Explicit

Dim sh, userProfile, tempDir, daemonPath, logPath, cmdLine
Set sh = CreateObject("WScript.Shell")

userProfile = sh.ExpandEnvironmentStrings("%USERPROFILE%")
tempDir = sh.ExpandEnvironmentStrings("%TEMP%")
daemonPath = userProfile & "\.local\share\rodecaster-lights-out\rodecaster-lights-out.mjs"
logPath = tempDir & "\rodecaster-lights-out.log"

cmdLine = "cmd /c node """ & daemonPath & """ >> """ & logPath & """ 2>&1"
sh.Run cmdLine, 0, False
