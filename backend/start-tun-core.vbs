Option Explicit
Dim WshShell, FSO, BaseDir, PsScript
Set WshShell = CreateObject("WScript.Shell")
Set FSO = CreateObject("Scripting.FileSystemObject")
BaseDir = FSO.GetParentFolderName(WScript.ScriptFullName)
PsScript = BaseDir & "\start-tun-core.ps1"
If FSO.FileExists(PsScript) Then
    WshShell.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & PsScript & """ -BaseDir """ & BaseDir & """", 0, True
End If
