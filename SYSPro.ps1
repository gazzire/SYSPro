# SYSPro: libera espaço e repara o Windows. Código aberto, sem programas externos.
param([string]$Tarefa = '', [switch]$SoAnalisar, [switch]$Elevado, [string]$Saida = '', [switch]$Medir, [string]$Limpar = '', [switch]$Grandes, [switch]$ListarIas)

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
    New-Item-Limpeza 'Lixeira do Windows'                @("C:\`$Recycle.Bin\$sid") $false 0
)

# Lista os arquivos sem entrar em atalhos de pasta (junções), para nunca apagar fora do lugar.
function Get-Arquivos($raiz) {
    $atalho = [IO.FileAttributes]::ReparsePoint
    $pilha = New-Object System.Collections.Stack
    foreach ($i in Get-Item -Path $raiz -Force) {
        if ($i.PSIsContainer -and -not ($i.Attributes -band $atalho)) { $pilha.Push($i) }
    }
    while ($pilha.Count) {
        if ($pulso) { & $pulso }
        try { $filhos = $pilha.Pop().GetFileSystemInfos() } catch { continue }
        foreach ($f in $filhos) {
            if ($f.Attributes -band $atalho) { continue }
            if ($f -is [IO.DirectoryInfo]) { $pilha.Push($f) } else { $f }
        }
    }
}

function Get-Alvos($item) {
    $limite = (Get-Date).AddDays(-$item.Dias)
    foreach ($p in $item.Pastas) {
        Get-Arquivos $p | Where-Object { $_.FullName -notlike "$L\Temp\claude\*" -and $_.Name -like $item.Filtro -and ($item.Dias -eq 0 -or $_.LastWriteTime -lt $limite) }
    }
}

function Measure-Item($item) {
    $item.Bytes = [long](Get-Alvos $item | Measure-Object Length -Sum).Sum
}

