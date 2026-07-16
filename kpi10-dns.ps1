# ============================================================
#  kpi10 DNS  -  Mise a jour DDNS automatique (icone systeme)
#  - Verifie l'IP WAN toutes les X secondes
#  - N'appelle le lien de mise a jour QUE si l'IP a change
#  - Icone personnalisee (kpi10-dns.ico) dans la zone de notif
#  - Fenetre de reglages pour saisir/modifier l'URL
# ============================================================

# --- 1) S'assurer d'etre en mode STA (requis par WinForms) ---
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $psExe = (Get-Process -Id $PID).Path
    Start-Process $psExe -ArgumentList @(
        '-NoProfile','-ExecutionPolicy','Bypass','-STA',
        '-WindowStyle','Hidden','-File',"`"$PSCommandPath`""
    )
    return
}

# --- 2) Cacher la fenetre console de PowerShell ---
$sig = @'
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("user32.dll")]   public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
'@
$null = Add-Type -MemberDefinition $sig -Name Win -Namespace Native -PassThru
try { [Native.Win]::ShowWindow([Native.Win]::GetConsoleWindow(), 0) | Out-Null } catch {}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# --- 3) Chemins ---
$scriptPath = $PSCommandPath
$scriptDir  = Split-Path -Parent $scriptPath
$appDir     = Join-Path $env:LOCALAPPDATA 'kpi10DNS'
$configPath = Join-Path $appDir 'config.json'
$logPath    = Join-Path $appDir 'log.txt'
if (-not (Test-Path $appDir)) { New-Item -ItemType Directory -Path $appDir | Out-Null }

$appName = 'kpi10 DNS'
$runKey  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'

# Mot de passe qui permet de DEVERROUILLER le champ URL
$UnlockPassword = 'Log1tech'

# --- 3b) Charger l'icone personnalisee (a cote du script) ---
$iconFile   = Join-Path $scriptDir 'kpi10-dns.ico'
$customIcon = $null
if (Test-Path $iconFile) {
    try { $customIcon = New-Object System.Drawing.Icon $iconFile } catch { $customIcon = $null }
}

# --- 4) Config ---
function Load-Config {
    $default = [ordered]@{ Url = ''; IntervalSeconds = 10; LastIp = ''; Locked = $false }
    if (Test-Path $configPath) {
        try {
            $c = Get-Content $configPath -Raw | ConvertFrom-Json
            if ($c.Url)             { $default.Url             = [string]$c.Url }
            if ($c.IntervalSeconds) { $default.IntervalSeconds = [int]$c.IntervalSeconds }
            if ($c.LastIp)          { $default.LastIp          = [string]$c.LastIp }
            if ($null -ne $c.Locked){ $default.Locked          = [bool]$c.Locked }
        } catch {}
    }
    return $default
}
$cfg = Load-Config

# --- 5) Etat partage avec le thread de verification ---
$sync = [hashtable]::Synchronized(@{
    Url             = $cfg.Url
    IntervalSeconds = [int]$cfg.IntervalSeconds
    LastIp          = ''    # vide au demarrage -> 1 mise a jour garantie a chaque lancement
    Locked          = [bool]$cfg.Locked
    Status          = 'Demarrage...'
    LastCheckText   = '-'
    LastUpdateText  = '-'
    ForceCheck      = $false
    ForceUpdate     = $false
    Stop            = $false
    IpChanged       = $false
    NeedSave        = $false
    LogPath         = $logPath
})

# --- 6) Thread de travail : boucle de verification IP ---
$rs = [runspacefactory]::CreateRunspace()
$rs.ApartmentState = 'STA'
$rs.Open()
$rs.SessionStateProxy.SetVariable('sync', $sync)

$worker = [powershell]::Create()
$worker.Runspace = $rs
$null = $worker.AddScript({
    function Write-Log($msg) {
        try {
            $line = ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $msg)
            Add-Content -Path $sync.LogPath -Value $line -Encoding UTF8
        } catch {}
    }

    $elapsed = [int]$sync.IntervalSeconds  # premiere verif immediate
    while (-not $sync.Stop) {

        $forceUpd = [bool]$sync.ForceUpdate
        if ($sync.ForceCheck -or $forceUpd -or $elapsed -ge $sync.IntervalSeconds) {
            $sync.ForceCheck  = $false
            $sync.ForceUpdate = $false
            $elapsed = 0

            try {
                $ip = (Invoke-RestMethod -Uri 'https://api.ipify.org' -TimeoutSec 10).ToString().Trim()
                $sync.LastCheckText = (Get-Date).ToString('HH:mm:ss')

                if ($ip -match '^\d{1,3}(\.\d{1,3}){3}$') {
                    $needUpdate = $forceUpd -or ($ip -ne $sync.LastIp)
                    if ($needUpdate) {
                        if ($sync.Url) {
                            try {
                                Invoke-RestMethod -Uri $sync.Url -TimeoutSec 15 | Out-Null
                                # On n'avance LastIp QU'APRES un appel reussi
                                $sync.LastIp         = $ip
                                $sync.LastUpdateText = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
                                $sync.IpChanged      = $true
                                $sync.NeedSave       = $true
                                $sync.Status         = "A jour ($ip)"
                                if ($forceUpd) { Write-Log ("Mise a jour FORCEE -> {0} | lien appele" -f $ip) }
                                else           { Write-Log ("IP changee -> {0} | lien appele" -f $ip) }
                            } catch {
                                $sync.Status = 'Echec de l''appel du lien (reessai)'
                                Write-Log ("ERREUR appel du lien : {0}" -f $_.Exception.Message)
                                # On ne touche PAS a LastIp -> il reessaiera au prochain tour
                            }
                        } else {
                            $sync.Status = 'Aucune URL configuree'
                            Write-Log ("IP {0} detectee mais AUCUNE URL configuree" -f $ip)
                            # On ne touche PAS a LastIp
                        }
                    } else {
                        $sync.Status = "OK ($ip)"
                    }
                } else {
                    $sync.Status = 'Reponse IP invalide'
                }
            } catch {
                $sync.Status = 'Erreur reseau (reessai)'
            }
        }

        Start-Sleep -Seconds 1
        $elapsed++
    }
})
$workerHandle = $worker.BeginInvoke()

# --- 7) Utilitaires UI ---
function Save-Config {
    $obj = [ordered]@{
        Url             = $sync.Url
        IntervalSeconds = $sync.IntervalSeconds
        LastIp          = $sync.LastIp
        Locked          = $sync.Locked
    }
    try { ($obj | ConvertTo-Json) | Set-Content -Path $configPath -Encoding UTF8 } catch {}
}

function New-DotIcon([System.Drawing.Color]$color) {
    $bmp = New-Object System.Drawing.Bitmap 16,16
    $g   = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.Clear([System.Drawing.Color]::Transparent)
    $b = New-Object System.Drawing.SolidBrush $color
    $g.FillEllipse($b, 2,2,11,11)
    $g.Dispose(); $b.Dispose()
    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}
# Icones de secours (si le .ico est absent) : vert = OK, gris = repos/erreur
$iconOK   = New-DotIcon ([System.Drawing.Color]::FromArgb(46,160,67))
$iconIdle = New-DotIcon ([System.Drawing.Color]::FromArgb(140,140,140))

# Icone a afficher : le logo perso en priorite, sinon les pastilles
function Get-TrayIcon {
    if ($customIcon) { return $customIcon }
    if ($sync.Status -like 'OK*' -or $sync.Status -like 'A jour*') { return $iconOK }
    return $iconIdle
}
$formIcon = if ($customIcon) { $customIcon } else { $iconOK }

function Test-AutoStart { (Get-ItemProperty -Path $runKey -Name $appName -ErrorAction SilentlyContinue) -ne $null }
function Set-AutoStart([bool]$on) {
    if ($on) {
        # Demarre via le .bat s'il existe (lancement propre), sinon direct le .ps1
        $bat = Join-Path $scriptDir 'demarrer-kpi10-dns.bat'
        if (Test-Path $bat) {
            $cmd = "`"$bat`""
        } else {
            $cmd = "`"$((Get-Process -Id $PID).Path)`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$scriptPath`""
        }
        Set-ItemProperty -Path $runKey -Name $appName -Value $cmd
    } else {
        Remove-ItemProperty -Path $runKey -Name $appName -ErrorAction SilentlyContinue
    }
}

