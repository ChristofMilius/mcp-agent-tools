' reap_orphaned_opencode-launcher.vbs
'
' Hidden launcher for the OpenCode-MCP-Reaper scheduled task.
' Runs the reaper worker with NO visible console window and NEVER raises a
' modal dialog (On Error Resume Next). Outcomes are appended to
' %LOCALAPPDATA%\opencode-mcp-reaper\launcher.log.
'
' Invoked by the "OpenCode-MCP-Reaper" scheduled task (At logon, delayed).

Option Explicit
On Error Resume Next

Dim shell, fso, envAppData, logDir, logPath, dir, script, pwsh
Dim i, rc, cmd, ok

Set shell = CreateObject("WScript.Shell")
Set fso   = CreateObject("Scripting.FileSystemObject")

envAppData = shell.ExpandEnvironmentStrings("%LOCALAPPDATA%")
logDir = envAppData & "\opencode-mcp-reaper"
logPath = logDir & "\launcher.log"

Sub EnsureLogDir()
    On Error Resume Next
    If Not fso.FolderExists(envAppData) Then Exit Sub
    If Not fso.FolderExists(logDir) Then
        fso.CreateFolder logDir
    End If
End Sub

Sub LogLine(level, text)
    On Error Resume Next
    Dim f, ts
    EnsureLogDir
    If Not fso.FolderExists(logDir) Then Exit Sub
    ts = Year(Now) & "-" & Right("0" & Month(Now), 2) & "-" & Right("0" & Day(Now), 2) & " " & _
         Right("0" & Hour(Now), 2) & ":" & Right("0" & Minute(Now), 2) & ":" & Right("0" & Second(Now), 2)
    Set f = fso.OpenTextFile(logPath, 8, True)
    If Err.Number = 0 Then
        f.WriteLine ts & " [" & level & "] " & text
        f.Close
    End If
    Err.Clear
End Sub

Function ResolvePwsh()
    Dim candidates, c
    candidates = Array( _
        "C:\Program Files\PowerShell\7\pwsh.exe", _
        "C:\Program Files (x86)\PowerShell\7\pwsh.exe" _
    )
    For Each c In candidates
        If fso.FileExists(c) Then
            ResolvePwsh = c
            Exit Function
        End If
    Next
    ResolvePwsh = "pwsh.exe"
End Function

dir = fso.GetParentFolderName(WScript.ScriptFullName)
script = dir & "\reap_orphaned_opencode.ps1"
pwsh = ResolvePwsh()

LogLine "START", "launcher invoked; script=" & script & "; pwsh=" & pwsh

If Not fso.FileExists(script) Then
    LogLine "ERROR", "worker script not found: " & script
    WScript.Quit 1
End If

ok = False
For i = 1 To 5
    Err.Clear
    cmd = """" & pwsh & """ -NoProfile -WindowStyle Hidden -File """ & script & """"
    ' Run hidden (0 = SW_HIDE). Third arg False = do not wait: the worker is a
    ' long-running watcher. A Run() error means the launch itself failed.
    rc = shell.Run(cmd, 0, False)
    If Err.Number <> 0 Then
        LogLine "WARN", "attempt " & i & "/5 Run() error " & Err.Number & ": " & Err.Description & " (rc=" & rc & ")"
        Err.Clear
    Else
        LogLine "OK", "worker launched on attempt " & i & "/5 (no immediate Run error)"
        ok = True
        Exit For
    End If

    If i < 5 Then
        WScript.Sleep 5000
    End If
Next

If ok Then
    LogLine "STOP", "launcher completed successfully"
    WScript.Quit 0
End If

LogLine "ERROR", "launcher failed after 5 attempts"
WScript.Quit 1