# Apaga enquanto vai listando, direto pelo .NET (muito mais rápido que Remove-Item) e avisando o andamento.
function Clear-Itens($item) {
    $liberado = [long]0; $apagados = 0
    $aviso = [Diagnostics.Stopwatch]::StartNew()
    Get-Alvos $item | ForEach-Object {
        try {
            $tam = $_.Length
            if ($_.IsReadOnly) { $_.IsReadOnly = $false }
            $_.Delete(); $liberado += $tam; $apagados++
        } catch {}   # em uso ou sem permissão: fica onde está
        if ($Saida -and $aviso.ElapsedMilliseconds -gt 500) { Send-Linha "D|$apagados|$liberado"; $aviso.Restart() }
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

# ---------------- trabalho por trás: a janela continua livre ----------------
if ($Medir -or $Limpar -or $Grandes) {
    $utf8 = New-Object Text.UTF8Encoding $false
    function Send-Linha($x) { [IO.File]::AppendAllText($Saida, "$x`r`n", $utf8) }
    $conta = @{ pastas = 0; marca = [Diagnostics.Stopwatch]::StartNew() }
    $pulso = { $conta.pastas++; if ($conta.marca.ElapsedMilliseconds -gt 500) { Send-Linha "C|$($conta.pastas)"; $conta.marca.Restart() } }
    if ($Medir) {
        for ($n = 0; $n -lt $Itens.Count; $n++) {
            Send-Linha "I|$n"; Measure-Item $Itens[$n]; Send-Linha "R|$n|$($Itens[$n].Bytes)"
        }
        Send-Linha 'FIM|0'
    }
    if ($Limpar) {
        $total = [long]0
        foreach ($n in $Limpar -split ',') { Send-Linha "I|$n"; $total += Clear-Itens $Itens[[int]$n] }
        Send-Linha "FIM|$total"
    }
    if ($Grandes) {
        Get-Arquivos $env:USERPROFILE | Where-Object Length -gt 200MB | Sort-Object Length -Descending |
            Select-Object -First 100 | ForEach-Object { Send-Linha "G|$($_.Length)|$($_.FullName)" }
        Send-Linha 'FIM|0'
    }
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
    raiox       = 'RAIO-X DO PC (só olha)'
    pendrive_salvar = 'Salvar no pendrive'
    velocidade = 'Velocidade da internet'
    pendrive_drivers = 'Instalar os drivers salvos'
    pendrive_programas = 'Instalar os programas salvos'
    seguranca   = 'Verificar segurança'
    ias         = 'IAs instaladas no computador'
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

function Get-Eventos($filtro, $max = 50) { @(Get-WinEvent -FilterHashtable $filtro -MaxEvents $max) }

# Análise completa que só consulta: não apaga, não altera e não reinicia nada.
function Invoke-RaioX {
    $dicas = New-Object System.Collections.ArrayList
    $nota = @{ v = 100 }
    function Test-Ponto($ok, $texto, $peso, $dica) {
        Write-Item $ok $texto
        if (-not $ok) { $nota.v -= $peso; if ($dica) { [void]$dicas.Add($dica) } }
    }
    function Write-Titulo($x) { Write-Host "`n$x" -ForegroundColor Cyan }
    $mes = (Get-Date).AddDays(-30)

    Write-Titulo 'ESPAÇO'
    $c = Get-PSDrive C
    $pct = $c.Free / ($c.Free + $c.Used)
    Test-Ponto ($pct -ge 0.1) ("Disco C: livre {0} ({1:P0})" -f (Get-Livre), $pct) 25 'Libere o disco C: na aba Liberar espaço.'
    $outros = Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Name -ne 'C' -and $_.Free -gt 20GB }
    foreach ($d in $outros) { Write-Host "             Disco $($d.Name): livre $(Format-Tamanho $d.Free)" }
    $pesos = [ordered]@{ 'Lixeira' = 'C:\$Recycle.Bin'; 'Temporários' = "$L\Temp"; 'Modelos do Ollama' = "$env:USERPROFILE\.ollama"; 'Downloads' = "$env:USERPROFILE\Downloads" }
    foreach ($k in $pesos.Keys) {
        if (Test-Path -LiteralPath $pesos[$k]) {
            $b = Get-Soma $pesos[$k]
            if ($b -gt 500MB) { Write-Host "             $($k): $(Format-Tamanho $b)" }
            if ($b -gt 5GB -and $pct -lt 0.1) { [void]$dicas.Add("$($k): $(Format-Tamanho $b) ocupados. Confira o que pode sair.") }
        }
    }

    Write-Titulo 'MEMÓRIA'
    $so = Get-CimInstance Win32_OperatingSystem
    $livre = $so.FreePhysicalMemory / $so.TotalVisibleMemorySize
    Test-Ponto ($livre -ge 0.2) ("Memória livre: {0:N1} de {1:N1} GB" -f ($so.FreePhysicalMemory / 1MB), ($so.TotalVisibleMemorySize / 1MB)) 10 'Feche programas que não está usando.'
    Get-Process | Group-Object ProcessName | ForEach-Object { [pscustomobject]@{ Nome = $_.Name; Bytes = ($_.Group | Measure-Object WorkingSet64 -Sum).Sum } } |
        Sort-Object Bytes -Descending | Select-Object -First 5 | ForEach-Object { Write-Host "             $($_.Nome): $(Format-Tamanho $_.Bytes)" }
    $dias = ((Get-Date) - $so.LastBootUpTime).Days
    Test-Ponto ($dias -lt 7) "Ligado há $dias dia(s)" 3 'Reinicie o computador quando puder.'

    Write-Titulo 'DESLIGAMENTOS E TRAVAMENTOS (30 dias)'
    $quedas = Get-Eventos @{ LogName = 'System'; Id = 6008; StartTime = $mes }
    Test-Ponto ($quedas.Count -eq 0) "Desligamentos inesperados: $($quedas.Count)" 15 'Desligamentos inesperados: veja tomada, fonte, bateria e aquecimento. Tenha cópia dos arquivos importantes.'
    $quedas | Select-Object -First 5 | ForEach-Object { Write-Host "             percebido em $($_.TimeCreated.ToString('dd/MM HH:mm'))" }
    $azuis = Get-Eventos @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $mes }
    Test-Ponto ($azuis.Count -eq 0) "Telas azuis registradas: $($azuis.Count)" 20 'Houve tela azul: atualize os drivers e teste a memória.'
    $azuis | Select-Object -First 3 | ForEach-Object { Write-Host "             $($_.TimeCreated.ToString('dd/MM HH:mm')) código $($_.Properties[0].Value)" }
    $video = Get-Eventos @{ LogName = 'System'; ProviderName = 'Display'; Id = 4101; StartTime = $mes }
    Test-Ponto ($video.Count -eq 0) "Falhas do driver de vídeo: $($video.Count)" 10 'A placa de vídeo falhou: atualize o driver.'
    $apps = Get-Eventos @{ LogName = 'Application'; ProviderName = 'Application Error', 'Application Hang'; StartTime = $mes } 200
    Test-Ponto ($apps.Count -lt 10) "Programas que travaram: $($apps.Count) vez(es)" 5 'Atualize os programas que mais travam.'
    $apps | ForEach-Object { $_.Properties[0].Value } | Group-Object | Sort-Object Count -Descending | Select-Object -First 4 |
        ForEach-Object { Write-Host "             $($_.Count)x $($_.Name)" }

    Write-Titulo 'PEÇAS'
    foreach ($d in Get-PhysicalDisk) {
        Test-Ponto ($d.HealthStatus -eq 'Healthy') "$($d.FriendlyName): $($d.HealthStatus)" 30 "Faça cópia dos arquivos já: o disco $($d.FriendlyName) avisa falha."
        $s = $d | Get-StorageReliabilityCounter
        if ($s.Temperature) { Test-Ponto ($s.Temperature -lt 60) "Temperatura do disco: $($s.Temperature) °C" 5 'Disco quente: limpe a ventilação.' }
        if ($s.Wear) { Test-Ponto ($s.Wear -lt 80) "Desgaste do disco: $($s.Wear)%" 10 'Disco muito gasto: planeje a troca.' }
    }
    $erros = Get-Eventos @{ LogName = 'System'; ProviderName = 'disk', 'Ntfs', 'Microsoft-Windows-Ntfs'; Level = 1, 2; StartTime = $mes }
    Test-Ponto ($erros.Count -eq 0) "Erros de leitura ou gravação: $($erros.Count)" 15 'Há erros de disco: use Verificar erros no disco C:.'
    $tpm = Get-Eventos @{ LogName = 'System'; ProviderName = 'TPM', 'Microsoft-Windows-TPM-WMI'; Level = 1, 2; StartTime = $mes }
    Test-Ponto ($tpm.Count -eq 0) "Erros do chip de segurança (TPM): $($tpm.Count)" 5 'Erro no TPM: atualize a BIOS pelo site do fabricante ou leve à assistência.'
    $ruins = @(Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0')
    Test-Ponto ($ruins.Count -eq 0) "Aparelhos com problema: $($ruins.Count)" 8 'Veja o botão Ver aparelhos com problema.'
    $ruins | Select-Object -First 4 | ForEach-Object { Write-Host "             $($_.Name)" }

    Write-Titulo 'SEGURANÇA'
    Invoke-Tarefa 'seguranca'

    Write-Titulo 'RESULTADO'
    Write-Host "  Nota de saúde: $([math]::Max(0, $nota.v)) de 100" -ForegroundColor White
    if ($dicas.Count) {
        Write-Host '  O que fazer, em ordem:'
        $n = 1; foreach ($x in $dicas) { Write-Host "   $n. $x"; $n++ }
    } else { Write-Host '  Nada urgente.' }
    Write-Host "`n  Nada foi apagado nem alterado."
}

# pergunta a versão ao comando; se responder dentro do prazo, está funcionando
function Test-Comando($caminho) {
    $vazio = [IO.Path]::GetTempFileName(); $saida = [IO.Path]::GetTempFileName(); $erro = [IO.Path]::GetTempFileName()
    try {
        $p = Start-Process cmd.exe -ArgumentList "/c `"`"$caminho`" --version`"" -NoNewWindow -PassThru -RedirectStandardInput $vazio -RedirectStandardOutput $saida -RedirectStandardError $erro
        $null = $p.Handle
        if (-not $p.WaitForExit(20000)) { taskkill.exe /PID $p.Id /T /F | Out-Null; return $false }
        return ($p.ExitCode -eq 0)
    } finally { Remove-Item -LiteralPath $vazio, $saida, $erro -Force -ErrorAction SilentlyContinue }
}

# quanto um modelo pesa neste computador (estimativa pelo tamanho; não carrega o modelo)
function Get-NotaModelo($tam, $ramTotal, $ramLivre, $vram) {
    $precisa = [long]($tam * 1.2 + 0.5GB)
    $bom = $false
    if ($precisa -gt $ramTotal * 0.7) { $nota = 'NÃO USE: pesado demais, vai travar o PC' }
    elseif ($vram -ge $precisa) { $nota = 'roda rápido na placa de vídeo'; $bom = $true }
    elseif ($precisa -le 3GB) { $nota = 'roda, e deixa o PC só um pouco lento'; $bom = $true }
    else { $nota = 'roda, mas DEIXA O PC LENTO' }
    if ($precisa -gt $ramLivre) { $nota += ' (agora falta memória: feche programas antes)'; $bom = $false }
    [pscustomobject]@{ Precisa = $precisa; Nota = $nota; Bom = $bom }
}

function Get-Vram {
    if (-not (Get-Command nvidia-smi -ErrorAction SilentlyContinue)) { return [long]0 }
    $mb = @(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits)[0]
    if ($mb -match '^\s*\d+') { [long]$mb * 1MB } else { [long]0 }
}
# só consulta: procura programas, comandos, extensões e modelos de IA (não abre nem muda nada)
function Invoke-Ias {
    $nomes = 'Claude|ChatGPT|Codex|Copilot|Gemini|Ollama|LM Studio|Cursor|Windsurf|Antigravity|Perplexity|DeepSeek|GPT4All|AnythingLLM|Jan$|Msty|Stable Diffusion|ComfyUI|Firefly|Whisper|NotebookLM|Grok'
    $so = Get-CimInstance Win32_OperatingSystem
    $ramTotal = [long]$so.TotalVisibleMemorySize * 1KB; $ramLivre = [long]$so.FreePhysicalMemory * 1KB
    $placa = (Get-CimInstance Win32_VideoController | ForEach-Object Name) -join ', '
    $vram = [long]0
    if (Get-Command nvidia-smi -ErrorAction SilentlyContinue) { $mb = @(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits)[0]; if ($mb -match '^\s*\d+') { $vram = [long]$mb * 1MB } }
    Write-Host "`nSEU COMPUTADOR" -ForegroundColor Cyan
    Write-Host "  Memória: $(Format-Tamanho $ramTotal), livre agora $(Format-Tamanho $ramLivre)"
    Write-Host "  Placa de vídeo: $placa"

    Write-Host "`nIAs ABERTAS AGORA (memória que estão usando)" -ForegroundColor Cyan
    $abertas = @(Get-Process | Where-Object ProcessName -match '^(claude|codex|ollama|ollama app|llama-server|antigravity|lm studio|cursor|windsurf|copilot|chatgpt|opencode|gemini)' |
        Group-Object { ($_.ProcessName -replace ' app$', '').ToLower() })
    foreach ($g in $abertas) {
        $uso = [long]($g.Group | Measure-Object WorkingSet64 -Sum).Sum
        Write-Item ($uso -lt 1.5GB) ("{0}: {1}{2}" -f $g.Name, (Format-Tamanho $uso), $(if ($uso -ge 1.5GB) { '  está pesando; feche se não estiver usando' } else { '  leve' }))
    }
    if (-not $abertas) { Write-Host '  Nenhuma.' }

    Write-Host "`nPROGRAMAS" -ForegroundColor Cyan
    $apps = @(Get-StartApps | Where-Object { $_.Name -match $nomes -and $_.Name -notmatch 'Uninstall|Desinstalar' } | Sort-Object Name)
    foreach ($a in $apps) {
        $tipo = if ($a.AppID -match '_crx_') { 'atalho de site, abre no navegador' } else { 'programa' }
        Write-Host ("  {0}  ({1})" -f $a.Name, $tipo)
    }
    if (-not $apps) { Write-Host '  Nenhum encontrado.' }

    Write-Host "`nCOMANDOS DE TERMINAL" -ForegroundColor Cyan
    $comandos = [ordered]@{ claude = 'Claude Code'; codex = 'Codex (OpenAI)'; gemini = 'Gemini CLI'; ollama = 'Ollama'; aider = 'Aider'; opencode = 'OpenCode'; copilot = 'GitHub Copilot'; 'cursor-agent' = 'Cursor Agent'; lms = 'LM Studio' }
    $achou = 0
    foreach ($c in $comandos.Keys) {
        $todos = @(Get-Command $c -CommandType Application, ExternalScript -ErrorAction SilentlyContinue)
        if (-not $todos) { continue }
        $achou++
        $exe = $todos | Where-Object CommandType -eq 'Application' | Select-Object -First 1
        if ($c -eq 'copilot' -or -not $exe) { Write-Host ("  {0}: instalado (não testei)  (comando: {1})" -f $comandos[$c], $c) }
        elseif (Test-Comando $exe.Source) { Write-Item $true "$($comandos[$c]): funciona  (comando: $c)" }
        else { Write-Item $false "$($comandos[$c]): não respondeu  (comando: $c)" }
    }
    if (-not $achou) { Write-Host '  Nenhum encontrado.' }

    Write-Host "`nDENTRO DO EDITOR DE CÓDIGO" -ForegroundColor Cyan
    $achou = 0
    foreach ($editor in @{ n = 'VS Code'; p = '.vscode' }, @{ n = 'Cursor'; p = '.cursor' }, @{ n = 'Antigravity'; p = '.antigravity' }) {
        $pasta = Join-Path $env:USERPROFILE "$($editor.p)\extensions"
        if (-not (Test-Path $pasta)) { continue }
        $ext = Get-ChildItem $pasta -Directory | Where-Object Name -match 'continue\.|claude|copilot|codeium|windsurf|tabnine|chatgpt|openai|gemini|cline|cody' |
            ForEach-Object { $_.Name -replace '-\d+\.\d+.*$', '' } | Sort-Object -Unique
        foreach ($e in $ext) {
            $achou++
            $bonito = switch -Regex ($e) { 'claude-dev' { 'Cline' } 'claude-code' { 'Claude Code' } '^continue\.' { 'Continue' } 'copilot-chat' { 'Copilot Chat' } 'copilot' { 'GitHub Copilot' } default { $e } }
            Write-Host "  $bonito  (no $($editor.n))"
        }
    }
    if (-not $achou) { Write-Host '  Nenhuma encontrada.' }

    Write-Host "`nMODELOS QUE RODAM NO SEU PC (ocupam disco)" -ForegroundColor Cyan
    $achou = 0; $total = [long]0
    # conta da memória: tamanho do modelo + folga. Não carrego o modelo, é uma estimativa
    function Write-Modelo($nome, $tam, $onde) {
        $r = Get-NotaModelo $tam $ramTotal $ramLivre $vram
        $precisa = $r.Precisa; $nota = $r.Nota; $bom = $r.Bom
        Write-Item $bom ("{0}  {1} no disco, usa uns {2} de memória: {3}  ({4})" -f $nome, (Format-Tamanho $tam), (Format-Tamanho $precisa), $nota, $onde)
    }
    $base = if ($env:OLLAMA_MODELS) { $env:OLLAMA_MODELS } else { "$env:USERPROFILE\.ollama\models" }
    if (Test-Path "$base\manifests") {
        foreach ($m in Get-ChildItem "$base\manifests" -Recurse -File) {
            try { $j = Get-Content $m.FullName -Raw | ConvertFrom-Json } catch { continue }
            $tam = [long](@($j.layers) + @($j.config) | Measure-Object size -Sum).Sum
            $achou++; $total += $tam
            Write-Modelo "$($m.Directory.Name):$($m.Name)" $tam 'Ollama'
        }
    }
    foreach ($pasta in "$env:USERPROFILE\.lmstudio\models", "$env:USERPROFILE\.cache\lm-studio\models") {
        if (-not (Test-Path $pasta)) { continue }
        foreach ($m in Get-ChildItem $pasta -Recurse -File -Filter *.gguf) {
            $achou++; $total += $m.Length
            Write-Modelo $m.BaseName $m.Length 'LM Studio'
        }
    }
    if ($achou) { Write-Host "  Juntos: $(Format-Tamanho $total)" } else { Write-Host '  Nenhum encontrado.' }
    Write-Host "`nEM QUAIS PROJETOS FOI USADA" -ForegroundColor Cyan
    foreach ($id in $IaComRegistro.Keys) { Write-Host "  $($IaComRegistro[$id]): $(Format-Projetos (Get-IaProjetos $id))" }
    Write-Host '  Os modelos locais não guardam em qual projeto foram usados.'
    Write-Host "`nIsto só mostra. Nada foi apagado nem alterado."
    Write-Host 'IAs usadas direto no site, sem instalar, não aparecem aqui.'
}

# lê os registros que cada IA deixa no computador e devolve as pastas dos projetos
function Find-Campo($arquivos, $padrao) {
    foreach ($a in $arquivos) {
        try { $texto = [IO.File]::ReadAllText($a) } catch { continue }
        foreach ($m in [regex]::Matches($texto, $padrao)) { $m.Groups[1].Value -replace '\\\\', '\' }
    }
}

function Get-IaProjetos($id) {
    $casa = $env:USERPROFILE
    $pastas = @(switch ($id) {
        'claude-code' { Find-Campo "$casa\.claude.json" '"([A-Za-z]:(?:/|\\\\)[^"]*)":\s*\{' }
        'codex' {
            $novos = Get-ChildItem "$casa\.codex\sessions" -Recurse -File -Filter *.jsonl -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 100
            foreach ($a in $novos) {
                $linha = Get-Content -LiteralPath $a.FullName -TotalCount 1
                if ($linha -match '"cwd":"((?:[^"\\]|\\.)*)"') { $Matches[1] -replace '\\\\', '\' }
            }
        }
        'continue' {
            foreach ($p in Find-Campo (Get-ChildItem "$casa\.continue\sessions" -File -Filter *.json -ErrorAction SilentlyContinue | ForEach-Object FullName) '"workspaceDirectory":\s*"([^"]+)"') {
                if ($p -like 'file:*') { ([uri]$p).LocalPath } else { $p }
            }
        }
        'cline' { Find-Campo "$env:APPDATA\Code\User\globalStorage\saoudrizwan.claude-dev\state\taskHistory.json" '"cwdOnTaskInitialization":\s*"([^"]+)"' }
    })
    $nomes = foreach ($p in $pastas) {
        $p = ($p -replace '/', '\' -replace '\\\.claude\\worktrees\\.*$', '').TrimEnd('\')
        if (-not $p -or $p -match '\\AppData\\|^[A-Za-z]:$' -or $p -eq $casa) { continue }
        Split-Path $p -Leaf
    }
    @($nomes | Sort-Object -Unique)
}

function Format-Projetos($lista) {
    if (-not $lista.Count) { return 'sem registro' }
    $t = ($lista | Select-Object -First 8) -join ', '
    if ($lista.Count -gt 8) { $t += " e mais $($lista.Count - 8)" }
    $t
}

$IaComRegistro = [ordered]@{ 'claude-code' = 'Claude Code'; codex = 'Codex'; continue = 'Continue'; cline = 'Cline' }
# ---------------- pendrive: só cria uma pasta nova, nunca apaga nem formata ----------------
function Save-Pendrive($destino) {
    if (-not $destino -or -not (Test-Path -LiteralPath $destino)) { Write-Item $false 'Pendrive não encontrado. Coloque e clique em Procurar.'; return }
    $base = "SYSPro-Recuperacao-$env:COMPUTERNAME-$(Get-Date -Format 'yyyy-MM-dd-HHmm')"
    $pasta = Join-Path $destino $base
    for ($n = 2; Test-Path -LiteralPath $pasta; $n++) { $pasta = Join-Path $destino "$base-$n" }
    New-Item -ItemType Directory -Path $pasta | Out-Null
    if (-not (Test-Path -LiteralPath $pasta)) { Write-Item $false 'Não consegui gravar no pendrive. Veja se está protegido contra gravação.'; return }
    Write-Host "Salvando em $pasta`n"

    $origem = Split-Path $Eu -Parent
    Copy-Item -LiteralPath $Eu -Destination (Join-Path $pasta 'SYSPro.ps1')
    foreach ($a in 'Abrir SYSPro.bat', 'LICENSE') { if (Test-Path -LiteralPath (Join-Path $origem $a)) { Copy-Item -LiteralPath (Join-Path $origem $a) -Destination $pasta } }
    Write-Item (Test-Path -LiteralPath (Join-Path $pasta 'SYSPro.ps1')) 'Programa SYSPro'
    $chaves = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $programas = @(Get-ItemProperty $chaves -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and -not $_.SystemComponent } |
        ForEach-Object { "$($_.DisplayName)  $($_.DisplayVersion)".Trim() } | Sort-Object -Unique)
    $programas | Set-Content -LiteralPath (Join-Path $pasta 'lista-programas.txt') -Encoding UTF8
    Write-Item ($programas.Count -gt 0) "Lista de programas ($($programas.Count))"

    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Host '  Montando a lista para reinstalar (pode levar um minuto)...'
        winget.exe export -o (Join-Path $pasta 'programas.json') --accept-source-agreements | Out-Null
    }
    Write-Item (Test-Path -LiteralPath (Join-Path $pasta 'programas.json')) 'Lista para reinstalar sozinho (winget)'

    Write-Host '  Copiando os drivers (pode levar alguns minutos)...'
    $drivers = Join-Path $pasta 'drivers'
    New-Item -ItemType Directory -Path $drivers | Out-Null
    DISM.exe /Online /Export-Driver "/Destination:$drivers" | Out-Null
    $quantos = @(Get-ChildItem -LiteralPath $drivers -Recurse -Filter *.inf).Count
    Write-Item ($LASTEXITCODE -eq 0 -and $quantos -gt 0) "Drivers ($quantos)"

    @(
        'SYSPro - como recuperar o computador'
        ''
        '1. Dê dois cliques em "Abrir SYSPro.bat" (nesta pasta) e clique em Sim.'
        '2. Entre na aba Pendrive.'
        '3. Clique em "Instalar os drivers" e depois em "Instalar os programas" (precisa de internet).'
        ''
        'A lista completa dos programas está em lista-programas.txt.'
        'Este pendrive NÃO liga o computador se o Windows não abrir, e NÃO guarda seus documentos e fotos.'
    ) | Set-Content -LiteralPath (Join-Path $pasta 'LEIA-ME.txt') -Encoding UTF8
    Write-Item (Test-Path -LiteralPath (Join-Path $pasta 'LEIA-ME.txt')) 'Instruções (LEIA-ME.txt)'

    Write-Host "`nPronto. Nada foi apagado do pendrive."
}
function Install-Programas($pasta) {
    $lista = Join-Path $pasta 'programas.json'
    if (-not (Test-Path -LiteralPath $lista)) { Write-Host 'Não achei programas.json nessa pasta.'; return }
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { Write-Host 'Instale o "Instalador de Aplicativo" pela Microsoft Store e tente de novo.'; return }
    winget.exe import -i $lista --ignore-unavailable --accept-package-agreements --accept-source-agreements
    Write-Host "`nTerminou. Programas que o Windows não conhece estão em lista-programas.txt: instale pelo site deles."
}
function Install-Drivers($pasta) {
    $drivers = Join-Path $pasta 'drivers'
    if (-not (Get-ChildItem -LiteralPath $drivers -Recurse -Filter *.inf)) { Write-Host 'Não há drivers salvos nessa pasta.'; return }
    pnputil.exe /add-driver "$drivers\*.inf" /subdirs /install
    Write-Host "`nTerminou. Se algo não funcionar, reinicie o computador."
}
# velocidade aproximada: troca dados de teste com o servidor público da Cloudflare
function Measure-Internet {
    foreach ($p in Get-NetAdapter -Physical | Where-Object Status -eq 'Up') { Write-Host "  Ligação: $($p.Name) a $($p.LinkSpeed) (entre o PC e o roteador)" }
    $ping = @(Test-Connection -ComputerName 1.1.1.1 -Count 4 -ErrorAction SilentlyContinue)
    if ($ping) { $ms = [int]($ping | Measure-Object ResponseTime -Average).Average; Write-Item ($ms -lt 80) "Tempo de resposta: $ms ms ($($ping.Count) de 4 voltaram)" } else { Write-Item $false 'Sem resposta ao teste' }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $web = New-Object Net.WebClient
    try {
        Write-Host '  Medindo o download...'
        $t = [Diagnostics.Stopwatch]::StartNew()
        $dados = $web.DownloadData('https://speed.cloudflare.com/__down?bytes=25000000')
        $mb = $dados.Length * 8 / 1e6 / $t.Elapsed.TotalSeconds
        Write-Item ($mb -ge 25) ("Download: {0:N0} Mbps" -f $mb)
        Write-Host '  Medindo o upload...'
        $envio = New-Object byte[] 5000000
        $t.Restart()
        [void]$web.UploadData('https://speed.cloudflare.com/__up', $envio)
        $mb = $envio.Length * 8 / 1e6 / $t.Elapsed.TotalSeconds
        Write-Item ($mb -ge 5) ("Upload: {0:N0} Mbps" -f $mb)
    } catch { Write-Item $false "Não consegui medir: $($_.Exception.Message)" }
    Write-Host "`nÉ uma medida aproximada: feche downloads e vídeos antes de comparar com o plano."
}
function Invoke-Tarefa($nome) {
    switch ($nome) {
        'raiox' { Invoke-RaioX }
        'velocidade' { Measure-Internet }
        'pendrive_drivers' { Install-Drivers $env:SYSPRO_SALVO }
        'pendrive_programas' { Install-Programas $env:SYSPRO_SALVO }
        'pendrive_salvar' { Save-Pendrive $env:SYSPRO_PENDRIVE }
        'ias' { Invoke-Ias }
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
            $(Invoke-Tarefa 'diagnostico'; Invoke-Tarefa 'seguranca') *>&1 | Out-String -Stream -Width 100 | Set-Content -LiteralPath $arq -Encoding UTF8
            Start-Process notepad.exe "`"$arq`""
        }
        'pastas' {
            foreach ($raiz in 'C:\', $env:USERPROFILE) {
                Write-Host "`nDentro de $raiz (pode demorar)" -ForegroundColor Cyan
                Get-ChildItem $raiz -Directory -Force | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
                    ForEach-Object { [pscustomobject]@{ Bytes = Get-Soma $_.FullName; Pasta = $_.FullName } } |
                    Sort-Object Bytes -Descending | Select-Object -First 12 @{n='Tamanho';e={Format-Tamanho $_.Bytes}}, Pasta | Format-Table -AutoSize | Out-String -Width 100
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
                Select-Object -First 25 @{n='Tamanho';e={Format-Tamanho ([long]$_.EstimatedSize * 1KB)}}, DisplayName | Format-Table -AutoSize | Out-String -Width 100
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
            Get-ComputerRestorePoint | Select-Object -Last 3 SequenceNumber, Description | Format-Table | Out-String -Width 100
            Write-Host 'O Windows só permite um ponto novo a cada 24 horas.'
        }
        'arquivos' { DISM.exe /Online /Cleanup-Image /RestoreHealth; sfc.exe /scannow }
        'disco'    { chkdsk.exe C: /scan }
        'saude'    { Get-PhysicalDisk | Format-Table FriendlyName, MediaType, HealthStatus, OperationalStatus -AutoSize | Out-String -Width 100 }
        'erros' {
            Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 1, 2; StartTime = (Get-Date).AddDays(-7) } -MaxEvents 30 |
                Format-Table TimeCreated, ProviderName, Id, @{n='O que houve';e={"$($_.Message)".Split("`n")[0]}} -Wrap | Out-String -Width 100
        }
        'drivers' {
            $ruins = Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0'
            if ($ruins) { $ruins | Format-Table Name, ConfigManagerErrorCode -AutoSize | Out-String -Width 100 } else { Write-Host 'Nenhum aparelho com problema.' }
        }
        'diagnostico' {
            $so = Get-CimInstance Win32_OperatingSystem
            Write-Host "$($so.Caption), ligado desde $($so.LastBootUpTime)"
            Write-Host ("Memória livre: {0:N1} de {1:N1} GB" -f ($so.FreePhysicalMemory / 1MB), ($so.TotalVisibleMemorySize / 1MB))
            Write-Host "Livre em C: $(Get-Livre)"
            foreach ($p in 'saude', 'drivers', 'erros') { Write-Host "`n-- $($Reparos[$p])" -ForegroundColor Cyan; Invoke-Tarefa $p }
            Write-Host "`n-- Programas que abrem junto com o Windows" -ForegroundColor Cyan
            Get-CimInstance Win32_StartupCommand | Format-Table Name, Location -AutoSize | Out-String -Width 100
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
        'som'    { Restart-Service AudioEndpointBuilder -Force; Start-Service Audiosrv; Get-Service Audiosrv | Out-String -Width 100 }
        'loja'   { Start-Process wsreset.exe -Wait; Write-Host 'Store reiniciada.' }
        'icones' {
            Stop-Process -Name explorer -Force
            Remove-Item "$L\Microsoft\Windows\Explorer\*cache_*.db", "$L\IconCache.db" -Force
            if (-not (Get-Process explorer)) { Start-Process explorer.exe }
        }
        'hora'     { Start-Service w32time; w32tm.exe /resync }
        'virus'    { Update-MpSignature; Start-MpScan -ScanType QuickScan; Get-MpThreatDetection | Format-Table InitialDetectionTime, Resources -Wrap | Out-String -Width 100; Write-Host 'Busca rápida concluída.' }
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
    if ($Saida) {
        $utf8 = New-Object Text.UTF8Encoding $false
        Invoke-Tarefa $Tarefa *>&1 | Out-String -Stream -Width 100 | ForEach-Object {
            [IO.File]::AppendAllText($Saida, (($_ -replace "`0", '') + "`r`n"), $utf8)
        }
        Write-Registro "Concluído: $Tarefa"
        return
    }
    Invoke-Tarefa $Tarefa
    Write-Host "`nTerminou. Pode fechar esta janela." -ForegroundColor Green
    return
}

# ---------------- janela ----------------
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin -and $Elevado) {
    # trava: nunca reabre duas vezes
    Add-Type -AssemblyName System.Windows.Forms
    [void][Windows.Forms.MessageBox]::Show('Não consegui permissão de administrador. O SYSPro vai fechar.', 'SYSPro')
    return
}
if (-not $admin) {
    Start-Process "$PSHOME\powershell.exe" -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Eu`" -Elevado"
    return
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
# texto nítido em telas com zoom do Windows
Add-Type -Namespace SysPro -Name Tela -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'
[void][SysPro.Tela]::SetProcessDPIAware()
[Windows.Forms.Application]::EnableVisualStyles()

function New-Cor($hex) { [Drawing.ColorTranslator]::FromHtml($hex) }
$cFundo = New-Cor '#F4F6FA'; $cMenu = New-Cor '#1F2A44'; $cDestaque = New-Cor '#2563EB'; $cTexto = New-Cor '#1F2937'; $cSuave = New-Cor '#4B5563'

function New-Texto($pai, $texto, $x, $y, $larg, $alt, $tam = 10, $cor = $cTexto, $estilo = 'Regular') {
    $l = New-Object Windows.Forms.Label
    $l.Text = $texto; $l.SetBounds($x, $y, $larg, $alt); $l.ForeColor = $cor
    $l.Font = New-Object Drawing.Font('Segoe UI', $tam, [Drawing.FontStyle]$estilo)
    $pai.Controls.Add($l); $l
}
function New-Botao($pai, $texto, $x, $y, $larg, $alt = 42, $principal = $false) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $texto; $b.SetBounds($x, $y, $larg, $alt); $b.FlatStyle = 'Flat'; $b.Cursor = 'Hand'
    if ($principal) { $b.BackColor = $cDestaque; $b.ForeColor = 'White'; $b.FlatAppearance.BorderSize = 0 }
    else { $b.BackColor = 'White'; $b.ForeColor = $cTexto; $b.FlatAppearance.BorderColor = New-Cor '#D1D5DB' }
    $pai.Controls.Add($b); $b
}
function Show-Aviso($texto, $botoes = 'OK') {
    [Windows.Forms.MessageBox]::Show($texto, 'SYSPro', $botoes)
}
# ---------------- desinstalar IAs: nada vem marcado e tudo pede confirmação ----------------
$IaCatalogo = @(
    @{ id = 'claude-code'; nome = 'Claude Code'; npm = '@anthropic-ai/claude-code'; proc = '^claude$'; pastas = 'H\.claude', 'H\.claude.json' }
    @{ id = 'codex'; nome = 'Codex'; npm = '@openai/codex'; proc = '^codex'; pastas = 'H\.codex' }
    @{ id = 'gemini'; nome = 'Gemini CLI'; npm = '@google/gemini-cli'; pastas = 'H\.gemini'; soComPrograma = $true }
    @{ id = 'opencode'; nome = 'OpenCode'; npm = 'opencode-ai'; proc = '^opencode'; pastas = 'H\.opencode', 'H\.config\opencode', 'H\.local\share\opencode' }
    @{ id = 'copilot'; nome = 'GitHub Copilot (comando)'; npm = '@github/copilot'; pastas = 'H\.copilot'; soComPrograma = $true }
    @{ id = 'continue'; nome = 'Continue (no VS Code)'; ext = 'continue.continue'; proc = '^Code$'; pastas = 'H\.continue', 'A\Code\User\globalStorage\continue.continue' }
    @{ id = 'cline'; nome = 'Cline (no VS Code)'; ext = 'saoudrizwan.claude-dev'; proc = '^Code$'; pastas = 'H\.cline', 'A\Code\User\globalStorage\saoudrizwan.claude-dev' }
    @{ id = 'ollama'; nome = 'Ollama'; programa = '^Ollama'; proc = '^ollama'; pastas = 'H\.ollama', 'L\Ollama' }
    @{ id = 'antigravity'; nome = 'Antigravity'; programa = '^Antigravity'; proc = '^Antigravity'; pastas = 'H\.antigravity', 'A\Antigravity' }
    @{ id = 'lmstudio'; nome = 'LM Studio'; programa = '^LM Studio'; proc = '^LM Studio'; pastas = 'H\.lmstudio', 'A\LM Studio' }
    @{ id = 'claude-app'; nome = 'Claude (aplicativo)'; appx = 'Claude'; proc = '^claude$'; pastas = 'A\Claude' }
)

# programa instalado do jeito tradicional: usa o desinstalador dele
function Get-Programa($padrao) {
    $chaves = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    Get-ItemProperty $chaves -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match $padrao -and $_.UninstallString } | Select-Object -First 1
}
# só aceita pastas de dentro do usuário; nunca a própria pasta do usuário ou do AppData
function Test-PastaSegura($caminho) {
    $c = [IO.Path]::GetFullPath($caminho).TrimEnd('\')
    $raizes = @($env:USERPROFILE, $env:APPDATA, $env:LOCALAPPDATA) | ForEach-Object { $_.TrimEnd('\') }
    $proibidas = $raizes + @('AppData', 'Desktop', 'Documents', 'Downloads', 'Pictures' | ForEach-Object { Join-Path $env:USERPROFILE $_ })
    if ($proibidas -contains $c) { return $false }
    if (-not ($raizes | Where-Object { $c.StartsWith("$_\", [StringComparison]::OrdinalIgnoreCase) })) { return $false }
    $item = Get-Item -LiteralPath $c -Force -ErrorAction SilentlyContinue
    [bool]($item -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))
}

function Move-ParaLixeira($caminho) {
    if (-not (Test-PastaSegura $caminho)) { return $false }
    Add-Type -AssemblyName Microsoft.VisualBasic
    try {
        if (Test-Path -LiteralPath $caminho -PathType Container) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($caminho, 'AllDialogs', 'SendToRecycleBin') }
        else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($caminho, 'AllDialogs', 'SendToRecycleBin') }
    } catch { return $false }
    -not (Test-Path -LiteralPath $caminho)
}

function Test-Aberta($i) { [bool]($i.Proc -and (Get-Process | Where-Object ProcessName -match $i.Proc)) }
function Get-IaItens {
    foreach ($ia in $IaCatalogo) {
        $item = [pscustomobject]@{ Id = $ia.id; Nome = $ia.nome; Npm = $null; Ext = $null; Modelo = $null; Programa = $null; Appx = $null; Proc = $ia.proc; Pastas = @(); Bytes = [long]0; Projetos = @() }
        if ($ia.npm -and (Test-Path "$env:APPDATA\npm\node_modules\$($ia.npm)")) { $item.Npm = $ia.npm; $item.Bytes += Get-Soma "$env:APPDATA\npm\node_modules\$($ia.npm)" }
        if ($ia.ext) {
            $dirs = @(Get-ChildItem "$env:USERPROFILE\.vscode\extensions" -Directory -Filter "$($ia.ext)-*" -ErrorAction SilentlyContinue)
            if ($dirs) { $item.Ext = $ia.ext; foreach ($d in $dirs) { $item.Bytes += Get-Soma $d.FullName } }
        }
        if ($ia.programa) {
            $p = Get-Programa $ia.programa
            if ($p) {
                $item.Programa = $ia.programa
                if ($p.InstallLocation -and (Test-Path $p.InstallLocation.Trim('"'))) { $item.Bytes += Get-Soma $p.InstallLocation.Trim('"') }
            }
        }
        if ($ia.appx -and (Get-AppxPackage -Name $ia.appx)) { $item.Appx = $ia.appx }
        $instalada = $item.Npm -or $item.Ext -or $item.Programa -or $item.Appx
        if ($instalada -or -not $ia.soComPrograma) {
            $item.Pastas = @(foreach ($p in $ia.pastas) {
                $raiz = switch ($p.Substring(0, 1)) { 'H' { $env:USERPROFILE } 'A' { $env:APPDATA } 'L' { $env:LOCALAPPDATA } }
                $real = $raiz + $p.Substring(1)
                if (Test-Path -LiteralPath $real) { $real }
            })
            foreach ($p in $item.Pastas) { $item.Bytes += if (Test-Path -LiteralPath $p -PathType Container) { Get-Soma $p } else { (Get-Item -LiteralPath $p -Force).Length } }
        }
        if ($instalada -or $item.Pastas.Count) { $item }
    }
    $base = if ($env:OLLAMA_MODELS) { $env:OLLAMA_MODELS } else { "$env:USERPROFILE\.ollama\models" }
    foreach ($m in Get-ChildItem "$base\manifests" -Recurse -File -ErrorAction SilentlyContinue) {
        try { $j = Get-Content $m.FullName -Raw | ConvertFrom-Json } catch { continue }
        $nome = "$($m.Directory.Name):$($m.Name)"
        if ($m.Directory.Parent.Name -ne 'library') { $nome = "$($m.Directory.Parent.Name)/$nome" }
        [pscustomobject]@{ Id = 'modelo'; Nome = "Modelo $nome"; Npm = $null; Ext = $null; Modelo = $nome; Programa = $null; Appx = $null; Proc = $null; Pastas = @()
            Bytes = [long](@($j.layers) + @($j.config) | Measure-Object size -Sum).Sum; Projetos = @() }
    }
}

# espera um comando terminar sem congelar a janela; devolve o código de saída
function Invoke-Espera($linha) {
    $p = Start-Process cmd.exe -ArgumentList "/c `"$linha`"" -PassThru -WindowStyle Minimized
    $null = $p.Handle
    while (-not $p.HasExited) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
    $p.ExitCode
}

function Get-Resumo($i) {
    $partes = @()
    if ($i.Modelo) { $partes += 'modelo do Ollama (apagado de vez; dá para baixar de novo)' }
    if ($i.Npm) { $partes += "comando ($($i.Npm))" }
    if ($i.Ext) { $partes += 'extensão do VS Code' }
    if ($i.Programa) { $partes += 'programa (abre o desinstalador dele)' }
    if ($i.Appx) { $partes += 'aplicativo (abre a tela de Apps do Windows)' }
    if ($i.Pastas.Count) { $partes += "$($i.Pastas.Count) pasta(s) de dados" }
    $partes -join ' + '
}

function Remove-Ia($i) {
    if (Test-Aberta $i) { return "$($i.Nome): não removi nada porque está aberto. Feche e tente de novo." }
    if ($i.Modelo -and (Invoke-Espera "ollama rm $($i.Modelo)") -ne 0) { return "$($i.Nome): não removi. Abra o Ollama e tente de novo." }
    if ($i.Npm) {
        [void](Invoke-Espera "npm uninstall -g $($i.Npm)")
        if (Test-Path "$env:APPDATA\npm\node_modules\$($i.Npm)") { return "$($i.Nome): o npm não conseguiu remover. Feche a IA e tente de novo." }
    }
    if ($i.Ext -and (Invoke-Espera "code --uninstall-extension $($i.Ext)") -ne 0) { return "$($i.Nome): o VS Code não conseguiu remover a extensão." }
    if ($i.Programa) {
        $p = Get-Programa $i.Programa
        if ($p) {
            Start-Process cmd.exe -ArgumentList "/c `"$($p.UninstallString)`"" -WindowStyle Hidden
            Show-Aviso "Abri o desinstalador do $($i.Nome). Quando ele terminar, clique em OK aqui." | Out-Null
            if (Get-Programa $i.Programa) { return "$($i.Nome): o programa continua instalado. Não mexi nas pastas." }
        }
    }
    if ($i.Appx) {
        Start-Process 'ms-settings:appsfeatures'
        Show-Aviso "Na tela que abriu, desinstale '$($i.Appx)'. Depois clique em OK aqui." | Out-Null
        if (Get-AppxPackage -Name $i.Appx) { return "$($i.Nome): o aplicativo continua instalado." }
    }
    $ficou = @(foreach ($p in $i.Pastas) { if ((Test-Path -LiteralPath $p) -and -not (Move-ParaLixeira $p)) { $p } })
    if ($ficou) { return "$($i.Nome): removido, mas não consegui mover: $($ficou -join ', ')" }
    "$($i.Nome): removido."
}

function Get-Detalhe($i) {
    $t = "$($i.Nome): $(Get-Resumo $i)"
    if ($i.Id -eq 'claude-code') { $t += "`n   Atenção: a pasta .claude também guarda as conversas de código do app Claude." }
    foreach ($p in $i.Pastas) { $t += "`n   $p" }
    if ($i.Modelo -and @($i.Projetos | Where-Object { $_ }).Count) { $t += "`n   CUIDADO: citado em $(Format-Projetos @($i.Projetos)). Esses projetos podem parar de funcionar." }
    if ($i.Projetos.Count -and -not $i.Modelo) { $t += "`n   Usada em: $(Format-Projetos $i.Projetos)" }
    $t
}

# procura o nome de cada modelo nos arquivos dos projetos, para você não apagar o que faz falta
function Find-Citacoes($modelos) {
    $achado = @{}
    if (-not $modelos) { return $achado }
    $padroes = @{}
    foreach ($m in $modelos) { $padroes[$m] = '(?<![\w.-])' + [regex]::Escape(($m -replace ':latest$', '')) + '(?![\w.-])' }
    $qualquer = ($padroes.Values) -join '|'
    $casa = $env:USERPROFILE
    $raizes = "$env:SystemDrive\Projetos", "$casa\Projetos", "$casa\source\repos", "$casa\Documents\GitHub" | Where-Object { Test-Path $_ } | Sort-Object -Unique
    $pular = '^(node_modules|\.git|dist|build|venv|\.venv|__pycache__|site-packages|backup.*|_backup.*|pareceres)$'
    $proprio = Split-Path $Eu -Parent
    $anotar = { param($texto, $projeto) foreach ($m in $modelos) { if ($texto -match $padroes[$m]) { if (-not $achado[$m]) { $achado[$m] = @{} }; $achado[$m][$projeto] = 1 } } }
    $relogio = [Diagnostics.Stopwatch]::StartNew()
    foreach ($raiz in $raizes) {
        $pilha = New-Object System.Collections.Stack
        foreach ($d in Get-ChildItem -LiteralPath $raiz -Directory) { if ($d.FullName -ne $proprio) { $pilha.Push(@($d.FullName, $d.Name, 1)) } }
        while ($pilha.Count -and $relogio.Elapsed.TotalSeconds -lt 30) {
            $pasta, $projeto, $nivel = $pilha.Pop()
            foreach ($item in Get-ChildItem -LiteralPath $pasta -Force) {
                if ($item.PSIsContainer) {
                    if ($nivel -lt 4 -and $item.Name -notmatch $pular -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $pilha.Push(@($item.FullName, $projeto, ($nivel + 1))) }
                } elseif ($item.Length -lt 300KB -and $item.Extension -match '^\.(py|js|ts|json|md|yaml|yml|toml|env|bat|ps1|cs)$') {
                    try { $texto = [IO.File]::ReadAllText($item.FullName) } catch { continue }
                    if ($texto -match $qualquer) { & $anotar $texto $projeto }
                }
            }
        }
    }
    $cfg = "$casa\.continue\config.yaml"
    if (Test-Path $cfg) { & $anotar ([IO.File]::ReadAllText($cfg)) 'Continue' }
    $achado
}
# ---- aba IAs: a lista é montada por trás, para a janela não travar
function Get-ListaIas {
    $lista = @(Get-IaItens)
    $so = Get-CimInstance Win32_OperatingSystem
    $ramTotal = [long]$so.TotalVisibleMemorySize * 1KB; $ramLivre = [long]$so.FreePhysicalMemory * 1KB; $vram = Get-Vram
    $citado = Find-Citacoes @($lista | Where-Object Modelo | ForEach-Object Modelo)
    foreach ($i in $lista) {
        $i | Add-Member Oque (Get-Resumo $i) -Force
        $situacao = 'instalada'; $atencao = $false
        if ($i.Modelo) {
            $r = Get-NotaModelo $i.Bytes $ramTotal $ramLivre $vram
            $situacao = $r.Nota; $atencao = -not $r.Bom
        } else {
            $comando = @{ 'claude-code' = 'claude'; codex = 'codex'; gemini = 'gemini'; opencode = 'opencode' }[$i.Id]
            $exe = if ($comando) { Get-Command $comando -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1 }
            if ($exe) { if (Test-Comando $exe.Source) { $situacao = 'funciona' } else { $situacao = 'não respondeu'; $atencao = $true } }
            if ($i.Proc -and $i.Id -ne 'claude-code') {
                $uso = [long](Get-Process | Where-Object ProcessName -match $i.Proc | Measure-Object WorkingSet64 -Sum).Sum
                if ($uso) { $situacao += ", aberta usando $(Format-Tamanho $uso)"; if ($uso -ge 1.5GB) { $atencao = $true } }
            }
        }
        $i | Add-Member Situacao $situacao -Force
        $i | Add-Member Atencao $atencao -Force
        $projetos = @(if ($i.Modelo) { if ($citado[$i.Modelo]) { $citado[$i.Modelo].Keys } } else { Get-IaProjetos $i.Id })
        $i.Projetos = @($projetos | Sort-Object)
    }
    $lista
}

if ($ListarIas) {
    [IO.File]::WriteAllText("$Saida.tmp", (ConvertTo-Json @(Get-ListaIas) -Depth 4), (New-Object Text.UTF8Encoding $false))
    Move-Item -LiteralPath "$Saida.tmp" -Destination $Saida -Force
    return
}
$estado = @{ ocupado = $false; limpando = $false; analisado = $false; proc = $null; arq = ''; lidas = 0; nome = ''; voltar = 'Início'; relogio = $null }

# Roda a tarefa sem janela separada e mostra a resposta na tela Resultado
function Start-Tarefa($t) {
    $nome = ($Reparos + $Extras)[$t]
    if ($t -in 'atualizar', 'pendrive_programas', 'pendrive_drivers') {
        # instaladores podem fazer perguntas: precisam de janela própria
        Start-Process "$PSHOME\powershell.exe" -ArgumentList "-NoExit -NoProfile -ExecutionPolicy Bypass -File `"$Eu`" -Tarefa $t"
        Show-Aviso 'Abri uma janela azul. Acompanhe por lá.' | Out-Null
        return
    }
    if ($estado.ocupado) { Show-Aviso "Ainda estou fazendo: $($estado.nome).`nEspere terminar." | Out-Null; return }
    $estado.ocupado = $true; $estado.nome = $nome; $estado.lidas = 0
    $estado.arq = Join-Path $env:TEMP ("syspro-{0}.txt" -f [guid]::NewGuid())
    $estado.relogio = [Diagnostics.Stopwatch]::StartNew()
    $atual = $paginas.Keys | Where-Object { $paginas[$_].Visible -and $_ -ne 'Resultado' } | Select-Object -First 1
    if ($atual) { $estado.voltar = $atual }
    $resTitulo.Text = $nome
    $bRemover.Visible = ($t -eq 'ias')
    $resSaida.Clear()
    $resEstado.Text = 'Trabalhando...'; $resEstado.BackColor = New-Cor '#DBEAFE'; $resEstado.ForeColor = New-Cor '#1E40AF'
    $resBarra.Visible = $true
    $bVoltar.Text = 'Voltar (continua trabalhando)'
    $estado.proc = Start-Process "$PSHOME\powershell.exe" -NoNewWindow -PassThru -ArgumentList "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Eu`" -Tarefa $t -Saida `"$($estado.arq)`""
    Show-Pagina 'Resultado'
    $vigia.Start()
}

function Add-Saida {
    try { $linhas = @([IO.File]::ReadAllLines($estado.arq)) } catch { return }
    for ($i = $estado.lidas; $i -lt $linhas.Count; $i++) {
        $l = $linhas[$i]
        $resSaida.SelectionStart = $resSaida.TextLength
        $resSaida.SelectionColor = if ($l -match '\[ATENÇÃO\]') { New-Cor '#B45309' } elseif ($l -match '\[OK\]') { New-Cor '#15803D' } else { $cTexto }
        $resSaida.AppendText("$l`n")
    }
    if ($linhas.Count -gt $estado.lidas) { $resSaida.ScrollToCaret() }
    $estado.lidas = $linhas.Count
}

$janela = New-Object Windows.Forms.Form
$janela.Text = 'SYSPro'
$janela.ClientSize = New-Object Drawing.Size(860, 580)
$janela.StartPosition = 'CenterScreen'
$janela.FormBorderStyle = 'Sizable'
$janela.BackColor = $cFundo
$janela.Font = New-Object Drawing.Font('Segoe UI', 10)

$menu = New-Object Windows.Forms.Panel
$menu.SetBounds(0, 0, 200, 580); $menu.BackColor = $cMenu
$janela.Controls.Add($menu)
[void](New-Texto $menu 'SYSPro' 20 22 170 38 18 'White' 'Bold')
[void](New-Texto $menu 'Cuide do seu PC' 22 62 170 22 9 (New-Cor '#9CA3AF'))

$paginas = @{}
$navegacao = @{}
$y = 110
foreach ($nome in 'Início', 'Liberar espaço', 'Reparar', 'Ferramentas', 'IAs', 'Pendrive', 'Internet', 'Resultado') {
    $p = New-Object Windows.Forms.Panel
    $p.SetBounds(200, 0, 660, 580); $p.Visible = $false
    $janela.Controls.Add($p); $paginas[$nome] = $p
    $b = New-Object Windows.Forms.Button
    $b.Text = "   $nome"; $b.Tag = $nome; $b.SetBounds(0, $y, 200, 48); $b.TextAlign = 'MiddleLeft'
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0; $b.ForeColor = 'White'; $b.BackColor = $cMenu; $b.Cursor = 'Hand'
    $b.Font = New-Object Drawing.Font('Segoe UI', 11)
    $b.Add_Click({ Show-Pagina $this.Tag })
    $menu.Controls.Add($b); $navegacao[$nome] = $b
    $y += 50
}

function Show-Pagina($nome) {
    if ($nome -eq 'Internet') { Update-Internet }
    if ($nome -eq 'Pendrive') { Update-Pendrives }
    if ($nome -eq 'IAs' -and -not $abaIas.carregada) { Start-ListaIas }
    foreach ($k in $paginas.Keys) {
        $paginas[$k].Visible = ($k -eq $nome)
        $navegacao[$k].BackColor = if ($k -eq $nome) { $cDestaque } else { $cMenu }
    }
}
function Add-Titulo($pagina, $titulo, $explica) {
    [void](New-Texto $pagina $titulo 24 18 600 36 17 $cTexto 'Bold')
    [void](New-Texto $pagina $explica 26 56 600 24 10 $cSuave)
}

# ---- Início
$inicio = $paginas['Início']
Add-Titulo $inicio 'Olá! Vamos ver como está o seu PC?' 'Nada é apagado nem alterado sem você confirmar.'
$discoTexto = New-Texto $inicio '' 26 112 600 26 12 $cTexto 'Bold'
$barra = New-Object Windows.Forms.Panel; $barra.SetBounds(28, 144, 600, 22); $barra.BackColor = New-Cor '#E5E7EB'
$cheio = New-Object Windows.Forms.Panel; $barra.Controls.Add($cheio); $inicio.Controls.Add($barra)
$discoAviso = New-Texto $inicio '' 26 174 600 24 10
$bRaioX = New-Botao $inicio "Fazer o Raio-X do PC`nDá uma nota de saúde e diz o que fazer" 28 220 600 84 $true
$bRaioX.Font = New-Object Drawing.Font('Segoe UI', 13, [Drawing.FontStyle]::Bold)
$bIr = New-Botao $inicio "Liberar espaço no disco`nVeja o que pode ser apagado" 28 320 600 72
$bIr.Font = New-Object Drawing.Font('Segoe UI', 12)
$bSeg = New-Botao $inicio "Verificar segurança`nAntivírus, firewall e atualizações" 28 406 600 72
$bSeg.Font = New-Object Drawing.Font('Segoe UI', 12)
$bIas = New-Botao $inicio "Inteligências artificiais`nVer, conferir e desinstalar" 28 492 600 72
$bIas.Font = New-Object Drawing.Font('Segoe UI', 12)
$bIas.Add_Click({ Show-Pagina 'IAs' })
$bRaioX.Add_Click({ Start-Tarefa 'raiox' })
$bSeg.Add_Click({ Start-Tarefa 'seguranca' })
$bIr.Add_Click({ Show-Pagina 'Liberar espaço'; if (-not $estado.analisado -and -not $estado.disco) { Invoke-Analise } })

function Update-Disco {
    $c = Get-PSDrive C
    $total = $c.Free + $c.Used
    $uso = $c.Used / $total
    $discoTexto.Text = "Disco C: $(Format-Tamanho $c.Free) livres de $(Format-Tamanho $total)"
    $cheio.SetBounds(0, 0, [int]($barra.Width * $uso), $barra.Height)
    if ($uso -gt 0.9) { $cheio.BackColor = New-Cor '#DC2626'; $discoAviso.Text = 'Seu disco está quase cheio. Vale liberar espaço.'; $discoAviso.ForeColor = New-Cor '#DC2626' }
    else { $cheio.BackColor = New-Cor '#16A34A'; $discoAviso.Text = 'Espaço em ordem.'; $discoAviso.ForeColor = New-Cor '#16A34A' }
}

# ---- Liberar espaço
$limpeza = $paginas['Liberar espaço']
Add-Titulo $limpeza 'Liberar espaço' ''
$passo = New-Texto $limpeza '' 26 56 600 24 10 $cSuave
$status = New-Texto $limpeza 'Passo 1: clique em Analisar. Nada é apagado.' 28 84 600 30 10 $cTexto 'Bold'
$status.TextAlign = 'MiddleLeft'; $status.BackColor = New-Cor '#DBEAFE'; $status.ForeColor = New-Cor '#1E40AF'
$progresso = New-Object Windows.Forms.ProgressBar; $progresso.SetBounds(28, 117, 600, 8); $progresso.Visible = $false
$limpeza.Controls.Add($progresso)
$lista = New-Object Windows.Forms.ListView
$lista.SetBounds(28, 128, 600, 348); $lista.View = 'Details'; $lista.CheckBoxes = $true; $lista.FullRowSelect = $true
$lista.HeaderStyle = 'Nonclickable'; $lista.BorderStyle = 'FixedSingle'; $lista.BackColor = 'White'; $lista.ForeColor = $cTexto; $lista.MultiSelect = $false
[void]$lista.Columns.Add('O que é', 440)
[void]$lista.Columns.Add('Tamanho', 130, 'Right')
$gSeguro = New-Object Windows.Forms.ListViewGroup('Recomendado: seguro apagar, o PC recria o que precisar')
$gOpcional = New-Object Windows.Forms.ListViewGroup('Opcional: marque só se tiver certeza')
[void]$lista.Groups.Add($gSeguro); [void]$lista.Groups.Add($gOpcional)
foreach ($i in $Itens) {
    $linha = New-Object Windows.Forms.ListViewItem($i.Nome)
    [void]$linha.SubItems.Add('')
    $linha.Group = if ($i.Marcado) { $gSeguro } else { $gOpcional }
    $linha.Checked = $i.Marcado
    [void]$lista.Items.Add($linha)
}
$limpeza.Controls.Add($lista)
function Set-Colunas {
    $larg = $lista.ClientSize.Width
    $lista.Columns[1].Width = [int]($larg * 0.18)
    $lista.Columns[0].Width = $larg - $lista.Columns[1].Width - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth - 4
}
function Set-Tamanho($n, $texto) { $lista.Items[$n].SubItems[1].Text = $texto }
function Set-Passo($n) {
    $nomes = 'Analisar', 'Marcar o que apagar', 'Limpar'
    $passo.Text = (0..2 | ForEach-Object { if ($_ -eq $n - 1) { "▶ $($_ + 1). $($nomes[$_].ToUpper())" } else { "$($_ + 1). $($nomes[$_])" } }) -join '      '
}
Set-Passo 1
$bAnalisar = New-Botao $limpeza 'Analisar' 28 484 290 40 $true
$bLimpar   = New-Botao $limpeza 'Limpar marcados' 338 484 290 40
$bGrandes  = New-Botao $limpeza 'Ver arquivos grandes' 28 530 290 38
$bApps     = New-Botao $limpeza 'Desinstalar programas' 338 530 290 38
$bLimpar.Enabled = $false

function Set-Faixa($texto, $tipo = 'info') {
    $status.Text = $texto
    $cores = @{ info = '#DBEAFE', '#1E40AF'; ok = '#DCFCE7', '#166534'; alerta = '#FEF3C7', '#92400E' }
    $status.BackColor = New-Cor $cores[$tipo][0]; $status.ForeColor = New-Cor $cores[$tipo][1]
}
function Set-Principal($botao, $sim) {
    if (-not $botao.Enabled) { $botao.BackColor = New-Cor '#E5E7EB'; $botao.ForeColor = $cSuave; $botao.FlatAppearance.BorderSize = 0 }
    elseif ($sim) { $botao.BackColor = $cDestaque; $botao.ForeColor = 'White'; $botao.FlatAppearance.BorderSize = 0 }
    else { $botao.BackColor = 'White'; $botao.ForeColor = $cTexto; $botao.FlatAppearance.BorderSize = 1 }
}
function Update-BotaoLimpar {
    if (-not $estado.analisado -or $estado.disco) { return }
    $soma = [long]0
    foreach ($n in $lista.CheckedIndices) { $soma += $Itens[$n].Bytes }
    $bLimpar.Text = "Limpar marcados ($(Format-Tamanho $soma))"
    $bLimpar.Enabled = $soma -gt 0
    Set-Principal $bLimpar ($soma -gt 0)
    Set-Principal $bAnalisar ($soma -eq 0)
}
$lista.Add_ItemChecked({ Update-BotaoLimpar })
Set-Principal $bLimpar $false

$estado.disco = ''

function Start-Disco($tipo, $argumentos) {
    $estado.disco = $tipo; $estado.dLidas = 0; $estado.apagados = 0; $estado.bytes = 0; $estado.atual = ''; $estado.pastas = 0
    $estado.achados = New-Object System.Collections.ArrayList
    $estado.dArq = Join-Path $env:TEMP ("syspro-{0}.txt" -f [guid]::NewGuid())
    $estado.dRelogio = [Diagnostics.Stopwatch]::StartNew()
    foreach ($b in $bAnalisar, $bLimpar, $bGrandes) { $b.Enabled = $false; Set-Principal $b $false }
    $progresso.Value = 0; $progresso.Visible = $true
    $progresso.Style = if ($tipo -eq 'medir') { 'Blocks' } else { 'Marquee' }
    Set-Faixa 'Começando... pode continuar usando o programa.'
    $estado.dProc = Start-Process "$PSHOME\powershell.exe" -NoNewWindow -PassThru -ArgumentList "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Eu`" $argumentos -Saida `"$($estado.dArq)`""
    $motor.Start()
}

function Invoke-Analise {
    if ($estado.disco) { return }
    $progresso.Maximum = $Itens.Count
    $estado.analisado = $false
    for ($n = 0; $n -lt $Itens.Count; $n++) { Set-Tamanho $n 'na fila' }
    $bLimpar.Text = 'Limpar marcados'
    Start-Disco 'medir' '-Medir'
    Set-Passo 1
    $bAnalisar.Text = 'Parar análise'; $bAnalisar.Enabled = $true; Set-Principal $bAnalisar $false
}

function Stop-Analise {
    $motor.Stop(); $estado.dProc.Kill(); $estado.disco = ''
    Remove-Item -LiteralPath $estado.dArq -Force
    $progresso.Visible = $false
    for ($n = 0; $n -lt $Itens.Count; $n++) { if ($lista.Items[$n].SubItems[1].Text -in 'na fila', 'calculando...') { Set-Tamanho $n '' } }
    $bAnalisar.Text = 'Analisar de novo'; $bGrandes.Enabled = $true
    Set-Principal $bGrandes $false; Set-Principal $bAnalisar $true
    Set-Faixa 'Análise parada. Nada foi apagado.' 'alerta'
}

function Complete-Disco($valor) {
    $motor.Stop()
    $tipo = $estado.disco; $estado.disco = ''; $estado.limpando = $false
    $progresso.Visible = $false
    foreach ($b in $bAnalisar, $bGrandes) { $b.Enabled = $true; Set-Principal $b $false }
    Set-Principal $bAnalisar $true
    Remove-Item -LiteralPath $estado.dArq -Force
    Update-Disco
    if ($tipo -eq 'medir') {
        $estado.analisado = $true
        $bAnalisar.Text = 'Analisar de novo'
        Set-Passo 2
        Update-BotaoLimpar
        $soma = [long]0
        foreach ($n in $lista.CheckedIndices) { $soma += $Itens[$n].Bytes }
        if ($estado.liberado) {
            Set-Faixa "Concluído! Liberei $($estado.liberado). Livre agora em C: $(Get-Livre)." 'ok'
            $estado.liberado = ''
        } else {
            Set-Faixa "Pronto! Dá para liberar $(Format-Tamanho $soma). Passo 2: confira as marcas e clique em Limpar." 'ok'
        }
    }
    if ($tipo -eq 'limpar') {
        $estado.liberado = Format-Tamanho ([long]$valor)
        Show-Aviso "Liberado: $($estado.liberado).`nLivre agora em C: $(Get-Livre).`n`nO que estava em uso foi deixado." | Out-Null
        Invoke-Analise
    }
    if ($tipo -eq 'grandes') {
        Update-BotaoLimpar
        Set-Faixa "Busca concluída: $($estado.achados.Count) arquivo(s) acima de 200 MB." 'ok'
        if ($estado.achados.Count) {
            $sel = $estado.achados | Out-GridView -Title 'Escolha um arquivo e clique OK para abrir a pasta dele (nada é apagado)' -OutputMode Single
            if ($sel) { Start-Process explorer.exe "/select,`"$($sel.Arquivo)`"" }
        }
    }
}

$motor = New-Object Windows.Forms.Timer
$motor.Interval = 300
$motor.Add_Tick({
    $terminou = $estado.dProc.HasExited
    try { $linhas = @([IO.File]::ReadAllLines($estado.dArq)) } catch { $linhas = @() }
    $fim = $null
    for ($k = $estado.dLidas; $k -lt $linhas.Count; $k++) {
        $p = $linhas[$k].Split('|')
        switch ($p[0]) {
            'I' { $estado.atual = $Itens[[int]$p[1]].Nome; $estado.pos = [int]$p[1] + 1
                  Set-Tamanho ([int]$p[1]) $(if ($estado.disco -eq 'limpar') { 'limpando...' } else { 'calculando...' }) }
            'C' { $estado.pastas = [int]$p[1] }
            'D' { $estado.apagados = [int]$p[1]; $estado.bytes = [long]$p[2] }
            'R' {
                $n = [int]$p[1]; $Itens[$n].Bytes = [long]$p[2]
                Set-Tamanho $n $(if ($Itens[$n].Bytes -lt 1MB) { 'nada' } else { Format-Tamanho $Itens[$n].Bytes })
                $progresso.Value = $n + 1
            }
            'G' { [void]$estado.achados.Add([pscustomobject]@{ Tamanho = Format-Tamanho ([long]$p[1]); Arquivo = $p[2] }) }
            'FIM' { $fim = $p[1] }
        }
    }
    if ($linhas.Count -gt $estado.dLidas) { $estado.dLidas = $linhas.Count }
    if ($null -ne $fim) { Complete-Disco $fim; return }
    if ($terminou) {
        $motor.Stop(); $estado.disco = ''; $estado.limpando = $false; $progresso.Visible = $false
        foreach ($b in $bAnalisar, $bGrandes) { $b.Enabled = $true; Set-Principal $b $false }
        Set-Principal $bAnalisar $true
        $bAnalisar.Text = 'Analisar'
        Set-Faixa 'A tarefa parou antes do fim. Tente de novo.' 'alerta'
        return
    }
    $oque = switch ($estado.disco) { 'medir' { "Analisando $($estado.pos) de $($Itens.Count): $($estado.atual)" } 'limpar' { "Limpando: $($estado.atual)" } default { 'Procurando arquivos grandes' } }
    $conta = if ($estado.disco -eq 'limpar') { "$($estado.apagados) arquivos apagados, $(Format-Tamanho $estado.bytes)" } else { "$($estado.pastas) pastas vistas" }
    Set-Faixa "$oque  ($([int]$estado.dRelogio.Elapsed.TotalSeconds) s, $conta)"
})

function Stop-Limpeza {
    if ((Show-Aviso "Parar a limpeza?`nO que já foi apagado não volta." 'YesNo') -ne 'Yes' -or $estado.disco -ne 'limpar') { return }
    Stop-Analise
    $estado.limpando = $false
    Set-Faixa 'Limpeza parada. O que já foi apagado não volta.' 'alerta'
    Update-Disco
}
$bAnalisar.Add_Click({ if ($estado.disco -eq 'medir') { Stop-Analise } elseif ($estado.disco -eq 'limpar') { Stop-Limpeza } else { Invoke-Analise } })

$bLimpar.Add_Click({
    if ($estado.disco) { return }
    $marcados = @($lista.CheckedIndices)
    if (-not $marcados) { return }
    $escolhidos = @($marcados | ForEach-Object { $Itens[$_] })
    $total = [long]($escolhidos | Measure-Object Bytes -Sum).Sum
    $texto = "Apagar cerca de $(Format-Tamanho $total)?`n`nNão dá para desfazer.`n`n" + (($escolhidos | ForEach-Object Nome) -join "`n")
    if ($escolhidos.Nome -contains 'Lixeira do Windows') { $texto = "ATENÇÃO: a LIXEIRA está marcada. O que está nela não volta.`n`n" + $texto }
    if ((Show-Aviso $texto 'YesNo') -ne 'Yes') { Set-Faixa 'Nada foi apagado.' 'alerta'; return }
    $estado.limpando = $true
    Set-Passo 3
    $progresso.Maximum = $Itens.Count
    Start-Disco 'limpar' "-Limpar $($marcados -join ',')"
    $bAnalisar.Text = 'Parar limpeza'; $bAnalisar.Enabled = $true; Set-Principal $bAnalisar $false
})

$bGrandes.Add_Click({ if (-not $estado.disco) { Start-Disco 'grandes' '-Grandes' } })

$bApps.Add_Click({ Start-Process 'ms-settings:appsfeatures' })

# ---- Reparar e Ferramentas
$explica = @{
    diagnostico = 'Mostra erros e programas. Não muda nada'; completo = 'Faz os principais consertos de uma vez'
    ponto = 'Para poder voltar atrás depois'; arquivos = 'Quando o Windows falha ou trava'
    disco = 'Procura defeitos no disco'; saude = 'Mostra se o disco avisa falha'
    erros = 'O que deu errado nos últimos dias'; drivers = 'Peças que o Windows não reconhece'
    internet = 'Sem conexão ou páginas não abrem'; update = 'Atualizações que não instalam'
    impressora = 'Impressão presa na fila'; som = 'O computador ficou mudo'
    loja = 'A Store não abre ou não baixa'; icones = 'Ícones brancos ou trocados'
    hora = 'Data ou hora erradas'; virus = 'Busca rápida com o antivírus'
    memoria = 'Pode pedir para reiniciar'; winsxs = 'Apaga sobras de atualizações'
    hibernar = 'Libera espaço. Dá para religar'; bateria = 'Saúde da bateria do notebook'
    raiox = 'Nota de saúde e o que fazer'; seguranca = 'Antivírus, firewall e atualizações'
    ias = 'Programas e modelos de IA. Só mostra'
    relatorio = 'Arquivo de texto para a assistência'; pastas = 'Onde o espaço está indo'
    duplicados = 'Mostra cópias. Não apaga'; programas = 'Os maiores instalados'
    inicio = 'Abre a lista do Windows'; novidades = 'Só mostra o que há de novo'
    atualizar = 'Instala as versões novas'; rede = 'Vê se a conexão responde'
    drivers_bkp = 'Útil antes de formatar'; limpawin = 'Abre a limpeza do próprio Windows'
    restaurar = 'Desfaz mudanças recentes'
}
$confirmar = 'completo', 'internet', 'update', 'impressora', 'icones', 'hibernar', 'winsxs', 'atualizar', 'memoria'
$dicas = New-Object Windows.Forms.ToolTip

Add-Titulo $paginas['Reparar'] 'Reparar' 'Use quando algo estiver com problema. Os que mexem no PC pedem confirmação.'
Add-Titulo $paginas['Ferramentas'] 'Ferramentas' 'Consultas e utilidades do dia a dia.'
foreach ($par in @(@('Reparar', $Reparos), @('Ferramentas', $Extras))) {
    $grade = New-Object Windows.Forms.FlowLayoutPanel
    $grade.SetBounds(24, 92, 628, 474); $grade.AutoScroll = $true
    $paginas[$par[0]].Controls.Add($grade)
    foreach ($chave in $par[1].Keys) {
        if ($chave -eq 'ias') { continue }   # as IAs têm aba própria
        if ($chave -like 'pendrive_*' -or $chave -eq 'velocidade') { continue }
        $b = New-Botao $grade "$($par[1][$chave])`n$($explica[$chave])" 0 0 296 58
        $b.Tag = $chave; $b.TextAlign = 'MiddleLeft'; $b.Font = New-Object Drawing.Font('Segoe UI', 9)
        $dicas.SetToolTip($b, $explica[$chave])
        $b.Add_Click({
            $t = $this.Tag
            if ($t -in $confirmar) {
                $msg = "$($this.Text)?`n`nIsso altera o computador. Salve seus trabalhos abertos."
                if ($t -eq 'internet') { $msg += "`nSe você usa IP fixo, anote-o antes." }
                if ($t -in 'winsxs', 'completo') { $msg += "`nDepois não dá para remover atualizações antigas." }
                if ($t -eq 'atualizar') { $msg += "`nOs programas podem fechar durante a atualização." }
                if ((Show-Aviso $msg 'YesNo') -ne 'Yes') { return }
            }
            Start-Tarefa $t
        })
    }
}

$resultado = $paginas['Resultado']
$resTitulo = New-Texto $resultado '' 24 18 600 36 17 $cTexto 'Bold'
$resEstado = New-Texto $resultado '' 28 60 600 32 10 $cTexto 'Bold'
$resEstado.TextAlign = 'MiddleLeft'
$resBarra = New-Object Windows.Forms.ProgressBar; $resBarra.SetBounds(28, 95, 600, 8); $resBarra.Style = 'Marquee'; $resultado.Controls.Add($resBarra)
$resSaida = New-Object Windows.Forms.RichTextBox
$resSaida.SetBounds(28, 112, 600, 400); $resSaida.ReadOnly = $true; $resSaida.BackColor = 'White'; $resSaida.BorderStyle = 'None'
$resSaida.Font = New-Object Drawing.Font('Consolas', 9.5); $resSaida.WordWrap = $true
$resultado.Controls.Add($resSaida)
$bVoltar = New-Botao $resultado 'Voltar' 28 524 600 42 $true
$bVoltar.Add_Click({ Show-Pagina $estado.voltar })
$bRemover = New-Botao $resultado 'Abrir a aba IAs' 450 16 178 38
$bRemover.Visible = $false; $bRemover.BringToFront()
$bRemover.Add_Click({ Show-Pagina 'IAs' })
$navegacao['Resultado'].Text = '   Último resultado'
$navegacao['Resultado'].Visible = $false

$vigia = New-Object Windows.Forms.Timer
$vigia.Interval = 400
$vigia.Add_Tick({
    $navegacao['Resultado'].Visible = $true
    $terminou = $estado.proc.HasExited
    Add-Saida
    $seg = [int]$estado.relogio.Elapsed.TotalSeconds
    if ($terminou) {
        $vigia.Stop()
        $estado.ocupado = $false
        $resBarra.Visible = $false
        $resEstado.Text = "Concluído em $seg s. Leia abaixo; linhas em laranja pedem atenção."
        $resEstado.BackColor = New-Cor '#DCFCE7'; $resEstado.ForeColor = New-Cor '#166534'
        $bVoltar.Text = 'Voltar'
        Remove-Item -LiteralPath $estado.arq -Force
        Update-Disco
    } else {
        $resEstado.Text = "Trabalhando há $seg s. Não desligue o computador."
    }
})

# ---- aba IAs
$pIas = $paginas['IAs']
Add-Titulo $pIas 'IAs do computador' 'Tudo sobre as inteligências artificiais instaladas.'
$iaStatus = New-Texto $pIas '' 28 90 600 28 10 $cTexto 'Bold'
$iaStatus.TextAlign = 'MiddleLeft'
$iaLista = New-Object Windows.Forms.ListView
$iaLista.SetBounds(28, 124, 600, 388); $iaLista.View = 'Details'; $iaLista.CheckBoxes = $true; $iaLista.FullRowSelect = $true; $iaLista.ShowItemToolTips = $true
$iaLista.Font = New-Object Drawing.Font('Segoe UI', 9.5)
foreach ($c in 'IA', 'Situação', 'Tamanho', 'Projetos que usam ou citam') { [void]$iaLista.Columns.Add($c, 100) }
$pIas.Controls.Add($iaLista)
$bIaTirar = New-Botao $pIas 'Desinstalar marcadas' 28 524 190 40 $true
$bIaAtualizar = New-Botao $pIas 'Atualizar lista' 228 524 190 40
$bIaRelatorio = New-Botao $pIas 'Relatório completo' 438 524 190 40

$abaIas = @{ carregada = $false; proc = $null; arq = ''; relogio = $null }
$iaPartes = @(0.24, 0.34, 0.11, 0.31)
function Set-ColunasIas {
    $w = $iaLista.ClientSize.Width - 4
    for ($n = 0; $n -lt $iaLista.Columns.Count; $n++) { $iaLista.Columns[$n].Width = [int]($w * $iaPartes[$n]) }
}
$iaLista.Add_Resize({ Set-ColunasIas })
Set-ColunasIas

function Add-LinhaIa($i) {
    $linha = New-Object Windows.Forms.ListViewItem([string]$i.Nome)
    [void]$linha.SubItems.Add([string]$i.Situacao)
    [void]$linha.SubItems.Add((Format-Tamanho $i.Bytes))
    $usos = @($i.Projetos | Where-Object { $_ })
    [void]$linha.SubItems.Add($(if ($usos) { Format-Projetos $usos } else { 'não achei' }))
    $linha.Tag = $i; $linha.ToolTipText = "$($i.Nome)`n$($i.Situacao)`n$($i.Oque)`n$($usos -join ', ')"
    if ($i.Atencao) { $linha.ForeColor = New-Cor '#B45309' }
    [void]$iaLista.Items.Add($linha)
}

function Start-ListaIas {
    if ($abaIas.proc -and -not $abaIas.proc.HasExited) { return }
    $abaIas.carregada = $true
    $abaIas.arq = Join-Path $env:TEMP ("syspro-ias-{0}.json" -f [guid]::NewGuid())
    $abaIas.relogio = [Diagnostics.Stopwatch]::StartNew()
    $iaLista.Items.Clear()
    $iaStatus.Text = 'Procurando as IAs...'
    $abaIas.proc = Start-Process "$PSHOME\powershell.exe" -NoNewWindow -PassThru -ArgumentList "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Eu`" -ListarIas -Saida `"$($abaIas.arq)`""
    $iaTempo.Start()
}

$iaTempo = New-Object Windows.Forms.Timer
$iaTempo.Interval = 300
$iaTempo.Add_Tick({
    if (-not $abaIas.proc.HasExited) { $iaStatus.Text = "Procurando as IAs... $([int]$abaIas.relogio.Elapsed.TotalSeconds) s. Pode usar as outras abas."; return }
    $iaTempo.Stop()
    if (-not (Test-Path -LiteralPath $abaIas.arq)) { $iaStatus.Text = 'Não consegui montar a lista. Clique em Atualizar lista.'; return }
    $dados = [IO.File]::ReadAllText($abaIas.arq) | ConvertFrom-Json
    Remove-Item -LiteralPath $abaIas.arq -Force
    foreach ($i in $dados) { Add-LinhaIa $i }
    Set-ColunasIas
    $iaStatus.Text = "$($iaLista.Items.Count) item(ns) encontrados em $([int]$abaIas.relogio.Elapsed.TotalSeconds) s."
})
$bIaAtualizar.Add_Click({ Start-ListaIas })
$bIaRelatorio.Add_Click({ Start-Tarefa 'ias' })
$bIaTirar.Add_Click({
    if ($abaIas.proc -and -not $abaIas.proc.HasExited) { return }
    $itens = @($iaLista.CheckedItems | ForEach-Object { $_.Tag })
    if (-not $itens) { Show-Aviso 'Marque pelo menos uma IA na lista.' | Out-Null; return }
    $texto = "Remover do computador?`n`n" + (($itens | ForEach-Object { Get-Detalhe $_ }) -join "`n`n")
    if ([Windows.Forms.MessageBox]::Show($texto, 'SYSPro - confirme', 'YesNo', 'Warning', 'Button2') -ne 'Yes') { $iaStatus.Text = 'Nada foi removido.'; return }
    $janela.Enabled = $false
    $recados = foreach ($i in $itens) { $iaStatus.Text = "Removendo $($i.Nome)..."; [Windows.Forms.Application]::DoEvents(); Remove-Ia $i }
    $janela.Enabled = $true
    Show-Aviso ($recados -join "`n") | Out-Null
    Update-Disco
    Start-ListaIas
})
# ---- aba Pendrive
$pPen = $paginas['Pendrive']
Add-Titulo $pPen 'Pendrive' 'Guarde o que precisa antes de formatar ou consertar. Nada é apagado do pendrive.'
[void](New-Texto $pPen '1. Coloque o pendrive e escolha:' 28 100 600 26 11 $cTexto 'Bold')
$penLista = New-Object Windows.Forms.ComboBox
$penLista.SetBounds(28, 132, 430, 30); $penLista.DropDownStyle = 'DropDownList'; $pPen.Controls.Add($penLista)
$bPenProcurar = New-Botao $pPen 'Procurar de novo' 468 128 160 36
[void](New-Texto $pPen '2. Grave no pendrive:' 28 184 600 26 11 $cTexto 'Bold')
$bPenSalvar = New-Botao $pPen 'Salvar no pendrive' 28 216 600 56 $true

function Get-Pendrives {
    $letras = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=2' | Where-Object Size | ForEach-Object DeviceID)
    # HD ou SSD externo ligado no USB aparece como disco comum
    $letras += @(Get-Disk | Where-Object BusType -eq 'USB' | Get-Partition | Where-Object DriveLetter | ForEach-Object { "$($_.DriveLetter):" })
    foreach ($l in $letras | Sort-Object -Unique) {
        $d = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$l'"
        [pscustomobject]@{ Raiz = "$l\"; Texto = "$l  $($d.VolumeName)  ($(Format-Tamanho $d.FreeSpace) livres)" }
    }
}

[void](New-Texto $pPen '3. Depois de formatar, instale o que salvou:' 28 296 600 26 11 $cTexto 'Bold')
$salvoLista = New-Object Windows.Forms.ComboBox
$salvoLista.SetBounds(28, 328, 600, 30); $salvoLista.DropDownStyle = 'DropDownList'; $pPen.Controls.Add($salvoLista)
$bPenProgramas = New-Botao $pPen 'Instalar os programas' 28 372 295 56
$bPenDrivers = New-Botao $pPen 'Instalar os drivers' 333 372 295 56

# pastas salvas: nos pendrives e a própria pasta, quando o SYSPro é aberto direto do pendrive
function Get-Salvos {
    $p = @()
    if (Test-Path -LiteralPath (Join-Path (Split-Path $Eu -Parent) 'programas.json')) { $p += Split-Path $Eu -Parent }
    foreach ($u in $pen.unidades) { $p += @(Get-ChildItem -LiteralPath $u.Raiz -Directory -Filter 'SYSPro-Recuperacao-*' | Sort-Object LastWriteTime -Descending | ForEach-Object FullName) }
    @($p | Select-Object -Unique)
}

function Start-Instalar($tarefa, $pergunta) {
    if (-not $pen.salvos) { return }
    $pasta = $pen.salvos[$salvoLista.SelectedIndex]
    if ((Show-Aviso "$pergunta`n`nDe: $pasta" 'YesNo') -ne 'Yes') { return }
    $env:SYSPRO_SALVO = $pasta
    Start-Tarefa $tarefa
}
$bPenDrivers.Add_Click({ Start-Instalar 'pendrive_drivers' 'Instalar os drivers salvos? Use só neste mesmo computador.' })
$bPenProgramas.Add_Click({ Start-Instalar 'pendrive_programas' 'Instalar os programas salvos? Precisa de internet e pode demorar.' })
[void](New-Texto $pPen 'Não guarda documentos nem fotos, e não liga o PC se o Windows não abrir.' 28 444 600 26 10 $cSuave)

$bPenFabrica = New-Botao $pPen 'Voltar o PC ao modo fábrica' 28 486 600 44
$bPenFabrica.Add_Click({
    $aviso = "Vou abrir a tela de Recuperação do Windows. Lá, em Restaurar o PC, você escolhe:`n`n- Manter meus arquivos: tira os programas e deixa documentos e fotos.`n- Remover tudo: apaga TUDO. Não volta.`n`nAntes, salve no pendrive e copie seus documentos e fotos para outro disco.`nO SYSPro não apaga nada sozinho. Abrir a tela?"
    if ([Windows.Forms.MessageBox]::Show($aviso, 'SYSPro - modo fábrica', 'YesNo', 'Warning', 'Button2') -eq 'Yes') { Start-Process 'ms-settings:recovery' }
})
$pen = @{ unidades = @(); salvos = @() }
function Update-Pendrives {
    $pen.unidades = @(Get-Pendrives)
    $penLista.Items.Clear()
    foreach ($u in $pen.unidades) { [void]$penLista.Items.Add($u.Texto) }
    if ($pen.unidades) { $penLista.SelectedIndex = 0 } else { [void]$penLista.Items.Add('Nenhum pendrive encontrado'); $penLista.SelectedIndex = 0 }
    $bPenSalvar.Enabled = [bool]$pen.unidades
    $pen.salvos = @(Get-Salvos)
    $salvoLista.Items.Clear()
    foreach ($p in $pen.salvos) { [void]$salvoLista.Items.Add($p) }
    if (-not $pen.salvos) { [void]$salvoLista.Items.Add('Nada salvo ainda') }
    $salvoLista.SelectedIndex = 0
    $bPenProgramas.Enabled = [bool]$pen.salvos; $bPenDrivers.Enabled = [bool]$pen.salvos
}
$bPenProcurar.Add_Click({ Update-Pendrives })
$bPenSalvar.Add_Click({
    if (-not $pen.unidades) { return }
    $env:SYSPRO_PENDRIVE = $pen.unidades[$penLista.SelectedIndex].Raiz
    Start-Tarefa 'pendrive_salvar'
})
# ---- aba Internet
$pNet = $paginas['Internet']
Add-Titulo $pNet 'Internet' 'A sua rede, em um lugar só.'
$netRede = New-Texto $pNet '' 28 94 600 28 13 $cTexto 'Bold'
$netInfo = New-Texto $pNet '' 28 124 600 24 10 $cSuave
$net = @{ roteador = ''; rede = '' }

function Get-RedeAtual {
    $linhas = @(netsh.exe wlan show interfaces)
    $nome = $linhas | ForEach-Object { if ($_ -match '^\s+SSID\s+:\s(.+)$') { $Matches[1].Trim() } } | Select-Object -First 1
    $sinal = $linhas | ForEach-Object { if ($_ -match '^\s+(Sinal|Signal)\s+:\s(.+)$') { $Matches[2].Trim() } } | Select-Object -First 1
    $rota = Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object RouteMetric | Select-Object -First 1
    [pscustomobject]@{ Nome = $nome; Sinal = $sinal; Roteador = $rota.NextHop; Placa = $rota.InterfaceAlias }
}

function Update-Internet {
    Update-Redes
    $r = Get-RedeAtual
    $net.rede = $r.Nome; $net.roteador = $r.Roteador
    $netRede.Text = if ($r.Nome) { "Wi-Fi: $($r.Nome)   (sinal $($r.Sinal))" } elseif ($r.Roteador) { "Conectado por cabo ($($r.Placa))" } else { 'Sem conexão' }
    $netInfo.Text = if ($r.Roteador) { "Endereço do roteador: $($r.Roteador)" } else { 'Não encontrei o roteador.' }
}
$bNetRoteador = New-Botao $pNet 'Mudar o nome e a senha do Wi-Fi (abre o roteador)' 28 156 600 50 $true
$bNetRoteador.Add_Click({
    if (-not $net.roteador) { Show-Aviso 'Não encontrei o roteador. Confira se está conectado.' | Out-Null; return }
    $passos = "O nome e a senha do Wi-Fi ficam no roteador. Vou abrir a página dele.`n`n1. Entre com o usuário e a senha do roteador (costumam estar na etiqueta embaixo dele).`n2. Procure por Wireless, Wi-Fi ou Rede sem fio.`n3. Mude o Nome da rede (SSID) e a Senha, e clique em Salvar.`n`nDepois, todos os aparelhos precisam entrar de novo com a senha nova.`n`nAbrir agora?"
    if ((Show-Aviso $passos 'YesNo') -ne 'Yes') { return }
    $url = "http://$($net.roteador)"
    $chrome = "$env:ProgramFiles\Google\Chrome\Application\chrome.exe"
    if (Test-Path $chrome) { Start-Process $chrome $url } else { Start-Process $url }
})
[void](New-Texto $pNet 'Redes Wi-Fi que este computador guardou:' 28 218 600 26 11 $cTexto 'Bold')
$netLista = New-Object Windows.Forms.ListBox
$netLista.SetBounds(28, 248, 600, 150); $netLista.IntegralHeight = $false; $pNet.Controls.Add($netLista)

function Get-RedesSalvas {
    @(netsh.exe wlan show profiles | ForEach-Object { if ($_ -match '^\s*[^:]*(Profile|Perfil|Perfis)[^:]*:\s(.+)$') { $Matches[2].Trim() } } | Sort-Object -Unique)
}

function Update-Redes {
    $netLista.Items.Clear()
    foreach ($n in Get-RedesSalvas) { [void]$netLista.Items.Add($n) }
}
# a senha só aparece quando você pede; não vai para log, arquivo nem pendrive
function Get-SenhaRede($nome) {
    foreach ($l in netsh.exe wlan show profile name="$nome" key=clear) {
        if ($l -match '^\s*(Conte.+do da Chave|Key Content)\s*:\s(.*)$') { return $Matches[2] }
    }
}
$bNetSenha = New-Botao $pNet 'Ver a senha' 28 408 190 42
$bNetCopiar = New-Botao $pNet 'Copiar a senha' 233 408 190 42
function Get-RedeMarcada { if ($netLista.SelectedItem) { [string]$netLista.SelectedItem } else { Show-Aviso 'Clique em uma rede da lista.' | Out-Null } }
$bNetSenha.Add_Click({
    $n = Get-RedeMarcada; if (-not $n) { return }
    $senha = Get-SenhaRede $n
    Show-Aviso $(if ($senha) { "Rede: $n`nSenha: $senha" } else { "Não há senha guardada para $n." }) | Out-Null
})
$bNetCopiar.Add_Click({
    $n = Get-RedeMarcada; if (-not $n) { return }
    $senha = Get-SenhaRede $n
    if ($senha) { [Windows.Forms.Clipboard]::SetText($senha); Show-Aviso "Senha de $n copiada." | Out-Null }
    else { Show-Aviso "Não há senha guardada para $n." | Out-Null }
})
$bNetEsquecer = New-Botao $pNet 'Esquecer a rede' 438 408 190 42
$bNetEsquecer.Add_Click({
    $n = Get-RedeMarcada; if (-not $n) { return }
    $aviso = "Esquecer a rede $n`?`nPara entrar nela de novo, será preciso digitar a senha."
    if ($n -eq $net.rede) { $aviso = "ATENÇÃO: você está usando esta rede agora e vai ficar sem internet.`n`n$aviso" }
    if ([Windows.Forms.MessageBox]::Show($aviso, 'SYSPro', 'YesNo', 'Warning', 'Button2') -ne 'Yes') { return }
    netsh.exe wlan delete profile name="$n" | Out-Null
    Update-Internet
})
$bNetVelocidade = New-Botao $pNet 'Medir velocidade' 28 462 190 42 $true
$bNetVelocidade.Add_Click({ Start-Tarefa 'velocidade' })
$bNetTestar = New-Botao $pNet 'Testar a internet' 233 462 190 42
$bNetConsertar = New-Botao $pNet 'Consertar a internet' 438 462 190 42
$bNetTestar.Add_Click({ Start-Tarefa 'rede' })
$bNetConsertar.Add_Click({
    if ((Show-Aviso "Consertar a internet?`n`nReinicia as configurações de rede. Se você usa IP fixo, anote-o antes." 'YesNo') -eq 'Yes') { Start-Tarefa 'internet' }
})
$bNetPonto = New-Botao $pNet 'Compartilhar a internet deste computador (ponto de acesso)' 28 516 600 42
$bNetPonto.Add_Click({ Start-Process 'ms-settings:network-mobilehotspot' })
$janela.Add_FormClosed({ if ($estado.disco -and -not $estado.dProc.HasExited) { $estado.dProc.Kill() } })
$janela.Add_FormClosing({
    if ($estado.limpando) { $_.Cancel = $true; Show-Aviso 'Estou limpando. Espere terminar ou clique em Parar limpeza.' | Out-Null }
    elseif ($vigia.Enabled -and (Show-Aviso "Ainda estou fazendo: $($estado.nome).`nFechar mesmo assim? A tarefa continua por trás." 'YesNo') -ne 'Yes') { $_.Cancel = $true }
})

Update-Disco
Show-Pagina 'Início'
# tudo cresce junto com a janela: posições e letras seguem o desenho base de 860 x 580
$desenho = New-Object System.Collections.ArrayList
function Save-Desenho($pai) {
    foreach ($c in $pai.Controls) {
        [void]$desenho.Add(@{ c = $c; r = $c.Bounds; f = $c.Font.Size; e = $c.Font.Style; n = $c.Font.Name })
        Save-Desenho $c
    }
}
Save-Desenho $janela
$g = $janela.CreateGraphics(); $zoom = $g.DpiX / 96; $g.Dispose()
$letras = @{}
function Set-Escala {
    if ($janela.WindowState -eq 'Minimized') { return }
    $fx = $janela.ClientSize.Width / 860; $fy = $janela.ClientSize.Height / 580
    $fl = [math]::Min($fx, $fy) / $zoom * 1.08
    $janela.SuspendLayout()
    foreach ($d in $desenho) {
        $tam = [math]::Round($d.f * $fl, 1)
        $k = "$($d.n)|$tam|$($d.e)"
        if (-not $letras[$k]) { $letras[$k] = New-Object Drawing.Font($d.n, [single]$tam, $d.e) }
        $d.c.Font = $letras[$k]
        $d.c.SetBounds([int]($d.r.X * $fx), [int]($d.r.Y * $fy), [int]($d.r.Width * $fx), [int]($d.r.Height * $fy))
    }
    $janela.ResumeLayout()
    Set-Colunas
    Update-Disco
}
$janela.Add_Resize({ Set-Escala })
$janela.MinimumSize = New-Object Drawing.Size([int](880 * $zoom), [int](640 * $zoom))
$janela.ClientSize = New-Object Drawing.Size([int](860 * $zoom), [int](580 * $zoom))
$janela.WindowState = 'Maximized'
$janela.Add_Shown({ Set-Escala; $janela.Activate() })
[void]$janela.ShowDialog()
