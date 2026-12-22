<# : -------- parte em linha de comandos (cmd): pede administrador e passa o resto ao PowerShell --------
@echo off
chcp 65001 >nul
set "ESSENCIAIS_F=%~f0"
fltmc >nul 2>&1
if %errorlevel% neq 0 (
  if "%~1"=="elevado" ( echo Sem permissoes de administrador. & pause & exit /b )
  echo A pedir permissoes de administrador...
  powershell -NoProfile -Command "Start-Process -FilePath $env:ESSENCIAIS_F -ArgumentList 'elevado' -Verb RunAs"
  exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -Command "$f=$env:ESSENCIAIS_F; iex ([IO.File]::ReadAllText($f, [Text.Encoding]::UTF8))"
exit /b
#>

# =============================================================================
#  Instalar essenciais — profleoaf.pt/tools
#  Para um PC novo ou acabado de repor: instala o Google Chrome, o Microsoft 365
#  (Office), o Adobe Acrobat Reader, o 7-Zip e o VLC, remove a aplicação OneDrive e
#  instala os controladores em falta (touchpad, som, Wi-Fi...) pelo Windows Update.
#  Só faz o que faltar; não altera mais nada. Os ficheiros não são apagados.
#
#  Origem: Chrome e Office diretamente da Google e da Microsoft (com verificação da
#  assinatura digital); Adobe Reader, 7-Zip e VLC pelo winget, que confirma os ficheiros.
# =============================================================================
$VersaoScript = '2026.12.22-4'

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'   # sem a barra de progresso a descarga é muito mais rápida
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$PastaRegisto = Join-Path $env:ProgramData 'InstalarEssenciais'
$EspacoMinimoOffice = 10GB

# Office em português de Portugal, 64 bits. Sem o Teams, o Skype for Business (Lync) e o
# OneDrive (sem esta exclusão, o Office voltava a instalá-lo). A licença é a da conta com que se inicia sessão no Word.
$ConfigOffice = @"
<Configuration>
  <Add OfficeClientEdition="64" Channel="Current">
    <Product ID="O365ProPlusRetail">
      <Language ID="pt-pt" />
      <ExcludeApp ID="Groove" />
      <ExcludeApp ID="Lync" />
      <ExcludeApp ID="OneDrive" />
      <ExcludeApp ID="Teams" />
    </Product>
  </Add>
  <Updates Enabled="TRUE" />
  <Display Level="None" AcceptEULA="TRUE" />
</Configuration>
"@

function Passo($t) { Write-Host ''; Write-Host "==> $t" -ForegroundColor Cyan }
function Ok($t)    { Write-Host "    [OK] $t" -ForegroundColor Green }
function Aviso($t) { Write-Host "    [!]  $t" -ForegroundColor Yellow }

# ---------- o que já está instalado ----------
function Programa-Instalado([string]$padrao) {
  $chaves = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
  return [bool](Get-ItemProperty -Path $chaves -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like $padrao } | Select-Object -First 1)
}
function Tem-Chrome {
  foreach ($p in $env:ProgramFiles, ${env:ProgramFiles(x86)}) {
    if ($p -and (Test-Path -LiteralPath (Join-Path $p 'Google\Chrome\Application\chrome.exe'))) { return $true }
  }
  return $false
}
function Tem-Office {
  foreach ($p in $env:ProgramFiles, ${env:ProgramFiles(x86)}) {
    foreach ($s in 'Microsoft Office\root\Office16\WINWORD.EXE', 'Microsoft Office\Office16\WINWORD.EXE') {
      if ($p -and (Test-Path -LiteralPath (Join-Path $p $s))) { return $true }
    }
  }
  return $false
}
function Tem-Adobe { return ((Programa-Instalado 'Adobe Acrobat*Reader*') -or (Programa-Instalado 'Adobe Acrobat (64-bit)*') -or (Programa-Instalado 'Adobe Acrobat DC*')) }

function Tem-7Zip { return (Test-Path -LiteralPath (Join-Path $env:ProgramFiles '7-Zip\7zFM.exe')) }

