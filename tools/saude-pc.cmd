<# : -------- parte em linha de comandos (cmd): pede administrador e passa o resto ao PowerShell --------
@echo off
set "SAUDE_F=%~f0"
fltmc >nul 2>&1
if %errorlevel% neq 0 (
  if "%~1"=="elevado" ( echo Sem permissoes de administrador. & pause & exit /b )
  echo A pedir permissoes de administrador...
  powershell -NoProfile -Command "Start-Process -FilePath $env:SAUDE_F -ArgumentList 'elevado' -Verb RunAs"
  exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -Command "$f=$env:SAUDE_F; iex ([IO.File]::ReadAllText($f, [Text.Encoding]::UTF8))"
exit /b
#>

# =============================================================================
#  Saude do PC - profleoaf.pt/tools
#  Diagnostico de hardware e software para Windows 10/11.
#
#  So de leitura: nao repara, nao altera definicoes e nao envia dados.
#  Escreve apenas o relatorio HTML em C:\ProgramData\SaudePC.
#  Texto sem acentos de proposito (evita problemas de codificacao).
# =============================================================================
$VersaoScript = '2026.12.22-5'
$Dias = 30     # periodo dos registos de eventos a analisar

Write-Host ''
Write-Host "Saude do PC - versao $VersaoScript"
Write-Host 'So le informacao: nao altera nada no computador.'
Write-Host ''
Write-Host '  Enter = analise rapida'
Write-Host '  C     = analise completa (DISM e SFC a fundo; demora bastante mais)'
$Completo = (Read-Host 'Escolha').Trim() -eq 'C'

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$script:Resultados = New-Object System.Collections.ArrayList
$desde = (Get-Date).AddDays(-$Dias)

function Add-Resultado {
    param([string]$Area, [string]$Teste, [string]$Estado, [string]$Detalhe)
    [void]$script:Resultados.Add([pscustomobject]@{
        Area = $Area; Teste = $Teste; Estado = $Estado; Detalhe = $Detalhe
    })
    $cor = switch ($Estado) { 'OK' {'Green'} 'AVISO' {'Yellow'} 'FALHA' {'Red'} 'N/D' {'DarkGray'} default {'Cyan'} }
    Write-Host ('[{0,-5}] ' -f $Estado) -ForegroundColor $cor -NoNewline
    Write-Host ('{0}: {1}' -f $Teste, $Detalhe)
}

# Cada verificacao corre isolada: se uma falhar, fica N/D e as outras continuam.
function Test-Item2 {
    param([string]$Area, [string]$Teste, [scriptblock]$Codigo)
    try { & $Codigo }
    catch { Add-Resultado $Area $Teste 'N/D' ('Nao foi possivel verificar: ' + $_.Exception.Message) }
}

# Devolve sempre uma lista; "sem eventos" nao e erro, mas falta de acesso e.
function Get-Eventos {
    param([hashtable]$Filtro)
    try { return @(Get-WinEvent -FilterHashtable $Filtro -ErrorAction Stop) }
    catch {
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*' -or
            $_.FullyQualifiedErrorId -like 'NoMatchingProvidersFound*') { return @() }
        throw
    }
}

