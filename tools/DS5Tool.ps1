Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$base='C:\DS5Dongle'; $fw="$base\ds5dongle-orig"; $logs="$base\logs"
if(-not (Test-Path $logs)){ New-Item -ItemType Directory -Path $logs -Force | Out-Null }
$script:sp=$null; $script:uw=$null; $script:ubuf=''; $script:ulast=Get-Date; $script:ulog=''
$script:fp=$null; $script:flog=''; $script:fpos=[long]0; $script:lastSig=''
$cBg=[System.Drawing.Color]::FromArgb(18,18,18)
$mono=New-Object System.Drawing.Font('Consolas',10)

function New-Ctl($type,$x,$y,$w,$h,$text){
  $c=New-Object $type
  $c.Location=[System.Drawing.Point]::new($x,$y)
  $c.Size=[System.Drawing.Size]::new($w,$h)
  if($text){ $c.Text=$text }
  $c
}
function Add-Text($rtb,$text,$color,$scroll){
  if($rtb.TextLength -gt 1500000){ $rtb.Select(0,500000); $rtb.SelectedText='' }
  $rtb.SelectionStart=$rtb.TextLength; $rtb.SelectionLength=0
  $rtb.SelectionColor=$color
  $rtb.AppendText($text)
  if($scroll){ $rtb.SelectionStart=$rtb.TextLength; $rtb.ScrollToCaret() }
}
function Get-Ports {
  $r=@()
  foreach($d in @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*(COM*)*' })){
    if($d.Name -match '\((COM\d+)\)'){
      $r += [pscustomobject]@{ Port=$Matches[1]; Name=($d.Name -replace '\s*\(COM\d+\)',''); Id=[string]$d.DeviceID }
    }
  }
  $r | Sort-Object { [int]($_.Port -replace 'COM','') }
}
function Get-SelPort($cb){ if($cb.Text -match '^(COM\d+)'){ $Matches[1] } else { $null } }
function Set-Sel($cb,$port){
  $cb.SelectedIndex=-1
  if($port){ for($i=0;$i -lt $cb.Items.Count;$i++){ if($cb.Items[$i].ToString().StartsWith($port + ' - ')){ $cb.SelectedIndex=$i } } }
}
function Update-Ports {
  $list=@(Get-Ports)
  $sig=(($list | ForEach-Object { $_.Port + '|' + $_.Name }) -join ';')
  if($sig -ne $script:lastSig){
    $script:lastSig=$sig
    $oldF=Get-SelPort $cbF; $oldU=Get-SelPort $cbU
    if($script:sp -and $script:sp.IsOpen){ $oldU=$script:sp.PortName }
    $cbF.Items.Clear(); $cbU.Items.Clear()
    foreach($p in $list){ $t=$p.Port + ' - ' + $p.Name; [void]$cbF.Items.Add($t); [void]$cbU.Items.Add($t) }
    $ftdi=$list | Where-Object { $_.Id -match 'VID_0403' -or $_.Name -match 'FTDI' } | Select-Object -First 1
    $other=$list | Where-Object { (-not $ftdi) -or ($_.Port -ne $ftdi.Port) } | Select-Object -First 1
    $selF=$null; $selU=$null
    if($oldF -and ($list.Port -contains $oldF)){ $selF=$oldF } elseif($other){ $selF=$other.Port } elseif($list.Count -gt 0){ $selF=$list[0].Port }
    if($oldU -and ($list.Port -contains $oldU)){ $selU=$oldU } elseif($ftdi){ $selU=$ftdi.Port } elseif($list.Count -gt 0){ $selU=$list[$list.Count-1].Port }
    Set-Sel $cbF $selF; Set-Sel $cbU $selU
    $stl.Text=('' + $list.Count + ' porta(s) COM detectada(s)')
  }
}

