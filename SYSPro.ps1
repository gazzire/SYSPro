# SYSPro: libera espaço e repara o Windows. Código aberto, sem programas externos.
param([string]$Tarefa = '', [switch]$SoAnalisar)

$ErrorActionPreference = 'SilentlyContinue'
$Eu = $MyInvocation.MyCommand.Path
$Log = Join-Path (Split-Path $Eu) 'syspro.log'

function Write-Registro($texto) {
    Add-Content -Path $Log -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm'), $texto) -Encoding UTF8
}

# ---------------- limpeza ----------------
$L = $env:LOCALAPPDATA
$W = $env:SystemRoot
function New-Item-Limpeza($nome, $pastas, $marcado, $diasMin, $filtro = '*') {
    [pscustomobject]@{ Nome = $nome; Pastas = $pastas; Marcado = $marcado; Dias = $diasMin; Filtro = $filtro; Bytes = [long]0 }
}
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$Itens = @(
    New-Item-Limpeza 'Arquivos temporários (seu usuário)' @("$L\Temp") $true 1
    New-Item-Limpeza 'Arquivos temporários do Windows'    @("$W\Temp") $true 1
    New-Item-Limpeza 'Sobras de atualização do Windows'   @("$W\SoftwareDistribution\Download") $true 7
    New-Item-Limpeza 'Cache de entrega de atualizações'   @("$W\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache") $true 0
    New-Item-Limpeza 'Cache do Chrome e do Edge (não apaga senhas nem histórico)' @(
        "$L\Google\Chrome\User Data\*\Cache", "$L\Google\Chrome\User Data\*\Code Cache", "$L\Google\Chrome\User Data\*\GPUCache",
        "$L\Microsoft\Edge\User Data\*\Cache", "$L\Microsoft\Edge\User Data\*\Code Cache") $true 0
    New-Item-Limpeza 'Relatórios de erro e travamentos'   @("$L\CrashDumps", "$env:ProgramData\Microsoft\Windows\WER\ReportArchive", "$env:ProgramData\Microsoft\Windows\WER\ReportQueue", "$W\Minidump") $true 0
    New-Item-Limpeza 'Cache de programadores (pip e npm)' @("$L\pip\cache", "$L\npm-cache\_cacache") $false 0
    New-Item-Limpeza 'Cache do Firefox'                   @("$L\Mozilla\Firefox\Profiles\*\cache2") $true 0
    New-Item-Limpeza 'Cache do Brave e do Opera'          @("$L\BraveSoftware\Brave-Browser\User Data\*\Cache", "$L\Opera Software\Opera Stable\Cache") $true 0
    New-Item-Limpeza 'Cache do Discord e do VS Code'      @("$env:APPDATA\discord\Cache", "$env:APPDATA\discord\Code Cache", "$env:APPDATA\Code\Cache", "$env:APPDATA\Code\CachedData", "$env:APPDATA\Code\CachedExtensionVSIXs") $true 0
    New-Item-Limpeza 'Cache de mídia da Adobe (Premiere refaz)' @("$env:APPDATA\Adobe\Common\Media Cache Files", "$env:APPDATA\Adobe\Common\Media Cache") $false 0
    New-Item-Limpeza 'Miniaturas e ícones (o Windows recria)' @("$L\Microsoft\Windows\Explorer") $true 0 '*cache_*.db'
    New-Item-Limpeza 'Cache de vídeo e jogos'             @("$L\D3DSCache", "$L\NVIDIA\DXCache", "$L\NVIDIA\GLCache", "$L\AMD\DxCache") $true 0
    New-Item-Limpeza 'Registros antigos do Windows'       @("$W\Logs\CBS", "$W\Logs\DISM") $true 30
    New-Item-Limpeza 'Cópias deixadas pelo conserto do Windows Update' @("$W\SoftwareDistribution.bak-*", "$W\System32\catroot2.bak-*") $false 0
    New-Item-Limpeza 'Lixeira do disco C:'                @("C:\`$Recycle.Bin\$sid") $false 0
)

