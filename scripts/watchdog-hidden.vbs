' watchdog-hidden.vbs - launch watchdog.ps1 with no console window.
'
' Windows Task Scheduler running a .cmd or .ps1 directly flashes a terminal window
' every run. wscript.exe is a GUI-subsystem executable, so no console is allocated.
' Keep this file ASCII-only (wscript may fail to parse BOM-less UTF-8 with non-ASCII).
'
' Usage: register a scheduled task whose action is:
'   wscript.exe "<path to this file>"

Dim fso, shell, dir, ps1
Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
ps1 = fso.BuildPath(dir, "watchdog.ps1")

If Not fso.FileExists(ps1) Then WScript.Quit 1

shell.Run "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & ps1 & """", 0, False