# ---------------- FLASH ----------------
function Read-Flash {
  if(($script:flog -ne '') -and (Test-Path $script:flog)){
    $fs=[System.IO.File]::Open($script:flog,'Open','Read','ReadWrite')
    try{
      if($fs.Length -gt $script:fpos){
        [void]$fs.Seek($script:fpos,'Begin')
        $buf=New-Object byte[] ([int]($fs.Length-$script:fpos))
        $n=$fs.Read($buf,0,$buf.Length)
        $script:fpos+=$n
        $t=[System.Text.Encoding]::UTF8.GetString($buf,0,$n)
        $t=($t -replace "`r(?!`n)","`n") -replace "`r",''
        Add-Text $rtbF $t ([System.Drawing.Color]::Gainsboro) $true
      }
    } finally { $fs.Close() }
  }
}
function Set-FlashState($running){
  $btnFlash.Enabled=(-not $running); $btnCancel.Enabled=$running; $cbF.Enabled=(-not $running); $btnRefF.Enabled=(-not $running)
}
$timerF=New-Object System.Windows.Forms.Timer; $timerF.Interval=300
$timerF.Add_Tick({
  Read-Flash
  if($script:fp -and $script:fp.HasExited){
    $timerF.Stop(); Start-Sleep -Milliseconds 250; Read-Flash
    $ok=($script:fp.ExitCode -eq 0) -and [bool](Select-String -Path $script:flog -Pattern 'success' -Quiet)
    if($ok){
      Add-Text $rtbF "`nGRAVADO com sucesso`n" ([System.Drawing.Color]::Lime) $true
      $stl.Text='Gravado com sucesso'
    } else {
      Add-Text $rtbF ("`nFalha na gravacao (codigo " + $script:fp.ExitCode + "). Log: " + $script:flog + "`n") ([System.Drawing.Color]::Red) $true
      $stl.Text='Falha na gravacao'
    }
    Set-FlashState $false
  }
})
function Start-Flash {
  $port=Get-SelPort $cbF
  $b=$txtBaud.Text.Trim()
  $exe=Get-ChildItem "$base\bouffalo_sdk\tools","$base\BouffaloLabDevCube" -Recurse -Filter BLFlashCommand.exe -ErrorAction SilentlyContinue | Select-Object -First 1
  if(-not $port){ [void][System.Windows.Forms.MessageBox]::Show('Selecione a porta do BL616.') }
  elseif($b -notmatch '^\d+$'){ [void][System.Windows.Forms.MessageBox]::Show('Baud invalido.') }
  elseif(-not $exe){ [void][System.Windows.Forms.MessageBox]::Show('BLFlashCommand.exe nao encontrado em bouffalo_sdk\tools nem BouffaloLabDevCube.') }
  elseif(-not (Test-Path "$fw\flash_prog_cfg.ini")){ [void][System.Windows.Forms.MessageBox]::Show("flash_prog_cfg.ini nao encontrado em $fw") }
  else {
    if($script:sp -and $script:sp.IsOpen -and ($script:sp.PortName -eq $port)){ Stop-Uart }
    $script:flog="$logs\flash_" + (Get-Date -f yyyyMMdd_HHmmss) + '.txt'
    $script:fpos=[long]0
    $rtbF.Clear()
    Add-Text $rtbF ("Porta: $port  Baud: $b`nLog: " + $script:flog + "`n`n") ([System.Drawing.Color]::Yellow) $true
    $a='/c ""' + $exe.FullName + '" --interface=uart --baudrate=' + $b + ' --port=' + $port + ' --chipname=bl616 --config=flash_prog_cfg.ini > "' + $script:flog + '" 2>&1"'
    $psi=New-Object System.Diagnostics.ProcessStartInfo 'cmd.exe',$a
    $psi.WorkingDirectory=$fw; $psi.UseShellExecute=$false; $psi.CreateNoWindow=$true
    $script:fp=[System.Diagnostics.Process]::Start($psi)
    Set-FlashState $true
    $stl.Text='Gravando...'
    $timerF.Start()
  }
}