# Lista os arquivos sem entrar em atalhos de pasta (junções), para nunca apagar fora do lugar.
function Get-Arquivos($raiz) {
    $pilha = New-Object System.Collections.Stack
    $inicio = Get-Item -Path $raiz -Force
    foreach ($i in $inicio) {
        if ($i.PSIsContainer -and -not ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $pilha.Push($i.FullName) }
    }
    while ($pilha.Count) {
        foreach ($f in Get-ChildItem -LiteralPath $pilha.Pop() -Force) {
            if ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($f.PSIsContainer) { $pilha.Push($f.FullName) } else { $f }
        }
    }
}

function Get-Alvos($item) {
    $limite = (Get-Date).AddDays(-$item.Dias)
    foreach ($p in $item.Pastas) {
        Get-Arquivos $p | Where-Object { $_.Name -like $item.Filtro -and ($item.Dias -eq 0 -or $_.LastWriteTime -lt $limite) }
    }
}

function Measure-Item($item) {
    $item.Bytes = [long](Get-Alvos $item | Measure-Object Length -Sum).Sum
}

function Clear-Itens($item) {
    $liberado = [long]0
    foreach ($f in @(Get-Alvos $item)) {
        $tam = $f.Length
        Remove-Item -LiteralPath $f.FullName -Force
        if (-not (Test-Path -LiteralPath $f.FullName)) { $liberado += $tam }
    }
    Write-Registro ("Limpeza: {0} liberou {1}" -f $item.Nome, (Format-Tamanho $liberado))
    $liberado
}

function Format-Tamanho([long]$b) {
    if ($b -ge 1GB) { '{0:N1} GB' -f ($b / 1GB) } else { '{0:N0} MB' -f ($b / 1MB) }
}
function Get-Livre { Format-Tamanho (Get-PSDrive C).Free }

if ($SoAnalisar) {
    foreach ($i in $Itens) { Measure-Item $i; '{0,10}  {1}' -f (Format-Tamanho $i.Bytes), $i.Nome }
    'Livre agora em C: ' + (Get-Livre)
    return
}

# ---------------- reparos (rodam em uma janela própria) ----------------
$Reparos = [ordered]@{
    diagnostico = 'Diagnóstico completo (só olha)'
    completo    = 'REPARO COMPLETO (demora)'
    ponto       = 'Criar ponto de restauração'
    arquivos    = 'Consertar arquivos do Windows'
    disco       = 'Verificar erros no disco C:'
    saude       = 'Ver a saúde do HD/SSD'
    erros       = 'Ver travamentos e erros recentes'
    drivers     = 'Ver aparelhos com problema'
    internet    = 'Consertar a internet'
    update      = 'Consertar o Windows Update'
    impressora  = 'Destravar a impressora'
    som         = 'Destravar o som'
    loja        = 'Consertar a Microsoft Store'
    icones      = 'Consertar ícones e miniaturas'
    hora        = 'Acertar o relógio'
    virus       = 'Procurar vírus (Defender)'
    memoria     = 'Testar a memória RAM'
    winsxs      = 'Limpar versões antigas do Windows'
    hibernar    = 'Desligar hibernação (libera GB)'
    bateria     = 'Relatório da bateria'
}

$Extras = [ordered]@{
    seguranca   = 'Verificar segurança'
    relatorio   = 'Salvar relatório do PC'
    pastas      = 'Pastas que mais ocupam'
    duplicados  = 'Arquivos repetidos (só lista)'
    programas   = 'Programas que mais ocupam'
    inicio      = 'O que abre com o Windows'
    novidades   = 'Ver programas desatualizados'
    atualizar   = 'Atualizar todos os programas'
    rede        = 'Testar a internet'
    drivers_bkp = 'Guardar cópia dos drivers'
    limpawin    = 'Limpeza do Windows (Windows.old)'
    restaurar   = 'Voltar a um ponto de restauração'
}