# --- 8) Fenetre de saisie du mot de passe ---
function Show-PasswordPrompt {
    $pf = New-Object System.Windows.Forms.Form
    $pf.Text            = 'kpi10 DNS - Mot de passe'
    $pf.Size            = New-Object System.Drawing.Size(340,160)
    $pf.StartPosition   = 'CenterScreen'
    $pf.FormBorderStyle = 'FixedDialog'
    $pf.MaximizeBox     = $false
    $pf.MinimizeBox     = $false
    $pf.Icon            = $formIcon
    $pf.Topmost         = $true

    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = "Entrez le mot de passe pour deverrouiller :"
    $lbl.Location = New-Object System.Drawing.Point(15,15)
    $lbl.AutoSize = $true
    $pf.Controls.Add($lbl)

    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Location = New-Object System.Drawing.Point(15,40)
    $tb.Size     = New-Object System.Drawing.Size(295,24)
    $tb.UseSystemPasswordChar = $true
    $pf.Controls.Add($tb)

    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = 'OK'
    $ok.Location = New-Object System.Drawing.Point(135,78)
    $ok.Size = New-Object System.Drawing.Size(85,28)
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $pf.Controls.Add($ok); $pf.AcceptButton = $ok

    $cn = New-Object System.Windows.Forms.Button
    $cn.Text = 'Annuler'
    $cn.Location = New-Object System.Drawing.Point(225,78)
    $cn.Size = New-Object System.Drawing.Size(85,28)
    $cn.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $pf.Controls.Add($cn); $pf.CancelButton = $cn

    $result = $pf.ShowDialog()
    $val = $tb.Text
    $pf.Dispose()
    if ($result -eq [System.Windows.Forms.DialogResult]::OK) { return $val }
    return $null
}