$admin = $false
try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $admin = (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch { }

Write-Host ''
Write-Host '=== Diagnostico de saude do PC ===' -ForegroundColor White
if (-not $admin) {
    Write-Host 'Sem permissoes de administrador: varios testes vao aparecer como N/D.' -ForegroundColor Yellow
}
Write-Host ''

# ---------------------------------------------------------------- Sistema
Test-Item2 'Sistema' 'Equipamento' {
    $cs = Get-CimInstance Win32_ComputerSystem
    $bios = Get-CimInstance Win32_BIOS
    Add-Resultado 'Sistema' 'Equipamento' 'INFO' ('{0} {1} | N/S {2}' -f $cs.Manufacturer, $cs.Model, $bios.SerialNumber)
}

# BIOS: idade e atualizacoes de firmware oferecidas pelo Windows Update (qualquer marca). So informa.
Test-Item2 'Sistema' 'BIOS' {
    $bios = Get-CimInstance Win32_BIOS
    $marca = "$((Get-CimInstance Win32_ComputerSystem).Manufacturer)"
    $txt = "versao $($bios.SMBIOSBIOSVersion)"
    $anos = $null
    if ($bios.ReleaseDate) {
        $anos = ((Get-Date) - $bios.ReleaseDate).TotalDays / 365.25
        $txt += ', de {0:yyyy-MM-dd} (cerca de {1:N0} anos)' -f $bios.ReleaseDate, $anos
    }
    $fw = $null
    try {
        $b = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
        $b.ServerSelection = 2
        $fw = @($b.Search("IsInstalled=0 and IsHidden=0 and Type='Driver'").Updates | Where-Object { "$($_.DriverClass)" -eq 'Firmware' -or $_.Title -match 'firmware|\bBIOS\b' } | ForEach-Object { $_.Title })
    } catch { $fw = $null }
    $onde = if ($marca -match '^(HP|Hewlett)') { 'support.hp.com ou HP Support Assistant' } else { "site do fabricante ($marca)" }
    $como = "Ve a versao mais recente em $onde e atualiza sempre com o carregador ligado, sem interromper"
    if ($null -ne $fw -and $fw.Count -gt 0) {
        Add-Resultado 'Sistema' 'BIOS' 'AVISO' "$txt. Firmware disponivel no Windows Update: $($fw -join '; '). $como"
    } elseif ($null -ne $anos -and $anos -ge 3) {
        $wu = if ($null -eq $fw) { 'Nao foi possivel consultar o Windows Update' } else { 'O Windows Update nao oferece uma mais recente, mas o fabricante pode ter' }
        Add-Resultado 'Sistema' 'BIOS' 'AVISO' "$txt. BIOS antiga. $wu. $como"
    } else {
        $wu = if ($null -eq $fw) { ' (Windows Update nao consultado)' } else { '; nada mais recente no Windows Update' }
        Add-Resultado 'Sistema' 'BIOS' $(if ($null -eq $anos) { 'INFO' } else { 'OK' }) ($txt + $wu)
    }
}

# Relogio: compara com a hora da Internet e procura acertos grandes no registo.
# Motivo 1 = acertado por um programa ou servico (ex.: Internet). O motivo 2 (acordar da suspensao) e normal.
$script:AcertoRelogio = $null
Test-Item2 'Sistema' 'Relogio' {
    $desvio = $null
    try {
        $antes = [datetime]::UtcNow
        $resp = Invoke-WebRequest 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 10
        $hora = [datetimeoffset]::Parse("$(@($resp.Headers['Date'])[0])", [Globalization.CultureInfo]::InvariantCulture).UtcDateTime
        $desvio = ($antes - $hora).TotalMinutes
    } catch { }
    $acertos = @(foreach ($ev in @(Get-Eventos @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-General'; Id = 1 })) {
        $c = @{}
        foreach ($d in @(([xml]$ev.ToXml()).Event.EventData.Data)) { $c[$d.Name] = $d.'#text' }
        if ("$($c.Reason)" -ne '1' -or -not $c.NewTime -or -not $c.OldTime) { continue }
        $novo = [datetimeoffset]::Parse($c.NewTime, [Globalization.CultureInfo]::InvariantCulture)
        $velho = [datetimeoffset]::Parse($c.OldTime, [Globalization.CultureInfo]::InvariantCulture)
        if ([math]::Abs(($novo - $velho).TotalMinutes) -ge 10) { [pscustomobject]@{ Novo = $novo.LocalDateTime; Dif = $novo - $velho } }
    }) | Where-Object { $_.Novo -ge $desde } | Sort-Object Novo -Descending
    $acertos = @($acertos)
    $conselho = 'Se voltar a acontecer depois de desligar o PC, suspeita da pilha da BIOS'
    if ($null -ne $desvio -and [math]::Abs($desvio) -ge 5) {
        Add-Resultado 'Sistema' 'Relogio' 'AVISO' ('Errado agora, cerca de {0:N0} minutos {1}. Acerta-o em Definicoes > Hora e idioma. {2}' -f [math]::Abs($desvio), $(if ($desvio -gt 0) { 'adiantado' } else { 'atrasado' }), $conselho)
    } elseif ($acertos.Count -gt 0) {
        $a = $acertos[0]; $t = $a.Dif.Duration()
        $quanto = if ($t.TotalDays -ge 1) { '{0:N0} dia(s)' -f $t.TotalDays } elseif ($t.TotalHours -ge 1) { '{0:N0} hora(s)' -f $t.TotalHours } else { '{0:N0} minutos' -f $t.TotalMinutes }
        Add-Resultado 'Sistema' 'Relogio' 'AVISO' ('Estava {0} cerca de {1} e foi acertado em {2:yyyy-MM-dd HH:mm} ({3} acerto(s) grande(s) em {4} dias). {5}' -f $(if ($a.Dif.Ticks -gt 0) { 'atrasado' } else { 'adiantado' }), $quanto, $a.Novo, $acertos.Count, $Dias, $conselho)
    } elseif ($null -eq $desvio) { Add-Resultado 'Sistema' 'Relogio' 'N/D' 'Sem acertos grandes no registo, mas nao foi possivel comparar com a hora da Internet' }
    else { Add-Resultado 'Sistema' 'Relogio' 'OK' 'Certo com a hora da Internet e sem acertos grandes recentes' }
    if ($acertos.Count -gt 0) {
        $script:AcertoRelogio = $acertos[0]
        # Eventos gravados com a data atrasada ficariam fora do periodo analisado
        $maior = @($acertos | Where-Object { $_.Dif.Ticks -gt 0 } | Sort-Object Dif -Descending)
        if ($maior.Count -gt 0) { $script:desde = $desde - $maior[0].Dif }
    }
}

Test-Item2 'Sistema' 'Windows' {
    $os = Get-CimInstance Win32_OperatingSystem
    $build = [int]$os.BuildNumber
    $txt = '{0}, build {1}, instalado em {2:yyyy-MM-dd}' -f $os.Caption, $build, $os.InstallDate
    if ($os.ProductType -eq 1 -and $build -lt 22000) {
        Add-Resultado 'Sistema' 'Windows' 'AVISO' ($txt + '. O suporte normal do Windows 10 terminou em 2025-10-14; confirma se ha ESU ou passa para o Windows 11.')
    } else { Add-Resultado 'Sistema' 'Windows' 'OK' $txt }
    $up = (Get-Date) - $os.LastBootUpTime
    Add-Resultado 'Sistema' 'Tempo ligado' 'INFO' (('{0} dias e {1} horas' -f [int][math]::Floor($up.TotalDays), $up.Hours) + $(if ($script:AcertoRelogio -and $script:AcertoRelogio.Novo -ge $os.LastBootUpTime) { ' (valor errado: o relogio foi acertado depois de ligar)' }))
}

Test-Item2 'Sistema' 'Ativacao' {
    $lic = @(Get-CimInstance SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL")
    if (@($lic | Where-Object { $_.LicenseStatus -eq 1 }).Count -gt 0) { Add-Resultado 'Sistema' 'Ativacao' 'OK' 'Windows ativado' }
    else { Add-Resultado 'Sistema' 'Ativacao' 'AVISO' 'Windows nao esta ativado' }
}

# ---------------------------------------------------------------- Hardware
Test-Item2 'Hardware' 'Processador' {
    foreach ($c in @(Get-CimInstance Win32_Processor)) {
        Add-Resultado 'Hardware' 'Processador' 'INFO' ('{0} | {1} nucleos / {2} threads | carga {3}%' -f $c.Name.Trim(), $c.NumberOfCores, $c.NumberOfLogicalProcessors, $c.LoadPercentage)
    }
}

Test-Item2 'Hardware' 'Memoria RAM' {
    $os = Get-CimInstance Win32_OperatingSystem
    $mods = @(Get-CimInstance Win32_PhysicalMemory)
    $total = [math]::Round(($mods | Measure-Object Capacity -Sum).Sum / 1GB, 1)
    $uso = [math]::Round(100 * (1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize))
    $estado = if ($uso -ge 90) { 'AVISO' } else { 'OK' }
    Add-Resultado 'Hardware' 'Memoria RAM' $estado ('{0} GB em {1} modulo(s), {2}% em uso (isto nao testa defeitos; para isso usa mdsched.exe)' -f $total, $mods.Count, $uso)
}

Test-Item2 'Hardware' 'Discos' {
    foreach ($d in @(Get-PhysicalDisk)) {
        $nome = 'Disco ' + $d.FriendlyName
        $estado = switch ("$($d.HealthStatus)") { 'Healthy' {'OK'} 'Warning' {'AVISO'} 'Unhealthy' {'FALHA'} default {'N/D'} }
        Add-Resultado 'Hardware' $nome $estado ('{0}, {1} GB, estado {2}' -f $d.MediaType, [math]::Round($d.Size / 1GB), $d.HealthStatus)
        try {
            $r = $d | Get-StorageReliabilityCounter
            $p = @(); $e = 'OK'; $lidos = 0
            if ($null -ne $r.Wear) {
                $p += "desgaste $($r.Wear)%"; $lidos++
                if ($r.Wear -ge 90) { $e = 'FALHA' } elseif ($r.Wear -ge 70) { $e = 'AVISO' }
            }
            if ($r.Temperature -gt 0) {
                $p += "temperatura $($r.Temperature) C"; $lidos++
                if ($r.Temperature -ge 65 -and $e -eq 'OK') { $e = 'AVISO' }
            }
            if ($null -ne $r.PowerOnHours) { $p += "$($r.PowerOnHours) horas ligado"; $lidos++ }
            foreach ($campo in 'ReadErrorsUncorrected', 'WriteErrorsUncorrected') {
                if ($null -ne $r.$campo) {
                    $p += "$campo=$($r.$campo)"; $lidos++
                    if ($r.$campo -gt 0) { $e = 'FALHA' }
                }
            }
            if ($lidos -gt 0) { Add-Resultado 'Hardware' "$nome (contadores)" $e ($p -join ', ') }
            else { Add-Resultado 'Hardware' "$nome (contadores)" 'N/D' 'O disco nao disponibiliza contadores' }
        } catch { Add-Resultado 'Hardware' "$nome (contadores)" 'N/D' 'Sem acesso aos contadores (precisa de administrador)' }
    }
}

Test-Item2 'Hardware' 'Previsao de falha SMART' {
    $s = @()
    try { $s = @(Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_FailurePredictStatus) }
    catch { if ("$($_.Exception.NativeErrorCode)" -ne 'NotSupported' -and $_.Exception.Message -notmatch 'not supported') { throw } }
    if ($s.Count -eq 0) { Add-Resultado 'Hardware' 'Previsao de falha SMART' 'INFO' 'Este disco nao suporta esta consulta (normal em SSD NVMe). Guia-te pelo estado e pelo desgaste do disco' }
    elseif (@($s | Where-Object { $_.PredictFailure }).Count -gt 0) { Add-Resultado 'Hardware' 'Previsao de falha SMART' 'FALHA' 'O disco preve falha: copia os dados e substitui-o' }
    else { Add-Resultado 'Hardware' 'Previsao de falha SMART' 'OK' 'Sem previsao de falha' }
}

Test-Item2 'Hardware' 'Espaco livre' {
    foreach ($v in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3')) {
        if (-not $v.Size) { continue }
        $pct = [math]::Round(100 * $v.FreeSpace / $v.Size)
        $gb = [math]::Round($v.FreeSpace / 1GB, 1)
        $e = if ($pct -lt 5) { 'FALHA' } elseif ($pct -lt 15) { 'AVISO' } else { 'OK' }
        Add-Resultado 'Hardware' "Espaco livre $($v.DeviceID)" $e "$gb GB livres ($pct%)"
    }
}

Test-Item2 'Hardware' 'Bateria' {
    if (@(Get-CimInstance Win32_Battery).Count -eq 0) { Add-Resultado 'Hardware' 'Bateria' 'INFO' 'Nenhuma bateria detetada'; return }
    $xmlPath = Join-Path $env:TEMP ('bateria-{0}.xml' -f [guid]::NewGuid())
    try {
        & powercfg.exe /batteryreport /xml /output $xmlPath | Out-Null
        $x = New-Object System.Xml.XmlDocument
        $x.Load($xmlPath)
        foreach ($b in @($x.GetElementsByTagName('Battery'))) {
            $orig = [double]$b.DesignCapacity; $atual = [double]$b.FullChargeCapacity
            if ($orig -le 0) { Add-Resultado 'Hardware' 'Bateria' 'N/D' 'Capacidade original desconhecida'; continue }
            $pct = [math]::Round(100 * $atual / $orig)
            $e = if ($pct -lt 40) { 'FALHA' } elseif ($pct -lt 70) { 'AVISO' } else { 'OK' }
            Add-Resultado 'Hardware' 'Bateria' $e ('{0}% da capacidade original ({1} de {2} mWh), ciclos: {3}' -f $pct, $atual, $orig, $b.CycleCount)
        }
    } finally { Remove-Item $xmlPath -ErrorAction SilentlyContinue }
}

Test-Item2 'Hardware' 'Dispositivos e controladores' {
    # 22 = desativado pelo utilizador; 45 = nao ligado
    $m = @(Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0' | Where-Object { $_.ConfigManagerErrorCode -notin 22, 45 })
    if ($m.Count -eq 0) { Add-Resultado 'Hardware' 'Dispositivos e controladores' 'OK' 'Nenhum dispositivo com erro' }
    foreach ($d in $m) {
        $n = if ($d.Name) { $d.Name } else { $d.DeviceID }
        Add-Resultado 'Hardware' 'Dispositivo com erro' 'AVISO' "$n (codigo $($d.ConfigManagerErrorCode))"
    }
}

# ---------------------------------------------------------------- Estabilidade
$verEventos = @(
    @{ T = 'Encerramentos inesperados'; F = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41 }; E = 'AVISO'; D = 'inclui desligar a forca no botao' }
    @{ T = 'Ecras azuis'; F = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001 }; E = 'FALHA'; D = 've C:\Windows\Minidump' }
    @{ T = 'Erros de hardware (WHEA)'; F = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; Level = 1, 2, 3 }; E = 'FALHA'; D = 'CPU, RAM ou PCIe' }
    @{ T = 'Erros de disco'; F = @{ LogName = 'System'; ProviderName = 'disk'; Level = 1, 2, 3 }; E = 'FALHA'; D = 'pode incluir pens USB' }
    @{ T = 'Erros do sistema de ficheiros'; F = @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Ntfs'; Level = 1, 2 }; E = 'AVISO'; D = 'corre chkdsk C: /scan' }
)
foreach ($v in $verEventos) {
    Test-Item2 'Estabilidade' $v.T {
        $f = $v.F.Clone(); $f['StartTime'] = $desde
        $ev = @(Get-Eventos $f)
        if ($ev.Count -eq 0) { Add-Resultado 'Estabilidade' $v.T 'OK' "Nenhum nos ultimos $Dias dias" }
        else { Add-Resultado 'Estabilidade' $v.T $v.E ('{0} nos ultimos {1} dias, o mais recente em {2:yyyy-MM-dd HH:mm} ({3})' -f $ev.Count, $Dias, $ev[0].TimeCreated, $v.D) }
    }
}

Test-Item2 'Estabilidade' 'Aplicacoes que falharam' {
    $ev = @(Get-Eventos @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = $desde })
    if ($ev.Count -eq 0) { Add-Resultado 'Estabilidade' 'Aplicacoes que falharam' 'OK' "Nenhuma nos ultimos $Dias dias" }
    else {
        $top = @($ev | Group-Object { $_.Properties[0].Value } | Sort-Object Count -Descending | Select-Object -First 5 | ForEach-Object { "$($_.Name) x$($_.Count)" }) -join ', '
        $e = if ($ev.Count -ge 10) { 'AVISO' } else { 'INFO' }
        Add-Resultado 'Estabilidade' 'Aplicacoes que falharam' $e "$($ev.Count) falhas: $top"
    }
}

# ---------------------------------------------------------------- Atualizacoes e ficheiros de sistema
Test-Item2 'Software' 'Historico do Windows Update' {
    $s = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
    $n = $s.GetTotalHistoryCount()
    if ($n -eq 0) { Add-Resultado 'Software' 'Historico do Windows Update' 'INFO' 'Ainda sem historico'; return }
    $h = @($s.QueryHistory(0, [math]::Min($n, 200)) | Where-Object { $_.Date -ge $desde.ToUniversalTime() -and $_.Operation -eq 1 })
    $boas = @($h | Where-Object { $_.ResultCode -in 2, 3 } | ForEach-Object { $_.Title })
    # So conta como falha o que nao chegou a ser instalado depois
    $mas = @($h | Where-Object { $_.ResultCode -in 4, 5 -and $_.Title -notin $boas } | Group-Object Title)
    if ($mas.Count -eq 0) { Add-Resultado 'Software' 'Historico do Windows Update' 'OK' "Sem falhas por resolver em $($h.Count) instalacoes" }
    foreach ($g in $mas) {
        Add-Resultado 'Software' 'Atualizacao falhada' 'AVISO' ('{0} | {1} tentativa(s) | erro 0x{2:X8}' -f $g.Name, $g.Count, $g.Group[0].HResult)
    }
}

Test-Item2 'Software' 'Atualizacoes pendentes' {
    $s = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
    $u = @($s.Search('IsInstalled=0 and IsHidden=0').Updates)
    if ($u.Count -eq 0) { Add-Resultado 'Software' 'Atualizacoes pendentes' 'OK' 'Nenhuma' }
    else { Add-Resultado 'Software' 'Atualizacoes pendentes' 'AVISO' ("$($u.Count): " + (@($u | Select-Object -First 8 | ForEach-Object { $_.Title }) -join '; ')) }
}

Test-Item2 'Software' 'Reinicio pendente' {
    $k = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion'
    $p = (Test-Path "$k\Component Based Servicing\RebootPending") -or (Test-Path "$k\WindowsUpdate\Auto Update\RebootRequired")
    if ($p) { Add-Resultado 'Software' 'Reinicio pendente' 'AVISO' 'Reinicia para concluir atualizacoes' }
    else { Add-Resultado 'Software' 'Reinicio pendente' 'OK' 'Nao' }
}

Test-Item2 'Software' 'Imagem do Windows (DISM)' {
    if ($Completo) {
        Write-Host '... DISM ScanHealth em curso, pode demorar' -ForegroundColor DarkGray
        $r = Repair-WindowsImage -Online -ScanHealth
    } else { $r = Repair-WindowsImage -Online -CheckHealth }
    if ("$($r.ImageHealthState)" -eq 'Healthy') {
        $t = if ($Completo) { 'Sem corrupcao' } else { 'Sem corrupcao assinalada (verificacao rapida; a analise completa (C) verifica a fundo)' }
        Add-Resultado 'Software' 'Imagem do Windows (DISM)' 'OK' $t
    } else { Add-Resultado 'Software' 'Imagem do Windows (DISM)' 'FALHA' "Estado $($r.ImageHealthState). Corre: DISM /Online /Cleanup-Image /RestoreHealth" }
}

if ($Completo) {
    Test-Item2 'Software' 'Ficheiros de sistema (SFC)' {
        if (-not $admin) { throw 'precisa de administrador' }
        Write-Host '... SFC verifyonly em curso, pode demorar' -ForegroundColor DarkGray
        $ini = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        & "$env:windir\System32\sfc.exe" /verifyonly | Out-Null
        # A saida do SFC vem traduzida, por isso le-se o registo CBS
        $sr = @(Select-String -Path "$env:windir\Logs\CBS\CBS.log" -Pattern '[SR]' -SimpleMatch | ForEach-Object { $_.Line } |
            Where-Object { $_.Length -ge 19 -and [string]::CompareOrdinal($_.Substring(0, 19), $ini) -ge 0 })
        $mau = @($sr | Where-Object { $_ -match 'Cannot (repair|verify)' })
        if ($sr.Count -eq 0) { Add-Resultado 'Software' 'Ficheiros de sistema (SFC)' 'N/D' 'Sem resultado no CBS.log; corre sfc /verifyonly a mao' }
        elseif ($mau.Count -gt 0) { Add-Resultado 'Software' 'Ficheiros de sistema (SFC)' 'FALHA' "$($mau.Count) registo(s) de problemas. Corre: sfc /scannow" }
        else { Add-Resultado 'Software' 'Ficheiros de sistema (SFC)' 'OK' 'Sem violacoes de integridade' }
    }
}

Test-Item2 'Software' 'Programas no arranque' {
    $a = @(Get-CimInstance Win32_StartupCommand | ForEach-Object { $_.Name } | Sort-Object -Unique)
    Add-Resultado 'Software' 'Programas no arranque' 'INFO' ("$($a.Count): " + ($a -join ', '))
}

# ---------------------------------------------------------------- Seguranca
Test-Item2 'Seguranca' 'Antivirus' {
    $m = Get-MpComputerStatus
    if ($m.AntivirusEnabled -and $m.RealTimeProtectionEnabled) {
        $e = if ($m.AntivirusSignatureAge -gt 7) { 'AVISO' } else { 'OK' }
        Add-Resultado 'Seguranca' 'Antivirus' $e "Defender ativo, assinaturas com $($m.AntivirusSignatureAge) dia(s)"
    } else {
        $o = @(Get-CimInstance -Namespace root\SecurityCenter2 -ClassName AntiVirusProduct | Where-Object { $_.displayName -notmatch 'Defender' } | ForEach-Object { $_.displayName })
        if ($o.Count -gt 0) { Add-Resultado 'Seguranca' 'Antivirus' 'INFO' ('Defender inativo; registado: ' + ($o -join ', ')) }
        else { Add-Resultado 'Seguranca' 'Antivirus' 'FALHA' 'Protecao em tempo real desligada' }
    }
}

Test-Item2 'Seguranca' 'Firewall' {
    $off = @(Get-NetFirewallProfile -PolicyStore ActiveStore | Where-Object { "$($_.Enabled)" -ne 'True' } | ForEach-Object { $_.Name })
    if ($off.Count -eq 0) { Add-Resultado 'Seguranca' 'Firewall' 'OK' 'Ativa em todos os perfis' }
    else { Add-Resultado 'Seguranca' 'Firewall' 'AVISO' ('Desligada em: ' + ($off -join ', ')) }
}

Test-Item2 'Seguranca' 'Secure Boot' {
    if (Confirm-SecureBootUEFI) { Add-Resultado 'Seguranca' 'Secure Boot' 'OK' 'Ativo' }
    else { Add-Resultado 'Seguranca' 'Secure Boot' 'AVISO' 'Desativado' }
}

Test-Item2 'Seguranca' 'TPM' {
    $t = Get-Tpm
    if ($t.TpmPresent -and $t.TpmReady) { Add-Resultado 'Seguranca' 'TPM' 'OK' 'Presente e pronto' }
    else { Add-Resultado 'Seguranca' 'TPM' 'AVISO' "Presente: $($t.TpmPresent), pronto: $($t.TpmReady)" }
}

Test-Item2 'Seguranca' 'Virtualizacao' {
    # Com um hipervisor ativo o processador deixa de indicar o estado, mas isso prova que esta ligada
    $c = @(Get-CimInstance Win32_Processor)[0]
    if ((Get-CimInstance Win32_ComputerSystem).HypervisorPresent -or $c.VirtualizationFirmwareEnabled) { Add-Resultado 'Seguranca' 'Virtualizacao' 'OK' 'Ligada na BIOS' }
    elseif ($c.VMMonitorModeExtensions) { Add-Resultado 'Seguranca' 'Virtualizacao' 'AVISO' 'Desligada na BIOS (Virtualization Technology). Sem ela a Integridade da memoria nao pode ser ligada' }
    else { Add-Resultado 'Seguranca' 'Virtualizacao' 'INFO' 'O processador nao indica suporte' }
}

Test-Item2 'Seguranca' 'Integridade da memoria' {
    $g = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard
    if (2 -in @($g.SecurityServicesRunning)) { Add-Resultado 'Seguranca' 'Integridade da memoria' 'OK' 'Ativa' }
    else { Add-Resultado 'Seguranca' 'Integridade da memoria' 'INFO' 'Desligada (opcional). Liga-se em Seguranca do Windows > Seguranca do dispositivo > Isolamento do nucleo' }
}

Test-Item2 'Seguranca' 'BitLocker' {
    $b = Get-BitLockerVolume -MountPoint $env:SystemDrive
    Add-Resultado 'Seguranca' 'BitLocker' 'INFO' "$($env:SystemDrive) protecao $($b.ProtectionStatus), $($b.VolumeStatus)"
}

# ---------------------------------------------------------------- Compatibilidade com o Windows 11
# Requisitos: microsoft.com/windows/windows-11-specifications
# Processador: mesmos criterios de familia/modelo do HardwareReadiness.ps1 da Microsoft.
$script:W11Falta = @(); $script:W11Duvida = @()
function Add-W11 {
    param([string]$Requisito, $Cumpre, [string]$Detalhe)   # $Cumpre: $true, $false ou $null (nao verificado)
    $e = if ($null -eq $Cumpre) { 'N/D' } elseif ($Cumpre) { 'OK' } else { 'AVISO' }
    if ($e -eq 'N/D') { $script:W11Duvida += $Requisito }
    if ($e -eq 'AVISO') { $script:W11Falta += $Requisito }
    Add-Resultado 'Windows 11' "Win11: $Requisito" $e $Detalhe
}
function Test-W11 {
    param([string]$Requisito, [scriptblock]$Codigo)
    try { & $Codigo } catch { Add-W11 $Requisito $null ('Nao foi possivel verificar: ' + $_.Exception.Message) }
}

Test-W11 'processador' {
    $c = @(Get-CimInstance Win32_Processor)[0]
    $nome = "$($c.Name)".Trim()
    $nucleos = (@(Get-CimInstance Win32_Processor) | Measure-Object NumberOfCores -Sum).Sum
    if ($c.AddressWidth -ne 64 -and $c.DataWidth -ne 64) { Add-W11 'processador' $false "$nome nao e de 64 bits"; return }
    if ($nucleos -lt 2 -or $c.MaxClockSpeed -lt 1000) { Add-W11 'processador' $false "$nome tem menos de 2 nucleos ou de 1 GHz"; return }
    if ("$($c.Caption)" -notmatch 'Family (\d+) Model (\d+) Stepping (\d+)') { Add-W11 'processador' $null "${nome}: confirma na lista da Microsoft"; return }
    $fam = [int]$Matches[1]; $mod = [int]$Matches[2]; $step = [int]$Matches[3]
    $ok = $null
    if ($c.Manufacturer -eq 'GenuineIntel') {
        $ok = -not ($fam -lt 6 -or ($fam -eq 6 -and $mod -le 95 -and $mod -ne 85))
        if ($fam -eq 6 -and $mod -in 142, 158 -and $step -eq 9) {
            $pf = (Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0').'Platform Specific Field 1'
            $ok = ($mod -eq 142 -and $pf -eq 16) -or ($mod -eq 158 -and $pf -eq 8)
            # O i7-7820HQ so e suportado em alguns equipamentos
            if (-not $ok -and $nome -match '7820HQ') { $ok = $null }
        }
    } elseif ($c.Manufacturer -eq 'AuthenticAMD') {
        $ok = -not ($fam -lt 23 -or ($fam -eq 23 -and $mod -in 1, 17))
    }
    $t = if ($null -eq $ok) { 'confirma na lista da Microsoft' } elseif ($ok) { 'geracao suportada' } else { 'geracao nao suportada; nao se resolve com definicoes' }
    Add-W11 'processador' $ok "$nome (familia $fam, modelo $mod, stepping $step): $t"
}

Test-W11 'memoria' {
    $gb = [math]::Round((@(Get-CimInstance Win32_PhysicalMemory) | Measure-Object Capacity -Sum).Sum / 1GB, 1)
    if ($gb -le 0) { Add-W11 'memoria' $null 'Quantidade de RAM desconhecida' }
    else { Add-W11 'memoria' ($gb -ge 4) "$gb GB (minimo 4 GB)" }
}

Test-W11 'armazenamento' {
    $d = Get-Partition -DriveLetter $env:SystemDrive.Substring(0, 1) | Get-Disk
    $gb = [math]::Round($d.Size / 1e9)
    Add-W11 'armazenamento' ($gb -ge 64) "disco do Windows com $gb GB (minimo 64 GB)"
}

Test-W11 'UEFI e Secure Boot' {
    try {
        $on = Confirm-SecureBootUEFI
        $t = if ($on) { 'UEFI com Secure Boot ativo' } else { 'UEFI com suporte; Secure Boot desligado, podes ativa-lo na BIOS' }
        Add-W11 'UEFI e Secure Boot' $true $t
    } catch [System.PlatformNotSupportedException] {
        Add-W11 'UEFI e Secure Boot' $false 'Arranque em modo Legacy/BIOS ou sem Secure Boot. Se a BIOS tiver UEFI, pode resolver-se (converter o disco com mbr2gpt antes de mudar)'
    }
}

Test-W11 'TPM 2.0' {
    $t = @(Get-CimInstance -Namespace root\cimv2\Security\MicrosoftTpm -ClassName Win32_Tpm)
    if ($t.Count -eq 0) { Add-W11 'TPM 2.0' $false 'TPM nao detetado; ve se esta desligado na BIOS (Intel PTT ou AMD fTPM)'; return }
    $v = "$($t[0].SpecVersion)".Split(',')[0].Trim()
    if ($v -notmatch '^\d+\.\d+$') { Add-W11 'TPM 2.0' $null 'Versao do TPM desconhecida'; return }
    $ok = [version]$v -ge [version]'2.0'
    Add-W11 'TPM 2.0' $ok "TPM versao $v"
}

Test-Item2 'Windows 11' 'Suporta o Windows 11?' {
    $nota = 'Graficos (DirectX 12/WDDM 2.0) e ecra nao sao testados; confirma com a app Verificacao do Estado de Funcionamento do PC.'
    $ja = if ([int](Get-CimInstance Win32_OperatingSystem).BuildNumber -ge 22000) { 'Ja tem o Windows 11 instalado. ' } else { '' }
    if ($script:W11Falta.Count -gt 0) {
        Add-Resultado 'Windows 11' 'Suporta o Windows 11?' 'AVISO' ($ja + 'NAO, tal como esta. Falta: ' + ($script:W11Falta -join ', '))
    } elseif ($script:W11Duvida.Count -gt 0) {
        Add-Resultado 'Windows 11' 'Suporta o Windows 11?' 'N/D' ($ja + 'INCONCLUSIVO. Por verificar: ' + ($script:W11Duvida -join ', '))
    } else { Add-Resultado 'Windows 11' 'Suporta o Windows 11?' 'OK' ($ja + "SIM, cumpre os requisitos verificados. $nota") }
}

# ---------------------------------------------------------------- Rede
Test-Item2 'Rede' 'Adaptadores ativos' {
    $a = @(Get-NetAdapter -Physical | Where-Object { $_.Status -eq 'Up' })
    if ($a.Count -eq 0) { Add-Resultado 'Rede' 'Adaptadores ativos' 'AVISO' 'Nenhum ligado' }
    foreach ($n in $a) { Add-Resultado 'Rede' 'Adaptador ativo' 'OK' "$($n.InterfaceDescription), $($n.LinkSpeed)" }
}

Test-Item2 'Rede' 'Internet' {
    $r = Invoke-WebRequest 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 10
    if ("$($r.Content)" -match 'Microsoft Connect Test') { Add-Resultado 'Rede' 'Internet' 'OK' 'Ligacao e DNS a funcionar' }
    else { Add-Resultado 'Rede' 'Internet' 'AVISO' 'Resposta inesperada (portal de autenticacao ou proxy?)' }
}

# ---------------------------------------------------------------- Relatorio
function ConvertTo-Html2 { param([string]$t) $t.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;') }

$nF = @($script:Resultados | Where-Object { $_.Estado -eq 'FALHA' }).Count
$nA = @($script:Resultados | Where-Object { $_.Estado -eq 'AVISO' }).Count
$nN = @($script:Resultados | Where-Object { $_.Estado -eq 'N/D' }).Count
$nO = @($script:Resultados | Where-Object { $_.Estado -eq 'OK' }).Count
$resumo = "$nF falha(s), $nA aviso(s), $nO OK, $nN nao verificado(s)"

$sb = New-Object System.Text.StringBuilder
[void]$sb.Append('<!DOCTYPE html><html lang="pt-PT"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Saude do PC</title><style>body{font:15px/1.5 "Segoe UI",sans-serif;max-width:960px;margin:32px auto;padding:0 16px;color:#1d2430}table{width:100%;border-collapse:collapse;margin-bottom:24px}td{padding:8px;border-bottom:1px solid #dde2e8;vertical-align:top;overflow-wrap:anywhere}td:first-child{width:72px;font-weight:600}td:nth-child(2){width:260px}.OK{color:#19703a}.AVISO{color:#8a5a00}.FALHA{color:#b3201b}.INFO{color:#1f5f99}.ND{color:#68717d}</style></head><body>')
[void]$sb.Append("<h1>Saude do PC: $(ConvertTo-Html2 $env:COMPUTERNAME)</h1><p>$(Get-Date -Format 'yyyy-MM-dd HH:mm') | Administrador: $(if ($admin) {'sim'} else {'nao'}) | Versao: $VersaoScript | Completo: $(if ($Completo) {'sim'} else {'nao'})</p><p><strong>$resumo</strong></p>")
$ordem = @{ 'FALHA' = 0; 'AVISO' = 1; 'N/D' = 2; 'OK' = 3; 'INFO' = 4 }
foreach ($area in 'Sistema', 'Windows 11', 'Hardware', 'Estabilidade', 'Software', 'Seguranca', 'Rede') {
    [void]$sb.Append("<h2>$area</h2><table>")
    foreach ($r in @($script:Resultados | Where-Object { $_.Area -eq $area } | Sort-Object { $ordem[$_.Estado] })) {
        [void]$sb.Append("<tr><td class=`"$($r.Estado.Replace('/', ''))`">$($r.Estado)</td><td>$(ConvertTo-Html2 $r.Teste)</td><td>$(ConvertTo-Html2 $r.Detalhe)</td></tr>")
    }
    [void]$sb.Append('</table>')
}
[void]$sb.Append('</body></html>')

Write-Host ''
Write-Host "Resumo: $resumo" -ForegroundColor White
try {
    $Pasta = Join-Path $env:ProgramData 'SaudePC'
    [void](New-Item -ItemType Directory -Path $Pasta -Force)
    $ficheiro = Join-Path $Pasta ('saude-pc_{0}_{1}.html' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    [IO.File]::WriteAllText($ficheiro, $sb.ToString(), (New-Object Text.UTF8Encoding $false))
    Write-Host "Relatorio: $ficheiro"
    Invoke-Item $ficheiro
} catch { Write-Host ('Nao foi possivel guardar ou abrir o relatorio: ' + $_.Exception.Message) -ForegroundColor Red }

# ---------------------------------------------------------------- Resumo para partilhar
# Sem nome do PC nem numero de serie. So vai para a area de transferencia; nada e enviado.
try {
    $linhas = @("Saude do PC $VersaoScript | $(Get-Date -Format 'yyyy-MM-dd HH:mm') | $resumo")
    foreach ($r in @($script:Resultados | Sort-Object { $ordem[$_.Estado] })) {
        $linhas += ('[{0}] {1}: {2}' -f $r.Estado, $r.Teste, ($r.Detalhe -replace ' \| N/S .*$', '' -replace '\s+', ' '))
    }
    Write-Host ''
    Write-Host '=== PARA FOTOGRAFAR: so o que precisa de atencao ===' -ForegroundColor White
    $maus = @($script:Resultados | Where-Object { $_.Estado -in 'FALHA', 'AVISO' } | Sort-Object { $ordem[$_.Estado] })
    if ($maus.Count -eq 0) { Write-Host 'Sem falhas nem avisos.' -ForegroundColor Green }
    foreach ($r in $maus) {
        $d = $r.Detalhe -replace '\s+', ' '
        if ($d.Length -gt 150) { $d = $d.Substring(0, 147) + '...' }
        Write-Host ('[{0}] {1}: {2}' -f $r.Estado, $r.Teste, $d) -ForegroundColor $(if ($r.Estado -eq 'FALHA') { 'Red' } else { 'Yellow' })
    }
    foreach ($r in @($script:Resultados | Where-Object { $_.Teste -eq 'Suporta o Windows 11?' -and $_.Estado -ne 'AVISO' })) { Write-Host "Windows 11: $($r.Detalhe)" -ForegroundColor Cyan }
    Write-Host "($nN teste(s) por verificar; detalhes no relatorio)"
    Set-Clipboard -Value ($linhas -join "`r`n")
    Write-Host 'Resumo completo copiado: basta colar (Ctrl+V).' -ForegroundColor Green
} catch { Write-Host ('Nao foi possivel copiar o resumo: ' + $_.Exception.Message) -ForegroundColor Yellow }

Write-Host ''
[void](Read-Host 'Carregue em Enter para fechar')
