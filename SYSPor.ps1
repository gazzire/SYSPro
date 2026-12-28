# SYSPor: libera espaço e repara o Windows. Código aberto, sem programas externos.
param([string]$Tarefa = '', [switch]$SoAnalisar)

$ErrorActionPreference = 'SilentlyContinue'
$Eu = $MyInvocation.MyCommand.Path
$Log = Join-Path (Split-Path $Eu) 'syspor.log'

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

function Invoke-Tarefa($nome) {
    switch ($nome) {
        'ponto' {
            Enable-ComputerRestore -Drive 'C:\'
            Checkpoint-Computer -Description 'SYSPor' -RestorePointType MODIFY_SETTINGS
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
    $host.UI.RawUI.WindowTitle = "SYSPor: $($Reparos[$Tarefa])"
    $ErrorActionPreference = 'Continue'
    Write-Host "`n== $($Reparos[$Tarefa]) ==`n" -ForegroundColor Cyan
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
    [Windows.Forms.MessageBox]::Show($texto, 'SYSPor', $botoes)
}

$janela = New-Object Windows.Forms.Form
$janela.Text = 'SYSPor'
$janela.ClientSize = New-Object Drawing.Size(560, 440)
$janela.StartPosition = 'CenterScreen'
$janela.FormBorderStyle = 'FixedSingle'
$janela.MaximizeBox = $false
$janela.Font = New-Object Drawing.Font('Segoe UI', 10)

$abas = New-Object Windows.Forms.TabControl
$abas.Dock = 'Fill'
$aba1 = New-Object Windows.Forms.TabPage; $aba1.Text = 'Liberar espaço'
$aba2 = New-Object Windows.Forms.TabPage; $aba2.Text = 'Reparar'
$abas.TabPages.AddRange(@($aba1, $aba2))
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

$n = 0
foreach ($chave in $Reparos.Keys) {
    $b = New-Botao $Reparos[$chave] (10 + 270 * ($n % 2)) (10 + 40 * [math]::Floor($n / 2)) 262
    $b.Tag = $chave
    $b.Add_Click({
        $t = $this.Tag
        if ($t -in 'completo', 'internet', 'update', 'impressora', 'icones', 'hibernar', 'winsxs') {
            $msg = "$($this.Text)?`n`nIsso altera o Windows. Salve seus trabalhos abertos."
            if ($t -eq 'internet') { $msg += "`nSe você usa IP fixo, anote-o antes." }
            if ($t -in 'winsxs', 'completo') { $msg += "`nDepois não dá para remover atualizações antigas." }
            if ((Show-Aviso $msg 'YesNo') -ne 'Yes') { return }
        }
        Start-Process "$PSHOME\powershell.exe" -ArgumentList "-NoExit -NoProfile -ExecutionPolicy Bypass -File `"$Eu`" -Tarefa $t"
    })
    $aba2.Controls.Add($b)
    $n++
}

[void]$janela.ShowDialog()