# --- 8b) Fenetre de reglages ---
function Show-Settings {
    $form = New-Object System.Windows.Forms.Form
    $form.Text          = 'kpi10 DNS - Reglages'
    $form.Size          = New-Object System.Drawing.Size(460,262)
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox   = $false
    $form.MinimizeBox   = $false
    $form.Icon          = $formIcon

    $lblUrl = New-Object System.Windows.Forms.Label
    $lblUrl.Text = "URL de mise a jour :"
    $lblUrl.Location = New-Object System.Drawing.Point(15,18)
    $lblUrl.AutoSize = $true
    $form.Controls.Add($lblUrl)

    $txtUrl = New-Object System.Windows.Forms.TextBox
    $txtUrl.Location = New-Object System.Drawing.Point(15,40)
    $txtUrl.Size     = New-Object System.Drawing.Size(415,24)
    $txtUrl.Text     = $sync.Url
    $form.Controls.Add($txtUrl)

    # Etat de verrouillage local a la fenetre
    $script:settingsLocked = [bool]$sync.Locked

    $chkLock = New-Object System.Windows.Forms.CheckBox
    $chkLock.Text     = 'Verrouiller l''URL (protege par mot de passe)'
    $chkLock.Location = New-Object System.Drawing.Point(15,70)
    $chkLock.AutoSize = $true
    $form.Controls.Add($chkLock)

    # Applique visuellement l'etat verrouille / deverrouille
    $applyLock = {
        if ($script:settingsLocked) {
            $txtUrl.ReadOnly  = $true
            $txtUrl.BackColor = [System.Drawing.Color]::FromArgb(238,238,238)
        } else {
            $txtUrl.ReadOnly  = $false
            $txtUrl.BackColor = [System.Drawing.Color]::White
        }
        $chkLock.Checked = $script:settingsLocked
    }
    & $applyLock

    $chkLock.Add_Click({
        if ($chkLock.Checked -eq $script:settingsLocked) { return }  # aucun vrai changement
        if ($chkLock.Checked) {
            # Verrouiller : aucun mot de passe requis
            $script:settingsLocked = $true
        } else {
            # Deverrouiller : mot de passe requis
            $pw = Show-PasswordPrompt
            if ($pw -eq $UnlockPassword) {
                $script:settingsLocked = $false
            } elseif ($null -ne $pw) {
                [System.Windows.Forms.MessageBox]::Show('Mot de passe incorrect. Le champ reste verrouille.','kpi10 DNS') | Out-Null
            }
        }
        & $applyLock
    })

    $lblInt = New-Object System.Windows.Forms.Label
    $lblInt.Text = "Verifier l'IP toutes les (secondes) :"
    $lblInt.Location = New-Object System.Drawing.Point(15,108)
    $lblInt.AutoSize = $true
    $form.Controls.Add($lblInt)

    $numInt = New-Object System.Windows.Forms.NumericUpDown
    $numInt.Location = New-Object System.Drawing.Point(255,106)
    $numInt.Size     = New-Object System.Drawing.Size(70,24)
    $numInt.Minimum  = 5
    $numInt.Maximum  = 3600
    $numInt.Value    = [Math]::Min([Math]::Max($sync.IntervalSeconds,5),3600)
    $form.Controls.Add($numInt)

    $chkAuto = New-Object System.Windows.Forms.CheckBox
    $chkAuto.Text     = 'Demarrer avec Windows'
    $chkAuto.Location = New-Object System.Drawing.Point(15,140)
    $chkAuto.AutoSize = $true
    $chkAuto.Checked  = (Test-AutoStart)
    $form.Controls.Add($chkAuto)

    $btnOK = New-Object System.Windows.Forms.Button
    $btnOK.Text     = 'Enregistrer'
    $btnOK.Location = New-Object System.Drawing.Point(255,180)
    $btnOK.Size     = New-Object System.Drawing.Size(85,28)
    $form.Controls.Add($btnOK)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text     = 'Annuler'
    $btnCancel.Location = New-Object System.Drawing.Point(345,180)
    $btnCancel.Size     = New-Object System.Drawing.Size(85,28)
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.Controls.Add($btnCancel)
    $form.CancelButton = $btnCancel

    $btnOK.Add_Click({
        # Si verrouille, on ne touche pas a l'URL (on garde l'ancienne)
        if (-not $script:settingsLocked) {
            $u = $txtUrl.Text.Trim()
            if ($u -and ($u -notmatch '^https?://')) {
                [System.Windows.Forms.MessageBox]::Show('L''URL doit commencer par http:// ou https://','kpi10 DNS') | Out-Null
                return
            }
            if ($u -ne $sync.Url) { $sync.LastIp = '' }  # nouvelle URL -> forcer un appel
            $sync.Url = $u
        }
        $sync.IntervalSeconds = [int]$numInt.Value
        $sync.Locked          = [bool]$script:settingsLocked
        $sync.ForceCheck      = $true
        Save-Config
        Set-AutoStart ([bool]$chkAuto.Checked)
        $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $form.Close()
    })

    $form.Topmost = $true
    $form.ShowDialog() | Out-Null
    $form.Dispose()
}