function Tem-VLC {
  foreach ($p in $env:ProgramFiles, ${env:ProgramFiles(x86)}) {
    if ($p -and (Test-Path -LiteralPath (Join-Path $p 'VideoLAN\VLC\vlc.exe'))) { return $true }
  }
  return $false
}

# ---------- OneDrive ----------
$ChaveRun = 'Software\Microsoft\Windows\CurrentVersion\Run'
# Instaladores do OneDrive já instalado: para todas as contas e na conta atual
function OneDrive-Todas {
  foreach ($b in $env:ProgramFiles, ${env:ProgramFiles(x86)}) {
    if ($b) { Get-ChildItem -Path (Join-Path $b 'Microsoft OneDrive\*\OneDriveSetup.exe') -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName } }
  }
}
function OneDrive-Conta {
  Get-ChildItem -Path (Join-Path $env:LOCALAPPDATA 'Microsoft\OneDrive\*\OneDriveSetup.exe') -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }
}
# Num Windows novo o OneDrive instala-se sozinho no primeiro início de sessão de cada conta
function OneDrive-Agendado { return [bool](Get-ItemProperty -Path "HKCU:\$ChaveRun" -Name 'OneDriveSetup' -ErrorAction SilentlyContinue) }
function Tem-OneDrive { return (@(OneDrive-Todas).Count -gt 0 -or @(OneDrive-Conta).Count -gt 0 -or (OneDrive-Agendado)) }

# Contas do PC, além da atual, que têm a sua própria instalação do OneDrive (só essas contas a podem remover)
function OneDrive-OutrasContas {
  $minha = Split-Path $env:USERPROFILE -Leaf
  Get-ChildItem -Path (Join-Path $env:SystemDrive 'Users\*\AppData\Local\Microsoft\OneDrive\*\OneDriveSetup.exe') -File -Force -ErrorAction SilentlyContinue |
    ForEach-Object { $_.Directory.Parent.Parent.Parent.Parent.Parent.Name } | Where-Object { $_ -ne $minha } | Select-Object -Unique
}

# Pastas OneDrive com ficheiros, em qualquer conta. Se houver, não se remove nada: podem
# existir ficheiros por sincronizar ou só na nuvem, e o Ambiente de Trabalho pode estar lá dentro.
function OneDrive-ComFicheiros {
  $raiz = Join-Path $env:SystemDrive 'Users'
  foreach ($d in @(Get-ChildItem -Path (Join-Path $raiz '*\OneDrive*') -Directory -Force -ErrorAction SilentlyContinue)) {
    $f = Get-ChildItem -LiteralPath $d.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } | Select-Object -First 1
    if ($f) { $d.FullName }
  }
}

function Remover-OneDrive {
  $com = @(OneDrive-ComFicheiros)
  if ($com.Count -gt 0) { throw "há ficheiros em $($com -join ', '). Copie-os para outra pasta e volte a correr" }
  Get-Process -Name OneDrive, OneDriveSetup -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Remove-ItemProperty -Path "HKCU:\$ChaveRun" -Name 'OneDriveSetup', 'OneDrive' -ErrorAction SilentlyContinue
  foreach ($x in @(OneDrive-Todas)) { [void](Executar $x '/uninstall /allusers') }
  foreach ($x in @(OneDrive-Conta)) { [void](Executar $x '/uninstall') }
  # A desinstalação acaba em segundo plano: espera até 60 segundos
  for ($n = 0; $n -lt 30 -and (Tem-OneDrive); $n++) { Start-Sleep -Seconds 2 }
  # Contas criadas a partir de agora: tira a instalação automática do perfil modelo
  $modelo = Join-Path $env:SystemDrive 'Users\Default\NTUSER.DAT'
  & reg.exe load 'HKU\EssenciaisModelo' $modelo 2>&1 | Out-Null
  if ($LASTEXITCODE -eq 0) {
    & reg.exe delete "HKU\EssenciaisModelo\$ChaveRun" /v OneDriveSetup /f 2>&1 | Out-Null
    & reg.exe unload 'HKU\EssenciaisModelo' 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { Start-Sleep -Seconds 2; & reg.exe unload 'HKU\EssenciaisModelo' 2>&1 | Out-Null }
  } else { Aviso 'Não foi possível alterar o perfil modelo: o OneDrive pode voltar em contas novas.' }
}

