Set fso = CreateObject("Scripting.FileSystemObject")
scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
psScript = scriptDir & "\YT-Downloader.ps1"
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File """ & psScript & """"
CreateObject("WScript.Shell").Run cmd, 0, False
