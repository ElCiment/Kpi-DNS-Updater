' ===========================================================
'  Lanceur kpi10 DNS (version 100% invisible - AUCUN flash)
'  Fait exactement la meme chose que le .bat, mais sans
'  aucune fenetre qui clignote. Double-clic pour lancer.
' ===========================================================
Dim shell, fso, dossier, ps1
Set shell = CreateObject("WScript.Shell")
Set fso   = CreateObject("Scripting.FileSystemObject")
dossier = fso.GetParentFolderName(WScript.ScriptFullName)
ps1 = dossier & "\kpi10-dns.ps1"
shell.Run "powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & ps1 & """", 0, False