# ---------- descarregar e instalar ----------
# Descarrega e confirma que o ficheiro está assinado pela empresa certa
function Descarregar([string]$url, [string]$destino, [string]$empresa) {
  Invoke-WebRequest -Uri $url -OutFile $destino -UseBasicParsing -ErrorAction Stop
  $a = Get-AuthenticodeSignature -FilePath $destino
  if ("$($a.Status)" -ne 'Valid' -or $a.SignerCertificate.Subject -notlike "*O=$empresa*") {
    Remove-Item -LiteralPath $destino -Force -ErrorAction SilentlyContinue
    throw "o ficheiro descarregado não tem uma assinatura válida de $empresa"
  }
}
function Executar([string]$exe, [string]$argumentos) {
  $pr = Start-Process -FilePath $exe -ArgumentList $argumentos -PassThru -ErrorAction Stop
  $null = $pr.Handle   # sem isto, o PowerShell 5.1 às vezes não devolve o código de saída
  $pr.WaitForExit()
  return $pr.ExitCode
}

function Instalar-Chrome {
  $msi = Join-Path $PastaRegisto 'chrome.msi'
  try {
    Write-Host '    A descarregar da Google...'
    Descarregar 'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi' $msi 'Google LLC'
    Write-Host '    A instalar...'
    $c = Executar 'msiexec.exe' "/i `"$msi`" /quiet /norestart"
    if ($c -in 3010, 1641) { $script:Reiniciar = $true } elseif ($c -ne 0) { throw "código $c" }
  } finally { Remove-Item -LiteralPath $msi -Force -ErrorAction SilentlyContinue }
}

function Instalar-Office {
  $livre = [long](Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':'))).Free
  if ($livre -lt $EspacoMinimoOffice) { throw 'precisa de pelo menos 10 GB livres no disco' }
  $exe = Join-Path $PastaRegisto 'setup-office.exe'; $xml = Join-Path $PastaRegisto 'office.xml'
  try {
    [IO.File]::WriteAllText($xml, $ConfigOffice, (New-Object Text.UTF8Encoding($false)))
    Descarregar 'https://officecdn.microsoft.com/pr/wsus/setup.exe' $exe 'Microsoft Corporation'
    Write-Host '    A descarregar e instalar (cerca de 3 GB; pode demorar 20-60 min). Não feche esta janela...'
    $c = Executar $exe "/configure `"$xml`""
    if ($c -eq 3010) { $script:Reiniciar = $true } elseif ($c -ne 0) { throw "código $c" }
  } finally { Remove-Item -LiteralPath $exe, $xml -Force -ErrorAction SilentlyContinue }
}

function Versao-Pasta($pasta) { try { return [version](($pasta.Name -split '_')[1]) } catch { return [version]'0.0' } }

# O winget arranca? (devolve $false se faltar ou se der erro ao abrir)
function Winget-Funciona([string]$exe) {
  if (-not $exe) { return $false }
  try { & $exe --version 2>&1 | Out-Null } catch { return $false }
  return ($LASTEXITCODE -eq 0)
}

