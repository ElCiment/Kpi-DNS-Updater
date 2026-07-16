@echo off
REM ===========================================================
REM  Lanceur kpi10 DNS
REM  Demarre le script PowerShell en arriere-plan (sans fenetre)
REM  Fonctionne peu importe l'emplacement du dossier.
REM ===========================================================
cd /d "%~dp0"
start "" /b powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0kpi10-dns.ps1"
exit