# ---------------- UART ----------------
function Write-UartLine($l){
  $x=(Get-Date -f 'HH:mm:ss.fff') + ' ' + $l
  if($script:uw){ $script:uw.WriteLine($x) }
  if($l -match 'CORROMPIDO|STACK OVERFLOW|exception|mcause|unregistered'){ $c=[System.Drawing.Color]::Red }
  elseif($l -match '\[MON\]'){ $c=[System.Drawing.Color]::Lime }
  else { $c=[System.Drawing.Color]::Gainsboro }
  Add-Text $rtbU ($x + "`n") $c $chkScroll.Checked
}
function Set-UartState($open){
  $btnStart.Enabled=(-not $open); $btnStop.Enabled=$open; $cbU.Enabled=(-not $open); $cbBaud.Enabled=(-not $open); $btnRefU.Enabled=(-not $open)
}
function Stop-Uart {
  $timerU.Stop()
  if($script:ubuf -ne ''){ Write-UartLine $script:ubuf; $script:ubuf='' }
  if($script:sp){ try{ if($script:sp.IsOpen){ $script:sp.Close() } } catch {}; $script:sp.Dispose(); $script:sp=$null }
  if($script:uw){ $script:uw.Close(); $script:uw=$null; $stl.Text=('Log salvo: ' + $script:ulog) }
  Set-UartState $false
}
function Start-Uart {
  $port=Get-SelPort $cbU
  if(-not $port){ [void][System.Windows.Forms.MessageBox]::Show('Selecione a porta do FTDI.') }
  elseif($script:fp -and -not $script:fp.HasExited){ [void][System.Windows.Forms.MessageBox]::Show('Aguarde a gravacao terminar.') }
  else {
    $baud=[int]$cbBaud.Text
    $script:sp=New-Object System.IO.Ports.SerialPort $port,$baud,'None',8,'One'
    $script:sp.Encoding=[System.Text.Encoding]::UTF8
    try{
      $script:sp.Open()
      $script:ulog="$logs\uart_" + (Get-Date -f yyyyMMdd_HHmmss) + '.txt'
      $script:uw=New-Object System.IO.StreamWriter($script:ulog,$true,[System.Text.Encoding]::UTF8)
      $script:uw.AutoFlush=$true
      $script:ubuf=''; $script:ulast=Get-Date
      Set-UartState $true
      $stl.Text=("Gravando $port em $baud baud -> " + $script:ulog)
      $timerU.Start()
    } catch {
      [void][System.Windows.Forms.MessageBox]::Show("Nao foi possivel abrir $port : " + $_.Exception.Message)
      if($script:sp){ $script:sp.Dispose(); $script:sp=$null }
    }
  }
}
$timerU=New-Object System.Windows.Forms.Timer; $timerU.Interval=30
$timerU.Add_Tick({
  if($script:sp -and $script:sp.IsOpen){
    $d=''
    $lost=$false
    try{ $d=$script:sp.ReadExisting() } catch { $lost=$true }
    if($lost){
      Stop-Uart
      [void][System.Windows.Forms.MessageBox]::Show('A porta foi desconectada.')
    } else {
      if($d){
        $script:ulast=Get-Date
        $script:ubuf+=$d
        $parts=$script:ubuf -split "`n"
        $script:ubuf=$parts[$parts.Count-1]
        for($i=0;$i -lt $parts.Count-1;$i++){ Write-UartLine ($parts[$i].TrimEnd("`r")) }
      } elseif(($script:ubuf -ne '') -and (((Get-Date)-$script:ulast).TotalMilliseconds -gt 700)){
        Write-UartLine ($script:ubuf.TrimEnd("`r")); $script:ubuf=''
      }
    }
  }
})
function Send-Uart {
  if($script:sp -and $script:sp.IsOpen -and $txtSend.Text){
    try{
      $script:sp.Write($txtSend.Text + "`r`n")
      Add-Text $rtbU ('> ' + $txtSend.Text + "`n") ([System.Drawing.Color]::Cyan) $chkScroll.Checked
      $txtSend.Clear()
    } catch {}
  }
}

# ---------------- UI ----------------
$form=New-Ctl 'System.Windows.Forms.Form' 0 0 1000 680 'DS5 Dongle - Gravador e UART Debug'
$form.StartPosition='CenterScreen'
$tabs=New-Object System.Windows.Forms.TabControl; $tabs.Dock='Fill'
$tF=New-Object System.Windows.Forms.TabPage 'Gravar (Flash)'
$tU=New-Object System.Windows.Forms.TabPage 'UART Debug'

# aba Flash
$rtbF=New-Object System.Windows.Forms.RichTextBox; $rtbF.Dock='Fill'; $rtbF.ReadOnly=$true; $rtbF.HideSelection=$false
$rtbF.Font=$mono; $rtbF.BackColor=$cBg; $rtbF.ForeColor=[System.Drawing.Color]::Gainsboro
$pF=New-Object System.Windows.Forms.Panel; $pF.Dock='Top'; $pF.Height=80
$lblF=New-Ctl 'System.Windows.Forms.Label' 10 14 100 20 'Porta do BL616:'
$cbF=New-Ctl 'System.Windows.Forms.ComboBox' 115 10 400 24 ''; $cbF.DropDownStyle='DropDownList'
$btnRefF=New-Ctl 'System.Windows.Forms.Button' 525 9 80 26 'Atualizar'
$lblB=New-Ctl 'System.Windows.Forms.Label' 625 14 40 20 'Baud:'
$txtBaud=New-Ctl 'System.Windows.Forms.TextBox' 670 10 90 24 '2000000'
$btnFlash=New-Ctl 'System.Windows.Forms.Button' 10 42 130 30 'GRAVAR'
$btnFlash.BackColor=[System.Drawing.Color]::FromArgb(40,160,80); $btnFlash.ForeColor=[System.Drawing.Color]::White; $btnFlash.FlatStyle='Flat'
$btnCancel=New-Ctl 'System.Windows.Forms.Button' 150 42 90 30 'Cancelar'; $btnCancel.Enabled=$false
$btnLogsF=New-Ctl 'System.Windows.Forms.Button' 250 42 90 30 'Abrir logs'
$lblFw=New-Ctl 'System.Windows.Forms.Label' 355 50 600 20 ('Firmware: ' + $fw + '  (flash_prog_cfg.ini, bl616)')
$pF.Controls.AddRange(@($lblF,$cbF,$btnRefF,$lblB,$txtBaud,$btnFlash,$btnCancel,$btnLogsF,$lblFw))
$tF.Controls.Add($rtbF); $tF.Controls.Add($pF)