# Procura um winget que funcione: no PATH e nas pastas do pacote "Instalador de Aplicações".
# Devolve o primeiro que arranca, ou $null.
function Encontrar-Winget {
  $pastaApps = Join-Path $env:ProgramFiles 'WindowsApps'
  # Fora da conta onde está registado, o winget precisa das bibliotecas no PATH
  foreach ($dep in 'Microsoft.VCLibs.140.00.UWPDesktop', 'Microsoft.WindowsAppRuntime.*') {
    $d = Get-ChildItem -LiteralPath $pastaApps -Filter "$($dep)_*_x64__8wekyb3d8bbwe" -Directory -ErrorAction SilentlyContinue |
         Sort-Object { Versao-Pasta $_ } -Descending | Select-Object -First 1
    if ($d -and ($env:PATH -notlike "*$($d.FullName)*")) { $env:PATH = "$($d.FullName);$env:PATH" }
  }
  $candidatos = @()
  $cw = Get-Command winget.exe -ErrorAction SilentlyContinue
  if ($cw) { $candidatos += $cw.Source }
  Get-AppxPackage -AllUsers -Name 'Microsoft.DesktopAppInstaller' -ErrorAction SilentlyContinue |
    Where-Object { $_.InstallLocation } | Sort-Object { [version]$_.Version } -Descending |
    ForEach-Object { $candidatos += (Join-Path $_.InstallLocation 'winget.exe') }
  Get-ChildItem -LiteralPath $pastaApps -Filter 'Microsoft.DesktopAppInstaller_*_x64__8wekyb3d8bbwe' -Directory -ErrorAction SilentlyContinue |
    Sort-Object { Versao-Pasta $_ } -Descending | ForEach-Object { $candidatos += (Join-Path $_.FullName 'winget.exe') }
  foreach ($exe in ($candidatos | Select-Object -Unique)) {
    if ((Test-Path -LiteralPath $exe) -and (Winget-Funciona $exe)) { return $exe }
  }
  return $null
}