function Write-Item($ok, $texto) {
    if ($ok) { Write-Host "  [OK]       $texto" -ForegroundColor Green } else { Write-Host "  [ATENÇÃO]  $texto" -ForegroundColor Yellow }
}
# robocopy /L só lista (não copia nada) e é muito mais rápido que o PowerShell para somar pastas
function Get-Soma($pasta) {
    $linhas = @(robocopy.exe $pasta.TrimEnd('\') 'C:\_nada_' /L /S /XJ /BYTES /NFL /NDL /NJH /R:0 /W:0 /MT:16 | Where-Object { $_ -match ':\s+\d+(\s+\d+){4,}' })
    if ($linhas.Count -ge 3 -and $linhas[2] -match ':\s+(\d+)') { [long]$Matches[1] } else { [long]0 }
}

function Invoke-Tarefa($nome) {
    switch ($nome) {
        'seguranca' {
            $d = Get-MpComputerStatus
            if ($d) {
                Write-Item $d.RealTimeProtectionEnabled 'Antivírus em tempo real'
                Write-Item ($d.AntivirusSignatureAge -le 3) "Vacinas do antivírus com $($d.AntivirusSignatureAge) dia(s)"
            } else { Write-Item $false 'Não consegui consultar o Defender' }
            foreach ($p in Get-NetFirewallProfile) { Write-Item ("$($p.Enabled)" -eq 'True') "Firewall: $($p.Name)" }
            $uac = (Get-ItemProperty HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System).EnableLUA
            Write-Item ($uac -eq 1) 'Aviso de administrador (UAC)'
            $rdp = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server').fDenyTSConnections
            Write-Item ($rdp -eq 1) 'Área de trabalho remota desligada'
            $smb = Get-SmbServerConfiguration
            if ($smb) { Write-Item (-not $smb.EnableSMB1Protocol) 'Protocolo antigo SMB1 desligado' }
            $eu = Get-LocalUser -Name $env:USERNAME
            if ($eu) { Write-Item $eu.PasswordRequired $(if ($eu.PasswordRequired) { "A conta $($eu.Name) exige senha" } else { "A conta $($eu.Name) pode ficar sem senha" }) }
            $ult = Get-HotFix | Sort-Object InstalledOn -Descending | Select-Object -First 1
            Write-Item ($ult.InstalledOn -gt (Get-Date).AddDays(-45)) "Última atualização do Windows: $('{0:dd/MM/yyyy}' -f $ult.InstalledOn)"
            if ([Environment]::OSVersion.Version.Build -lt 22000) { Write-Item $false 'Windows 10 saiu do suporte normal: confira as atualizações estendidas no Windows Update' }
            $pend = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
            Write-Item (-not $pend) 'Sem reinício pendente'
            $c = Get-PSDrive C
            Write-Item ($c.Free / ($c.Free + $c.Used) -ge 0.1) "Espaço livre em C: $(Get-Livre)"
            $hosts = @(Get-Content "$W\System32\drivers\etc\hosts" | Where-Object { $_.Trim() -and $_.Trim() -notmatch '^#' -and $_ -notmatch '\.ts\.net' })
            Write-Item ($hosts.Count -eq 0) "Arquivo hosts com $($hosts.Count) linha(s) ativa(s)"
            $hosts | Select-Object -First 10 | ForEach-Object { Write-Host "             $_" }
        }
        'relatorio' {
            $arq = Join-Path (Split-Path $Eu) ("relatorio-{0}.txt" -f (Get-Date -Format 'yyyyMMdd-HHmm'))
            Start-Transcript -Path $arq | Out-Null
            Invoke-Tarefa 'diagnostico'; Invoke-Tarefa 'seguranca'
            Stop-Transcript | Out-Null
            Start-Process notepad.exe "`"$arq`""
        }
        'pastas' {
            foreach ($raiz in 'C:\', $env:USERPROFILE) {
                Write-Host "`nDentro de $raiz (pode demorar)" -ForegroundColor Cyan
                Get-ChildItem $raiz -Directory -Force | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
                    ForEach-Object { [pscustomobject]@{ Bytes = Get-Soma $_.FullName; Pasta = $_.FullName } } |
                    Sort-Object Bytes -Descending | Select-Object -First 12 @{n='Tamanho';e={Format-Tamanho $_.Bytes}}, Pasta | Format-Table -AutoSize | Out-Host
            }
        }
        'duplicados' {
            Write-Host 'Comparando arquivos acima de 1 MB em Downloads, Documentos, Imagens, Vídeos e Área de Trabalho...'
            # 0x1000 e 0x400000: arquivos que estão só na nuvem (ler faria baixar)
            $todos = @("$env:USERPROFILE\Downloads") + @('MyDocuments', 'MyPictures', 'MyVideos', 'Desktop' | ForEach-Object { [Environment]::GetFolderPath($_) }) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique | ForEach-Object { Get-Arquivos ([Management.Automation.WildcardPattern]::Escape($_)) } |
                Where-Object { $_.Length -gt 1MB -and -not ([int]$_.Attributes -band 0x401000) }
            $grupos = $todos | Group-Object Length | Where-Object Count -gt 1 | ForEach-Object { $_.Group } |
                Get-FileHash -LiteralPath { $_.FullName } | Group-Object Hash | Where-Object Count -gt 1
            $sobra = [long]0
            foreach ($g in $grupos) {
                $tam = (Get-Item -LiteralPath $g.Group[0].Path -Force).Length
                $sobra += $tam * ($g.Count - 1)
                Write-Host "`n$($g.Count) cópias de $(Format-Tamanho $tam):" -ForegroundColor Cyan
                $g.Group | ForEach-Object { Write-Host "  $($_.Path)" }
            }
            Write-Host "`nEspaço ocupado pelas cópias: $(Format-Tamanho $sobra). Nada foi apagado."
        }
        'programas' {
            Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' |
                Where-Object { $_.DisplayName -and $_.EstimatedSize } | Sort-Object EstimatedSize -Descending |
                Select-Object -First 25 @{n='Tamanho';e={Format-Tamanho ([long]$_.EstimatedSize * 1KB)}}, DisplayName | Format-Table -AutoSize | Out-Host
            Write-Host 'Para remover: botão Desinstalar programas, na primeira aba.'
        }
        'inicio'    { Start-Process 'ms-settings:startupapps' }
        'novidades' { if (Get-Command winget) { winget.exe upgrade } else { Write-Host 'Instale o "Instalador de Aplicativo" pela Microsoft Store.' } }
        'atualizar' { if (Get-Command winget) { winget.exe upgrade --all } else { Write-Host 'Instale o "Instalador de Aplicativo" pela Microsoft Store.' } }
        'rede' {
            foreach ($alvo in '1.1.1.1', '8.8.8.8') { Write-Item (Test-Connection $alvo -Count 2 -Quiet) "Conexão com $alvo" }
            Write-Item ([bool](Resolve-DnsName www.microsoft.com)) 'Tradução de nomes (DNS)'
        }
        'drivers_bkp' {
            $destino = Join-Path (Split-Path $Eu) 'drivers-backup'
            New-Item -ItemType Directory -Force $destino | Out-Null
            DISM.exe /Online /Export-Driver "/Destination:$destino"
            Write-Host "Cópia em $destino"
        }
        'limpawin'  { Start-Process cleanmgr.exe '/d C:' }
        'restaurar' { Start-Process rstrui.exe }
        'ponto' {
            Enable-ComputerRestore -Drive 'C:\'
            Checkpoint-Computer -Description 'SYSPro' -RestorePointType MODIFY_SETTINGS
            Get-ComputerRestorePoint | Select-Object -Last 3 SequenceNumber, Description | Format-Table | Out-Host
            Write-Host 'O Windows só permite um ponto novo a cada 24 horas.'
        }
        'arquivos' { DISM.exe /Online /Cleanup-Image /RestoreHealth; sfc.exe /scannow }
        'disco'    { chkdsk.exe C: /scan }
        'saude'    { Get-PhysicalDisk | Format-Table FriendlyName, MediaType, HealthStatus, OperationalStatus -AutoSize | Out-Host }
        'erros' {
            Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 1, 2; StartTime = (Get-Date).AddDays(-7) } -MaxEvents 30 |
                Format-Table TimeCreated, ProviderName, Id, @{n='O que houve';e={"$($_.Message)".Split("`n")[0]}} -Wrap | Out-Host
        }
        'drivers' {
            $ruins = Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0'
            if ($ruins) { $ruins | Format-Table Name, ConfigManagerErrorCode -AutoSize | Out-Host } else { Write-Host 'Nenhum aparelho com problema.' }
        }
        'diagnostico' {
            $so = Get-CimInstance Win32_OperatingSystem
            Write-Host "$($so.Caption), ligado desde $($so.LastBootUpTime)"
            Write-Host ("Memória livre: {0:N1} de {1:N1} GB" -f ($so.FreePhysicalMemory / 1MB), ($so.TotalVisibleMemorySize / 1MB))
            Write-Host "Livre em C: $(Get-Livre)"
            foreach ($p in 'saude', 'drivers', 'erros') { Write-Host "`n-- $($Reparos[$p])" -ForegroundColor Cyan; Invoke-Tarefa $p }
            Write-Host "`n-- Programas que abrem junto com o Windows" -ForegroundColor Cyan
            Get-CimInstance Win32_StartupCommand | Format-Table Name, Location -AutoSize | Out-Host
            DISM.exe /Online /Cleanup-Image /CheckHealth
        }
        'completo' {
            foreach ($p in 'ponto', 'disco', 'arquivos', 'winsxs', 'saude', 'drivers') {
                Write-Host "`n-- $($Reparos[$p])" -ForegroundColor Cyan; Write-Registro "Reparo completo: $p"; Invoke-Tarefa $p
            }
        }
        'internet' {
            ipconfig.exe /flushdns
            netsh.exe winsock reset
            netsh.exe int ip reset
            Write-Host "`nReinicie o computador para terminar." -ForegroundColor Yellow
        }
        'update' {
            $servicos = 'wuauserv', 'bits', 'cryptsvc'
            $servicos | ForEach-Object { Stop-Service $_ -Force }
            $data = Get-Date -Format 'yyyyMMdd-HHmm'
            Rename-Item "$W\SoftwareDistribution" "SoftwareDistribution.bak-$data"
            Rename-Item "$W\System32\catroot2" "catroot2.bak-$data"
            $servicos | ForEach-Object { Start-Service $_ }
            if (Test-Path "$W\SoftwareDistribution.bak-$data") { Write-Host "`nPronto. Reinicie e procure atualizações." }
            else { Write-Host "`nNão consegui: os serviços estavam em uso. Reinicie e tente de novo." -ForegroundColor Yellow }
        }
        'impressora' {
            Stop-Service spooler -Force
            Remove-Item "$W\System32\spool\PRINTERS\*" -Force
            Start-Service spooler
            Write-Host 'Fila de impressão limpa.'
        }
        'som'    { Restart-Service AudioEndpointBuilder -Force; Start-Service Audiosrv; Get-Service Audiosrv | Out-Host }
        'loja'   { Start-Process wsreset.exe -Wait; Write-Host 'Store reiniciada.' }
        'icones' {
            Stop-Process -Name explorer -Force
            Remove-Item "$L\Microsoft\Windows\Explorer\*cache_*.db", "$L\IconCache.db" -Force
            if (-not (Get-Process explorer)) { Start-Process explorer.exe }
        }
        'hora'     { Start-Service w32time; w32tm.exe /resync }
        'virus'    { Update-MpSignature; Start-MpScan -ScanType QuickScan; Get-MpThreatDetection | Format-Table InitialDetectionTime, Resources -Wrap | Out-Host; Write-Host 'Busca rápida concluída.' }
        'memoria'  { mdsched.exe }
        'winsxs'   { DISM.exe /Online /Cleanup-Image /StartComponentCleanup }
        'hibernar' { powercfg.exe /h off; Write-Host 'Para voltar: powercfg /h on' }
        'bateria'  { $r = Join-Path (Split-Path $Eu) 'bateria.html'; powercfg.exe /batteryreport /output $r; if (Test-Path $r) { Start-Process $r } }
    }
}