# aba UART
$rtbU=New-Object System.Windows.Forms.RichTextBox; $rtbU.Dock='Fill'; $rtbU.ReadOnly=$true; $rtbU.HideSelection=$false
$rtbU.Font=$mono; $rtbU.BackColor=$cBg; $rtbU.ForeColor=[System.Drawing.Color]::Gainsboro
$pU=New-Object System.Windows.Forms.Panel; $pU.Dock='Top'; $pU.Height=116
$lblU=New-Ctl 'System.Windows.Forms.Label' 10 14 100 20 'Porta do FTDI:'
$cbU=New-Ctl 'System.Windows.Forms.ComboBox' 115 10 400 24 ''; $cbU.DropDownStyle='DropDownList'
$btnRefU=New-Ctl 'System.Windows.Forms.Button' 525 9 80 26 'Atualizar'
$lblB2=New-Ctl 'System.Windows.Forms.Label' 625 14 40 20 'Baud:'
$cbBaud=New-Ctl 'System.Windows.Forms.ComboBox' 670 10 100 24 ''
[void]$cbBaud.Items.AddRange(@('9600','19200','38400','57600','115200','230400','460800','921600','1000000','2000000')); $cbBaud.Text='115200'; $cbBaud.DropDownStyle='DropDownList'
$btnStart=New-Ctl 'System.Windows.Forms.Button' 10 42 130 30 'INICIAR'
$btnStart.BackColor=[System.Drawing.Color]::FromArgb(40,160,80); $btnStart.ForeColor=[System.Drawing.Color]::White; $btnStart.FlatStyle='Flat'
$btnStop=New-Ctl 'System.Windows.Forms.Button' 150 42 90 30 'PARAR'; $btnStop.Enabled=$false
$btnClear=New-Ctl 'System.Windows.Forms.Button' 250 42 90 30 'Limpar'
$btnLogsU=New-Ctl 'System.Windows.Forms.Button' 350 42 90 30 'Abrir logs'
$chkScroll=New-Ctl 'System.Windows.Forms.CheckBox' 460 48 140 20 'Rolagem automatica'; $chkScroll.Checked=$true
$txtSend=New-Ctl 'System.Windows.Forms.TextBox' 10 82 500 24 ''
$btnSend=New-Ctl 'System.Windows.Forms.Button' 520 80 80 28 'Enviar'
$pU.Controls.AddRange(@($lblU,$cbU,$btnRefU,$lblB2,$cbBaud,$btnStart,$btnStop,$btnClear,$btnLogsU,$chkScroll,$txtSend,$btnSend))
$tU.Controls.Add($rtbU); $tU.Controls.Add($pU)

$tabs.TabPages.Add($tF); $tabs.TabPages.Add($tU)
$st=New-Object System.Windows.Forms.StatusStrip
$stl=New-Object System.Windows.Forms.ToolStripStatusLabel; $stl.Text='Pronto'
[void]$st.Items.Add($stl)
$form.Controls.Add($tabs); $form.Controls.Add($st)

$btnRefF.Add_Click({ $script:lastSig=''; Update-Ports })
$btnRefU.Add_Click({ $script:lastSig=''; Update-Ports })
$btnFlash.Add_Click({ Start-Flash })
$btnCancel.Add_Click({ if($script:fp -and -not $script:fp.HasExited){ Start-Process taskkill -ArgumentList ('/PID ' + $script:fp.Id + ' /T /F') -WindowStyle Hidden } })
$btnLogsF.Add_Click({ Start-Process explorer.exe $logs })
$btnLogsU.Add_Click({ Start-Process explorer.exe $logs })
$btnStart.Add_Click({ Start-Uart })
$btnStop.Add_Click({ Stop-Uart })
$btnClear.Add_Click({ $rtbU.Clear() })
$btnSend.Add_Click({ Send-Uart })
$txtSend.Add_KeyDown({ param($s,$e) if($e.KeyCode -eq 'Enter'){ Send-Uart; $e.SuppressKeyPress=$true } })
$form.Add_FormClosing({ param($s,$e)
  if($script:fp -and -not $script:fp.HasExited){ [void][System.Windows.Forms.MessageBox]::Show('Gravacao em andamento. Aguarde terminar ou clique em Cancelar.'); $e.Cancel=$true }
  else { Stop-Uart }
})

$timerP=New-Object System.Windows.Forms.Timer; $timerP.Interval=2500
$timerP.Add_Tick({ Update-Ports })
Update-Ports
$timerP.Start()
[void][System.Windows.Forms.Application]::Run($form)