# Descarrega e instala a versão mais recente do winget (Instalador de Aplicações) e das
# bibliotecas de que precisa, a partir da página oficial da Microsoft no GitHub
function Instalar-Winget {
  $pasta = Join-Path $env:ProgramData 'InstalarEssenciais\winget'
  $arq = 'x64'
  if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { $arq = 'arm64' }
  elseif ($env:PROCESSOR_ARCHITECTURE -eq 'x86' -and -not $env:PROCESSOR_ARCHITEW6432) { $arq = 'x86' }
  $base   = 'https://github.com/microsoft/winget-cli/releases/latest/download/'
  $bundle = Join-Path $pasta 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle'
  $zip    = Join-Path $pasta 'DesktopAppInstaller_Dependencies.zip'
  $pDep   = Join-Path $pasta 'dep'
  $ppAnt = $ProgressPreference
  $ProgressPreference = 'SilentlyContinue'   # sem a barra de progresso a descarga é muito mais rápida
  try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    New-Item -ItemType Directory -Path $pasta -Force | Out-Null
    Write-Host '    A descarregar o Instalador de Aplicações (cerca de 300 MB, pode demorar uns minutos)...'
    Invoke-WebRequest -Uri ($base + 'DesktopAppInstaller_Dependencies.zip') -OutFile $zip -UseBasicParsing -ErrorAction Stop
    Invoke-WebRequest -Uri ($base + 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle') -OutFile $bundle -UseBasicParsing -ErrorAction Stop
    Expand-Archive -LiteralPath $zip -DestinationPath $pDep -Force
    $deps = @(Get-ChildItem -LiteralPath (Join-Path $pDep $arq) -Filter '*.appx' -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    Write-Host '    A instalar o Instalador de Aplicações...'
    # Bibliotecas: se já houver uma versão igual ou mais recente, o erro é ignorado
    foreach ($d in $deps) { try { Add-AppxPackage -Path $d -ErrorAction Stop } catch {} }
    # Para todas as contas (incluindo contas novas) e para a conta atual
    try {
      if ($deps.Count -gt 0) { Add-AppxProvisionedPackage -Online -PackagePath $bundle -DependencyPackagePath $deps -SkipLicense -ErrorAction Stop | Out-Null }
      else                   { Add-AppxProvisionedPackage -Online -PackagePath $bundle -SkipLicense -ErrorAction Stop | Out-Null }
    } catch {}
    if ($deps.Count -gt 0) { Add-AppxPackage -Path $bundle -DependencyPath $deps -ForceApplicationShutdown -ErrorAction Stop }
    else                   { Add-AppxPackage -Path $bundle -ForceApplicationShutdown -ErrorAction Stop }
    return $true
  } catch {
    Aviso "Não foi possível instalar o Instalador de Aplicações: $($_.Exception.Message)"
    return $false
  } finally {
    $ProgressPreference = $ppAnt
    Remove-Item -LiteralPath $pasta -Recurse -Force -ErrorAction SilentlyContinue
  }
}

function Instalar-ComWinget([string]$id) {
  $w = Encontrar-Winget
  if (-not $w) {
    Write-Host '    Falta o winget (Instalador de Aplicações da Microsoft): a instalar primeiro...'
    [void](Instalar-Winget)
    $w = Encontrar-Winget
  }
  if (-not $w) { throw 'o winget não está disponível. Atualize o "Instalador de Aplicações" na Microsoft Store e volte a correr' }
  # Num PC novo o catálogo do winget pode ainda não existir: repara-o se for preciso
  & $w search --id $id --exact --source winget --accept-source-agreements 2>&1 | Out-Null
  if ($LASTEXITCODE -ne 0) {
    & $w source reset --force 2>&1 | Out-Null
    try { Add-AppxPackage -Path 'https://cdn.winget.microsoft.com/cache/source.msix' -ErrorAction Stop } catch {}
    & $w source update --name winget 2>&1 | Out-Null
  }
  Write-Host '    A descarregar e instalar (pode demorar uns minutos)...'
  # A saída fica guardada: a animação do winget enchia a janela de linhas
  $saida = & $w install --id $id --exact --source winget --silent --accept-package-agreements --accept-source-agreements 2>&1 | ForEach-Object { "$_" }
  $c = $LASTEXITCODE
  # -1978334967 = instalado, falta reiniciar; os outros dois = já instalado
  if ($c -eq -1978334967) { $script:Reiniciar = $true }
  elseif ($c -notin 0, -1978335189, -1978335135) {
    # Só se falhar: mostra as últimas mensagens, sem a animação nem as barras de progresso
    $saida | ForEach-Object { ($_ -split "`r")[-1].Trim() } | Where-Object { $_ -match '\w{3,}' -and $_ -notmatch '\d\s*[KMG]B\s*/|^[^\w]*\d+\s*%$' } |
      Select-Object -Last 4 | ForEach-Object { Write-Host "      $_" -ForegroundColor DarkGray }
    throw "código $c"
  }
}

# ---------- controladores (drivers) ----------
# Dispositivos com erro no Gestor de Dispositivos (22 = desativado de propósito; 45 = não ligado)
function Dispositivos-ComErro {
  Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0' -ErrorAction SilentlyContinue |
    Where-Object { $_.ConfigManagerErrorCode -notin 22, 45 } |
    ForEach-Object { if ($_.Name) { "$($_.Name) (código $($_.ConfigManagerErrorCode))" } else { "$($_.DeviceID) (código $($_.ConfigManagerErrorCode))" } }
}
$DriversFeitos = $false
# Procura no Windows Update, incluindo os opcionais, só o que serve para este PC.
# BIOS e firmware ficam de fora de propósito: fazem-se à parte, com o carregador ligado.
function Instalar-Drivers {
  Write-Host '    A procurar no Windows Update (pode demorar uns minutos)...'
  $sessao = New-Object -ComObject Microsoft.Update.Session
  $busca = $sessao.CreateUpdateSearcher()
  $busca.ServerSelection = 2   # diretamente no Windows Update
  $todos = @($busca.Search("IsInstalled=0 and IsHidden=0 and Type='Driver'").Updates)
  $firmware = @($todos | Where-Object { "$($_.DriverClass)" -eq 'Firmware' -or $_.Title -match 'firmware|\bBIOS\b' })
  $lista = @($todos | Where-Object { $_ -notin $firmware })
  $bem = 0; $mal = @(); $n = 0
  foreach ($u in $lista) {
    $n++
    Write-Host "    ($n/$($lista.Count)) $($u.Title)"
    try {
      if (-not $u.EulaAccepted) { $u.AcceptEula() }
      $col = New-Object -ComObject Microsoft.Update.UpdateColl
      [void]$col.Add($u)
      if (-not $u.IsDownloaded) {
        $d = $sessao.CreateUpdateDownloader(); $d.Updates = $col
        $rd = $d.Download()
        if ($rd.ResultCode -notin 2, 3) { throw ('descarga falhou, 0x{0:X8}' -f $rd.HResult) }
      }
      $i2 = $sessao.CreateUpdateInstaller(); $i2.Updates = $col
      $ri = $i2.Install()
      if ($ri.RebootRequired) { $script:Reiniciar = $true }
      if ($ri.ResultCode -notin 2, 3) { throw ('instalação falhou, 0x{0:X8}' -f $ri.HResult) }
      $bem++
    } catch { $mal += $u.Title; Aviso (("$($_.Exception.GetBaseException().Message)" -split "`n")[0]) }
  }
  if ($firmware.Count -gt 0) { Write-Host "    BIOS/firmware disponível, não instalado: $(@($firmware | ForEach-Object { $_.Title }) -join '; ')" }
  $erro = @(Dispositivos-ComErro)
  if ($erro.Count -gt 0) {
    Aviso "Dispositivos ainda com erro: $($erro -join '; ')"
    Aviso 'Reinicie e veja outra vez. Se continuarem, procure o modelo do PC no site do fabricante (nos HP, support.hp.com).'
  }
  if ($mal.Count -gt 0) { throw "$bem controlador(es) instalado(s) e $($mal.Count) por instalar. Reinicie e volte a correr" }
  $script:Nota = if ($lista.Count -eq 0) { 'nada em falta no Windows Update' } else { "$bem instalado(s)" }
  if ($erro.Count -gt 0) { $script:Nota += "; $($erro.Count) dispositivo(s) com erro" }
  $script:DriversFeitos = $true
}

# ---------- início ----------
# O OneDrive fica depois do Office. Os controladores ficam para o fim, porque podem cortar
# a rede ou o ecrã por momentos. Feito = já não há nada a fazer.
$Apps = @(
  @{ N = 'Google Chrome';          Feito = { Tem-Chrome };        Acao = { Instalar-Chrome } }
  @{ N = 'Microsoft 365 (Office)'; Feito = { Tem-Office };        Acao = { Instalar-Office } }
  @{ N = 'Adobe Acrobat Reader';   Feito = { Tem-Adobe };         Acao = { Instalar-ComWinget 'Adobe.Acrobat.Reader.64-bit' } }
  @{ N = '7-Zip (zip e rar)';      Feito = { Tem-7Zip };          Acao = { Instalar-ComWinget '7zip.7zip' } }
  @{ N = 'VLC';                    Feito = { Tem-VLC };           Acao = { Instalar-ComWinget 'VideoLAN.VLC' } }
  @{ N = 'Remover o OneDrive';     Feito = { -not (Tem-OneDrive) }; Acao = { Remover-OneDrive }; Tirar = $true }
  @{ N = 'Controladores (drivers)'; Feito = { $DriversFeitos };  Acao = { Instalar-Drivers }; Drivers = $true }
)
$Reiniciar = $false

Write-Host ''
Write-Host "Instalar essenciais - versão $VersaoScript"
Write-Host 'Só faz o que faltar. Não apaga ficheiros nem altera mais nada.'
Write-Host ''
for ($i = 0; $i -lt $Apps.Count; $i++) {
  $Apps[$i].Ja = [bool](& $Apps[$i].Feito)
  $e = if ($Apps[$i].Drivers) { 'procurar no Windows Update' } elseif ($Apps[$i].Tirar) { if ($Apps[$i].Ja) { 'já não está' } else { 'por remover' } } elseif ($Apps[$i].Ja) { 'já instalado' } else { 'por instalar' }
  Write-Host ("  {0}. {1,-26} {2}" -f ($i + 1), $Apps[$i].N, $e)
}
$escolha = ''
if (@($Apps | Where-Object { -not $_.Ja }).Count -gt 0) {
  Write-Host ''
  Write-Host '  Enter = fazer tudo o que falta'
  Write-Host '  Ou escreva só os números que quer (por exemplo 1,3,4). N = sair'
  $escolha = "$(Read-Host 'Escolha')".Trim()
}

if ($escolha -match '^[nN]') { Write-Host 'Nada foi alterado.' }
elseif ($escolha -and $escolha -notmatch '^[1-7]([\s,;]+[1-7])*$') { Aviso 'Escolha não reconhecida. Nada foi alterado.' }
else {
  $num = @([regex]::Matches($escolha, '\d') | ForEach-Object { [int]$_.Value })
  New-Item -ItemType Directory -Path $PastaRegisto -Force | Out-Null
  try { Start-Transcript -Path (Join-Path $PastaRegisto ('registo_{0}.txt' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))) | Out-Null } catch {}

  # Com a data errada as descargas seguras falham: confirma-a pela hora da Internet
  try {
    $r = Invoke-WebRequest 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
    $hora = [datetimeoffset]::Parse("$(@($r.Headers['Date'])[0])", [Globalization.CultureInfo]::InvariantCulture).UtcDateTime
    if ([math]::Abs(([datetime]::UtcNow - $hora).TotalMinutes) -ge 10) { Aviso 'O relógio do PC está errado. Se as descargas falharem, acerte a data e a hora e volte a correr.' }
  } catch { Aviso 'Não foi possível confirmar a ligação à internet.' }

  $resumo = @()
  for ($i = 0; $i -lt $Apps.Count; $i++) {
    $a = $Apps[$i]
    if ($a.Ja) { $resumo += ,@($a.N, $(if ($a.Tirar) { 'já não estava' } else { 'já estava instalado' }), 'Green'); continue }
    if ($num.Count -gt 0 -and ($i + 1) -notin $num) { $resumo += ,@($a.N, 'não escolhido', 'Gray'); continue }
    Passo $a.N
    $Nota = 'instalado'
    try {
      & $a.Acao
      $feito = & $a.Feito
      if ($a.Tirar) {
        if (-not $feito) { throw 'a remoção terminou, mas o OneDrive continua instalado. Reinicie e volte a correr' }
        Ok 'Removido'; $resumo += ,@($a.N, 'removido', 'Green')
      } else {
        if (-not $feito) { throw 'o instalador terminou, mas o programa não foi encontrado' }
        Ok $(if ($a.Drivers) { 'Concluído' } else { 'Instalado' }); $resumo += ,@($a.N, $Nota, 'Green')
      }
    } catch {
      $m = ("$($_.Exception.GetBaseException().Message)" -split "`n")[0].Trim()
      Aviso "NÃO ficou feito: $m"; $resumo += ,@($a.N, "FALHOU: $m", 'Red')
    }
  }
  Passo 'Resumo'
  foreach ($l in $resumo) { Write-Host ('    {0,-26} {1}' -f $l[0], $l[1]) -ForegroundColor $l[2] }
  if (@($resumo | Where-Object { $_[0] -like 'Microsoft 365*' -and $_[1] -eq 'instalado' }).Count -gt 0) {
    Write-Host '    Abra o Word e inicie sessão com uma conta que tenha licença do Office para o ativar.'
  }
  $outras = @(OneDrive-OutrasContas)
  if (@($resumo | Where-Object { $_[0] -eq 'Remover o OneDrive' -and $_[1] -ne 'não escolhido' }).Count -gt 0 -and $outras.Count -gt 0) {
    Aviso "O OneDrive continua instalado nestas contas: $($outras -join ', '). Remova-o em cada uma, em Definições > Aplicações."
  }
  if (@($resumo | Where-Object { $_[1] -like 'FALHOU*' }).Count -gt 0) { Write-Host '    Pode voltar a correr: só tenta o que ainda falta.' }
  if ($Reiniciar) { Aviso 'Reinicie o PC para concluir.' }
  Write-Host "    Registo em $PastaRegisto"
  try { Stop-Transcript | Out-Null } catch {}
}
Write-Host ''
[void](Read-Host 'Carregue em Enter para fechar')