if ($Tarefa) {
    $nomes = $Reparos + $Extras
    $host.UI.RawUI.WindowTitle = "SYSPro: $($nomes[$Tarefa])"
    if ($Reparos.Contains($Tarefa)) { $ErrorActionPreference = 'Continue' }
    Write-Host "`n== $($nomes[$Tarefa]) ==`n" -ForegroundColor Cyan
    Write-Registro "Reparo iniciado: $Tarefa"
    Invoke-Tarefa $Tarefa
    Write-Host "`nTerminou. Pode fechar esta janela." -ForegroundColor Green
    return
}

# ---------------- janela ----------------
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole('Administrators')
if (-not $admin) {
    Start-Process "$PSHOME\powershell.exe" -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$Eu`""
    return
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

function New-Botao($texto, $x, $y, $larg) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $texto; $b.SetBounds($x, $y, $larg, 36); $b
}
function Show-Aviso($texto, $botoes = 'OK') {
    [Windows.Forms.MessageBox]::Show($texto, 'SYSPro', $botoes)
}

$janela = New-Object Windows.Forms.Form
$janela.Text = 'SYSPro'
$janela.ClientSize = New-Object Drawing.Size(560, 440)
$janela.StartPosition = 'CenterScreen'
$janela.FormBorderStyle = 'FixedSingle'
$janela.MaximizeBox = $false
$janela.Font = New-Object Drawing.Font('Segoe UI', 10)

$abas = New-Object Windows.Forms.TabControl
$abas.Dock = 'Fill'
$aba1 = New-Object Windows.Forms.TabPage; $aba1.Text = 'Liberar espaço'
$aba2 = New-Object Windows.Forms.TabPage; $aba2.Text = 'Reparar'
$aba3 = New-Object Windows.Forms.TabPage; $aba3.Text = 'Ferramentas'
$abas.TabPages.AddRange(@($aba1, $aba2, $aba3))
$janela.Controls.Add($abas)

$status = New-Object Windows.Forms.Label
$status.SetBounds(12, 10, 520, 24)
$status.Text = "Livre em C: $(Get-Livre). Clique em Analisar."

$lista = New-Object Windows.Forms.CheckedListBox
$lista.SetBounds(12, 40, 530, 240)
$lista.CheckOnClick = $true
foreach ($i in $Itens) { [void]$lista.Items.Add($i.Nome, $i.Marcado) }

$bAnalisar = New-Botao 'Analisar' 12 295 170
$bLimpar   = New-Botao 'Limpar marcados' 192 295 170
$bGrandes  = New-Botao 'Arquivos grandes' 372 295 170
$bApps     = New-Botao 'Desinstalar programas' 12 340 170
$bLimpar.Enabled = $false
$aba1.Controls.AddRange(@($status, $lista, $bAnalisar, $bLimpar, $bGrandes, $bApps))

function Set-Ocupado($sim) {
    $janela.UseWaitCursor = $sim
    $abas.Enabled = -not $sim
    [Windows.Forms.Application]::DoEvents()
}

function Invoke-Analise {
    Set-Ocupado $true
    for ($n = 0; $n -lt $Itens.Count; $n++) {
        $status.Text = "Analisando: $($Itens[$n].Nome)..."
        [Windows.Forms.Application]::DoEvents()
        Measure-Item $Itens[$n]
        $marcado = $lista.GetItemChecked($n)
        $lista.Items[$n] = "$($Itens[$n].Nome):  $(Format-Tamanho $Itens[$n].Bytes)"
        $lista.SetItemChecked($n, $marcado)
    }
    $status.Text = "Livre em C: $(Get-Livre). Marque o que quer apagar."
    $bLimpar.Enabled = $true
    Set-Ocupado $false
}

$bAnalisar.Add_Click({ Invoke-Analise })

$bLimpar.Add_Click({
    $escolhidos = @($lista.CheckedIndices | ForEach-Object { $Itens[$_] })
    if (-not $escolhidos) { return }
    $total = [long]($escolhidos | Measure-Object Bytes -Sum).Sum
    $texto = "Apagar cerca de $(Format-Tamanho $total)?`n`nNão dá para desfazer.`n`n" + (($escolhidos | ForEach-Object Nome) -join "`n")
    if ((Show-Aviso $texto 'YesNo') -ne 'Yes') { return }
    Set-Ocupado $true
    $liberado = [long]0
    foreach ($i in $escolhidos) {
        $status.Text = "Limpando: $($i.Nome)..."
        [Windows.Forms.Application]::DoEvents()
        $liberado += Clear-Itens $i
    }
    Set-Ocupado $false
    Invoke-Analise
    Show-Aviso "Liberado: $(Format-Tamanho $liberado).`nO que estava em uso foi deixado." | Out-Null
})