# --- 9) Icone systeme + menu ---
$notify = New-Object System.Windows.Forms.NotifyIcon
$notify.Icon    = (Get-TrayIcon)
$notify.Text    = 'kpi10 DNS'
$notify.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip

$miStatus = $menu.Items.Add('Statut : demarrage...')
$miStatus.Enabled = $false
$menu.Items.Add('-') | Out-Null

$miSettings = $menu.Items.Add('Parametres...')
$miSettings.Add_Click({ Show-Settings })

$miCheck = $menu.Items.Add('Verifier maintenant')
$miCheck.Add_Click({ $sync.ForceCheck = $true })

$miForce = $menu.Items.Add('Forcer la mise a jour maintenant')
$miForce.Add_Click({ $sync.ForceUpdate = $true })

$miLog = $menu.Items.Add('Ouvrir le journal')
$miLog.Add_Click({ if (Test-Path $logPath) { Start-Process notepad.exe $logPath } else { [System.Windows.Forms.MessageBox]::Show('Aucun journal pour le moment.','kpi10 DNS') | Out-Null } })

$menu.Items.Add('-') | Out-Null
$miExit = $menu.Items.Add('Quitter')

$notify.ContextMenuStrip = $menu
$notify.Add_MouseDoubleClick({ if ($_.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Show-Settings } })

# --- 10) Contexte applicatif + minuterie UI ---
$appContext = New-Object System.Windows.Forms.ApplicationContext

$miExit.Add_Click({
    $sync.Stop = $true
    $notify.Visible = $false
    $notify.Dispose()
    try { $worker.Stop() } catch {}
    $appContext.ExitThread()
})

$uiTimer = New-Object System.Windows.Forms.Timer
$uiTimer.Interval = 1500
$uiTimer.Add_Tick({
    if ($sync.NeedSave) { $sync.NeedSave = $false; Save-Config }

    if ($sync.IpChanged) {
        $sync.IpChanged = $false
        $notify.BalloonTipTitle = 'kpi10 DNS'
        $notify.BalloonTipText  = ("Nouvelle IP : {0}`nLien de mise a jour appele." -f $sync.LastIp)
        $notify.ShowBalloonTip(4000)
    }

    $notify.Icon = (Get-TrayIcon)
    $tip = ("kpi10 DNS`nStatut : {0}`nDerniere verif : {1}" -f $sync.Status, $sync.LastCheckText)
    if ($tip.Length -gt 63) { $tip = $tip.Substring(0,63) }
    $notify.Text = $tip
    $miStatus.Text = ('Statut : {0}' -f $sync.Status)
})
$uiTimer.Start()

# --- 11) Premier lancement : si aucune URL, ouvrir les reglages ---
if (-not $sync.Url) { Show-Settings }

# --- 12) Boucle de messages ---
[System.Windows.Forms.Application]::Run($appContext)