$bGrandes.Add_Click({
    Set-Ocupado $true
    $status.Text = 'Procurando arquivos acima de 200 MB na sua pasta...'
    [Windows.Forms.Application]::DoEvents()
    $grandes = Get-Arquivos $env:USERPROFILE | Where-Object Length -gt 200MB | Sort-Object Length -Descending |
        Select-Object -First 100 @{n='Tamanho';e={Format-Tamanho $_.Length}}, @{n='Arquivo';e={$_.FullName}}
    Set-Ocupado $false
    $status.Text = "Livre em C: $(Get-Livre)."
    if (-not $grandes) { Show-Aviso 'Nenhum arquivo acima de 200 MB.' | Out-Null; return }
    $sel = $grandes | Out-GridView -Title 'Escolha um arquivo e clique OK para abrir a pasta dele (nada é apagado)' -OutputMode Single
    if ($sel) { Start-Process explorer.exe "/select,`"$($sel.Arquivo)`"" }
})

$bApps.Add_Click({ Start-Process 'ms-settings:appsfeatures' })

$confirmar = 'completo', 'internet', 'update', 'impressora', 'icones', 'hibernar', 'winsxs', 'atualizar'
foreach ($par in @(@($aba2, $Reparos), @($aba3, $Extras))) {
    $n = 0
    foreach ($chave in $par[1].Keys) {
        $b = New-Botao $par[1][$chave] (10 + 270 * ($n % 2)) (10 + 40 * [math]::Floor($n / 2)) 262
        $b.Tag = $chave
        $b.Add_Click({
            $t = $this.Tag
            if ($t -in $confirmar) {
                $msg = "$($this.Text)?`n`nIsso altera o computador. Salve seus trabalhos abertos."
                if ($t -eq 'internet') { $msg += "`nSe você usa IP fixo, anote-o antes." }
                if ($t -in 'winsxs', 'completo') { $msg += "`nDepois não dá para remover atualizações antigas." }
                if ($t -eq 'atualizar') { $msg += "`nOs programas podem fechar durante a atualização." }
                if ((Show-Aviso $msg 'YesNo') -ne 'Yes') { return }
            }
            Start-Process "$PSHOME\powershell.exe" -ArgumentList "-NoExit -NoProfile -ExecutionPolicy Bypass -File `"$Eu`" -Tarefa $t"
        })
        $par[0].Controls.Add($b)
        $n++
    }
}
[void]$janela.ShowDialog()
