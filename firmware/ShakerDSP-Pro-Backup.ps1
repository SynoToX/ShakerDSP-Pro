$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# ==========================================================
# >>> STANDARD-WLAN-DATEN (Fallback) & COM-PORT <<<
# ==========================================================
$WifiSsid = "DEIN_WLAN_NAME"
$WifiPass = "DEIN_WLAN_PASSWORT"
$ComPort  = "COM3"   # Leer lassen ("") für automatische Erkennung
# ==========================================================

function ConvertTo-CppGzArray {
    param([string]$HtmlText, [string]$VarName)
    $compact = ($HtmlText -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" }) -join "`n"
    $rawBytes = [System.Text.Encoding]::UTF8.GetBytes($compact)
    $ms = New-Object System.IO.MemoryStream
    $gz = New-Object System.IO.Compression.GZipStream($ms, [System.IO.Compression.CompressionLevel]::Optimal)
    $gz.Write($rawBytes, 0, $rawBytes.Length)
    $gz.Close()
    $gzBytes = $ms.ToArray()
    $ms.Dispose()

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("const uint8_t ${VarName}[] PROGMEM = {")
    for ($i = 0; $i -lt $gzBytes.Length; $i += 24) {
        $end = [Math]::Min($i + 23, $gzBytes.Length - 1)
        $line = ($gzBytes[$i..$end] | ForEach-Object { "0x{0:X2}" -f $_ }) -join ","
        if ($end -lt ($gzBytes.Length - 1)) { $line += "," }
        [void]$sb.AppendLine("  $line")
    }
    [void]$sb.AppendLine("};")
    [void]$sb.AppendLine("const size_t ${VarName}_LEN = $($gzBytes.Length);")
    return $sb.ToString()
}

try {
    if ($WifiSsid -eq "DEIN_WLAN_NAME" -or [string]::IsNullOrWhiteSpace($WifiSsid)) {
        Write-Host "WLAN-Daten sind im Skript noch nicht eingetragen." -ForegroundColor Yellow
        $WifiSsid = Read-Host "Bitte deinen WLAN-Namen (SSID) eingeben"
        $WifiPass = Read-Host "Bitte dein WLAN-Passwort eingeben"
    }

    $WorkDir   = "$env:LOCALAPPDATA\ShakerDSP_Builder"
    $Cli       = "$WorkDir\bin\arduino-cli.exe"
    $LibDir    = "$WorkDir\user\libraries"
    $Utf8NoBom = New-Object System.Text.UTF8Encoding $false

    Write-Host "=== 1/5: Prüfe Arbeitsverzeichnis & Arduino-CLI ===" -ForegroundColor Cyan
    New-Item -ItemType Directory -Path "$WorkDir\bin" -Force | Out-Null
    New-Item -ItemType Directory -Path "$WorkDir\ShakerDSP" -Force | Out-Null
    New-Item -ItemType Directory -Path $LibDir -Force | Out-Null

    if (-not (Test-Path $Cli)) {
        Write-Host "Lade arduino-cli herunter..."
        $CliZip = "$WorkDir\bin\arduino-cli.zip"
        Invoke-WebRequest -Uri "https://downloads.arduino.cc/arduino-cli/arduino-cli_latest_Windows_64bit.zip" -OutFile $CliZip
        Expand-Archive -Path $CliZip -DestinationPath "$WorkDir\bin" -Force
    }

    Write-Host "=== 2/5: Prüfe ESP32 Core & Bluetooth-A2DP Bibliothek ===" -ForegroundColor Cyan
    if (-not (Test-Path "$WorkDir\config\arduino-cli.yaml")) {
        & $Cli config init --dest-dir "$WorkDir\config" --overwrite | Out-Null
        & $Cli config set board_manager.additional_urls "https://raw.githubusercontent.com/espressif/arduino-esp32/gh-pages/package_esp32_index.json" --config-dir "$WorkDir\config"
        & $Cli config set directories.data "$WorkDir\data" --config-dir "$WorkDir\config"
        & $Cli config set directories.downloads "$WorkDir\downloads" --config-dir "$WorkDir\config"
        & $Cli config set directories.user "$WorkDir\user" --config-dir "$WorkDir\config"
    }

    $InstalledCores = & $Cli core list --config-dir "$WorkDir\config" 2>$null | Out-String
    if ($InstalledCores -notmatch "esp32:esp32\s+2\.0\.17") {
        Write-Host "Installiere ESP32 Core 2.0.17 (einmalig)..." -ForegroundColor Yellow
        & $Cli core update-index --config-dir "$WorkDir\config"
        & $Cli core install "esp32:esp32@2.0.17" --config-dir "$WorkDir\config"
        if ($LASTEXITCODE -ne 0) { throw "ESP32 Core Installation fehlgeschlagen." }
    }

    if (-not (Test-Path "$LibDir\ESP32-A2DP")) {
        Write-Host "Lade ESP32-A2DP Bibliothek herunter..." -ForegroundColor Yellow
        $LibZip = "$WorkDir\a2dp.zip"
        Invoke-WebRequest -Uri "https://github.com/pschatzmann/ESP32-A2DP/archive/refs/heads/main.zip" -OutFile $LibZip
        Expand-Archive -Path $LibZip -DestinationPath $LibDir -Force
        if (Test-Path "$LibDir\ESP32-A2DP-main") {
            Rename-Item -Path "$LibDir\ESP32-A2DP-main" -NewName "ESP32-A2DP"
        }
    }

    Write-Host "=== 3/5: Erzeuge GZIP-komprimierte Weboberflächen & v2.0.0 Code ===" -ForegroundColor Cyan

    # ==========================================================
    # 1. HAUPTSEITE (/) - 4 Presets, Dual-Notch, Sub-Harmonic, Noise-Gate, Line-In Delay
    # ==========================================================
    $IndexHtml = @'
<!DOCTYPE html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>
<title>Shaker DSP Pro</title><style>
body{font-family:system-ui,sans-serif;background:#111;color:#eee;max-width:500px;margin:15px auto;padding:12px;}
.card{background:#1c1c1e;padding:16px;border-radius:12px;margin-bottom:12px;border:1px solid #2c2c2e;}
h2{margin:0 0 12px 0;font-size:19px;display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;}
h3{margin:0 0 12px 0;font-size:16px;color:#00bcd4;}
.verpill{font-size:11px;padding:2px 7px;border-radius:6px;background:#252528;color:#00bcd4;border:1px solid #3a3a3c;vertical-align:middle;}
.navgrp{display:inline-flex;align-items:center;gap:6px;}
.navlink{display:inline-flex;align-items:center;gap:5px;padding:6px 10px;border-radius:8px;background:#252528;border:1px solid #3a3a3c;color:#00bcd4;text-decoration:none;font-size:12.5px;font-weight:600;}
.navlink.icononly{padding:6px 9px;font-size:15px;line-height:1;}
.navlink.warn{border-color:#ff5252;color:#ff8a80;}
.conn-warn{display:none;background:#4a1c1c;color:#ffbaba;border:1px solid #ff5252;padding:9px 12px;border-radius:8px;font-size:12.5px;margin-bottom:10px;}
.conn-warn.show{display:block;}
.ram-ok{color:#00e676;font-weight:700;}
.ram-warn{color:#ff9800;font-weight:700;}
.ram-crit{color:#ff5252;font-weight:700;}
.presets{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-bottom:12px;}
.pbtn{padding:10px;border:1px solid #3a3a3c;background:#2c2c2e;color:#fff;border-radius:8px;font-weight:600;cursor:pointer;font-size:13.5px;}
.pbtn.active{background:#00bcd4;color:#000;border-color:#00bcd4;}
.row{margin-bottom:14px;}
.row:last-child{margin-bottom:0;}
.lbl{display:flex;justify-content:space-between;align-items:center;font-size:14px;margin-bottom:4px;}
.qtitle{cursor:pointer;display:inline-flex;align-items:center;gap:6px;user-select:none;}
.qbadge{display:inline-block;width:17px;height:17px;line-height:17px;text-align:center;border-radius:50%;background:#333;color:#00bcd4;font-size:11px;font-weight:bold;}
.help{display:none;background:#252528;color:#bbb;font-size:12.5px;line-height:1.45;padding:8px 10px;border-radius:8px;margin:5px 0 8px 0;border-left:3px solid #00bcd4;}
.help.open{display:block;}
input[type=range]{width:100%;accent-color:#00bcd4;}
.ntabs{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-bottom:12px;background:#141416;padding:5px;border-radius:10px;border:1px solid #2c2c2e;}
.ntab{padding:8px 6px;border-radius:7px;border:1px solid transparent;background:transparent;color:#aaa;cursor:pointer;text-align:center;transition:all 0.15s;}
.ntab-title{display:block;font-size:13px;font-weight:700;}
.ntab-sub{display:block;font-size:11px;margin-top:2px;opacity:0.85;}
.ntab.act1{background:#252528;border-color:#ff9800;color:#ffb74d;}
.ntab.act2{background:#252528;border-color:#e040fb;color:#ea80fc;}
.npane{display:none;}
.npane.open{display:block;}
canvas#eqCanvas{width:100%;height:155px;background:#111;border-radius:8px;border:1px solid #2c2c2e;display:block;margin-top:10px;}
.legend{display:flex;gap:12px;flex-wrap:wrap;font-size:11.5px;color:#aaa;margin-top:6px;}
.leg-dot{display:inline-block;width:10px;height:3px;vertical-align:middle;margin-right:5px;}
.gate-pill{font-size:11px;padding:1px 6px;border-radius:5px;background:#252528;color:#888;border:1px solid #333;margin-left:4px;}
.gate-pill.open{color:#00e676;border-color:#00e676;}
.stat-grid{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin:8px 0 10px 0;}
.stat-box{background:#141416;padding:9px 10px;border-radius:8px;border:1px solid #2c2c2e;}
.stat-val{font-size:17px;font-weight:bold;color:#00bcd4;}
.stat-sub{font-size:11.5px;color:#888;}
.chart{display:flex;align-items:flex-end;gap:1px;height:44px;background:#111;padding:4px;border-radius:6px;border:1px solid #2c2c2e;}
.bar{flex:1;background:#00bcd4;min-height:2px;border-radius:1px 1px 0 0;}
.bar.lim{background:#ff9800;}
.bar.empty{background:#262629;}
.rbtn{padding:4px 10px;font-size:12px;border-radius:6px;border:1px solid #3a3a3c;background:#2c2c2e;color:#eee;cursor:pointer;}
button.save{width:100%;padding:12px;background:#00bcd4;color:#000;border:none;border-radius:8px;font-size:16px;font-weight:bold;cursor:pointer;margin-bottom:8px;transition:background 0.2s;}
button.save.ok{background:#00e676;}
button.resetbtn{width:100%;padding:10px;background:#2c2c2e;color:#ff8a80;border:1px solid #5c2b29;border-radius:8px;font-size:14px;font-weight:600;cursor:pointer;margin-bottom:12px;}
.modal-bg{display:none;position:fixed;inset:0;background:rgba(0,0,0,0.78);z-index:999;align-items:center;justify-content:center;padding:16px;}
.modal-bg.open{display:flex;}
.modal-box{background:#1c1c1e;border:1px solid #3a3a3c;border-radius:14px;padding:18px;max-width:360px;width:100%;text-align:center;box-shadow:0 10px 30px rgba(0,0,0,0.6);}
.modal-box h4{margin:0 0 8px 0;color:#ff8a80;font-size:17px;}
.modal-box p{margin:0 0 16px 0;font-size:13.5px;color:#ccc;line-height:1.45;}
.modal-btns{display:grid;grid-template-columns:1fr 1fr 1fr;gap:8px;}
.mbtn{padding:10px 6px;border-radius:8px;border:none;font-weight:bold;cursor:pointer;font-size:13.5px;}
.mbtn-yes{background:#ff5252;color:#fff;}
.mbtn-no{background:#3a3a3c;color:#fff;}
.mbtn-maybe{background:#00bcd4;color:#000;}
.tbtn{padding:8px 10px;border-radius:8px;border:none;font-weight:bold;cursor:pointer;background:#3a3a3c;color:#fff;margin-right:5px;margin-top:4px;font-size:13px;}
.tbtn.on{background:#ff9800;color:#000;}
</style></head><body>
<h2>
  <span>Shaker DSP Pro <span id='fwVer' class='verpill'>v2.0.0</span></span>
  <span class='navgrp'>
    <a id='logLink' class='navlink' href='/logs' title='System-Log &amp; Diagnose'>&#128220; System-Log</a>
    <a class='navlink icononly' href='/settings' title='Einstellungen'>&#9881;&#65039;</a>
  </span>
</h2>
<div id='ipDisp' style='font-size:12.5px;color:#999;margin:-6px 0 10px 0;'>Verbinde mit ESP32...</div>
<div id='btWifiBanner' style='display:none;background:#12252b;color:#80deea;border:1px solid #00bcd4;padding:10px 12px;border-radius:8px;font-size:12.5px;margin-bottom:10px;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;'><span>&#128246; <b>WLAN-Konfigurationsmodus aktiv</b> (blaue LED aus)</span><button type='button' onclick='switchToBtOnly()' style='padding:6px 10px;border-radius:7px;border:none;background:#00bcd4;color:#000;font-weight:700;font-size:12px;cursor:pointer;'>&#128309; Zur&uuml;ck zu BT-Only (WLAN aus)</button></div>
<div id='connWarn' class='conn-warn'>ESP32 antwortet gerade verz&ouml;gert. Tipp: Nutze direkt <b>http://<span id='directIp'>IP</span></b> statt shaker.local.</div>

<div class='presets'>
  <button type='button' id='p0' class='pbtn' onclick='setPreset(1)'>1: Kino</button>
  <button type='button' id='p1' class='pbtn' onclick='setPreset(2)'>2: Nacht</button>
  <button type='button' id='p2' class='pbtn' onclick='setPreset(3)'>3: Musik</button>
  <button type='button' id='p3' class='pbtn' onclick='setPreset(4)'>4: Gaming</button>
</div>

<form id='cfgForm' onsubmit='saveSettings(event)'>
  <div class='card'>
    <h3>Frequenzweiche, Sub-Harmonic &amp; Dynamik</h3>
    <div class='row'><div class='lbl'><span class='qtitle' onclick='toggleHelp("hCut")'>Tiefpass (48 dB/Okt.) <span class='qbadge'>?</span></span><b><span id='vCut'>38</span> Hz</b></div>
    <div id='hCut' class='help'>Schneidet alle T&ouml;ne oberhalb dieser Frequenz extrem steil ab. <b>35&ndash;40 Hz</b> eliminiert tiefe M&auml;nnerstimmen komplett, l&auml;sst aber Explosionen und Tiefbass voll durch.</div>
    <input type='range' id='sCut' name='cutoff' min='25' max='65' value='38' oninput='vCut.innerText=this.value;drawEQ()'></div>

    <div class='row'><div class='lbl'><span class='qtitle' onclick='toggleHelp("hSub")'>Subsonic High-Pass <span class='qbadge'>?</span></span><b><span id='vSub'>18</span> Hz</b></div>
    <div id='hSub' class='help'>Blockiert unh&ouml;rbaren Infraschall unterhalb dieses Werts. Sch&uuml;tzt die Schwingspulen der K&ouml;rperschallwandler vor mechanischem Anschlagen bei extremen Film-Effekten (Empfehlung: <b>16&ndash;20 Hz</b>).</div>
    <input type='range' id='sSub' name='subsonic' min='12' max='28' value='18' oninput='vSub.innerText=this.value;drawEQ()'></div>

    <div class='row'><div class='lbl'><span class='qtitle' onclick='toggleHelp("hGain")'>Sub-Bass Boost <span class='qbadge'>?</span></span><b><span id='vGain'>6</span> dB</b></div>
    <div id='hGain' class='help'>Hebt den gefilterten Tiefbass digital an, falls das Signal zu leise ankommt. Wenn in der 60-Minuten-Statistik viele Limiter-Eingriffe stehen, diesen Wert etwas reduzieren.</div>
    <input type='range' id='sGain' name='gain' min='-6' max='18' value='6' oninput='vGain.innerText=this.value;drawEQ()'></div>

    <div class='row'><div class='lbl'><span class='qtitle' onclick='toggleHelp("hSubH")'>Sub-Harmonic Oktav-Boost <span class='qbadge'>?</span></span><b><span id='vSubH'>Aus (0 %)</span></b></div>
    <div id='hSubH' class='help'>Optionaler Oktav-Synthesizer: Greift Kickbass-Impulse bei <b>55&ndash;95 Hz</b> ab (z. B. Schritte, Sch&uuml;sse, Schlagzeug in Games &amp; Musik) und erzeugt daraus eine sp&uuml;rbare tiefere Oktave (<b>28&ndash;47 Hz</b>) f&uuml;r die Shaker. <b>0 % = komplett aus</b>.</div>
    <input type='range' id='sSubH' name='subharm' min='0' max='100' step='5' value='0' oninput='updSubH(this.value)'></div>

    <div class='row'><div class='lbl'><span class='qtitle' onclick='toggleHelp("hLim")'>Soft-Limiter Schwelle <span class='qbadge'>?</span></span><b><span id='vLim'>85</span> %</b></div>
    <div id='hLim' class='help'>Begrenzt pl&ouml;tzliche Lautst&auml;rkespitzen weich ab diesem Prozentwert. Ideal f&uuml;r abends (z. B. <b>50&ndash;60 %</b>), damit leise Effekte sp&uuml;rbar bleiben, Explosionen aber nicht durch die Decke knallen.</div>
    <input type='range' id='sLim' name='limiter' min='30' max='100' value='85' oninput='vLim.innerText=this.value'></div>

    <div class='row'><div class='lbl'><span class='qtitle' onclick='toggleHelp("hGate")'>Smart-Noise-Gate (Ruhe-Fade) <span class='qbadge'>?</span></span><b><span id='vGate'>-52 dB</span></b></div>
    <div id='hGate' class='help'>Schaltet das Ausgangssignal in ruhigen Dialogszenen oder Spielpausen per weichem <b>90-ms-Soft-Fade</b> auf exakte digitale Null. Verhindert &bdquo;nerv&ouml;ses&ldquo; Dauerzittern des Sofas und unterdr&uuml;ckt St&ouml;rger&auml;usche. Links (<b>-65 dB</b>) = aus.</div>
    <input type='range' id='sGate' name='gatedb' min='-65' max='-25' step='1' value='-52' oninput='updGate(this.value)'></div>

    <div class='row'>
      <label><input type='checkbox' id='cEn' name='en' value='1' checked onchange='drawEQ()'> <span class='qtitle' onclick='event.preventDefault();toggleHelp("hEn")'>48-dB-Filter &amp; EQ aktiv <span class='qbadge'>?</span></span></label>
      <div id='hEn' class='help'>Schaltet alle digitalen Filter zum Vorher/Nachher-Vergleich komplett auf Bypass (ungefiltertes Mono-Signal).</div>
    </div>
  </div>

  <div class='card'>
    <h3>Dual Anti-Dr&ouml;hn Kerbfilter &amp; EQ-Kurve</h3>
    <div class='ntabs'>
      <button type='button' id='ntab1' class='ntab act1' onclick='selNotchTab(1)'>
        <span class='ntab-title'>Kerbfilter 1 (Sofa)</span>
        <span class='ntab-sub' id='nsub1'>50 Hz &middot; Aus</span>
      </button>
      <button type='button' id='ntab2' class='ntab' onclick='selNotchTab(2)'>
        <span class='ntab-title'>Kerbfilter 2 (Raum)</span>
        <span class='ntab-sub' id='nsub2'>32 Hz &middot; Aus</span>
      </button>
    </div>

    <div id='npane1' class='npane open'>
      <div class='row'><div class='lbl'><span class='qtitle' onclick='toggleHelp("hN1Hz")'>Resonanzfrequenz 1 <span class='qbadge'>?</span></span><b><span id='vN1Hz'>50</span> Hz</b></div>
      <div id='hN1Hz' class='help'>Erste Dr&ouml;hnfrequenz (typisch <b>45&ndash;60 Hz</b> am Sofarahmen oder an Federn).</div>
      <input type='range' id='sN1Hz' name='notch1hz' min='25' max='80' value='50' oninput='vN1Hz.innerText=this.value;updNotchBadges();drawEQ()'></div>

      <div class='row'><div class='lbl'><span class='qtitle' onclick='toggleHelp("hN1Db")'>Absenkung 1 <span class='qbadge'>?</span></span><b><span id='vN1Db'>0</span> dB</b></div>
      <div id='hN1Db' class='help'>Senkt Kerbfilter 1 um bis zu -18 dB ab. <b>0 dB = Kerbfilter 1 aus</b>.</div>
      <input type='range' id='sN1Db' name='notch1db' min='-18' max='0' value='0' oninput='vN1Db.innerText=this.value;updNotchBadges();drawEQ()'></div>

      <div class='row'><div class='lbl'><span class='qtitle' onclick='toggleHelp("hN1Q")'>Filterbreite 1 (Q-Wert) <span class='qbadge'>?</span></span><b>Q <span id='vN1Q'>3.5</span></b></div>
      <div id='hN1Q' class='help'><b>1.0&ndash;2.5:</b> Breitbandig | <b>3.5&ndash;5.0:</b> Standard | <b>6.0&ndash;10.0:</b> Sehr schmalbandig (&plusmn;1&ndash;3 Hz).</div>
      <input type='range' id='sN1Q' name='notch1q' min='1.0' max='10.0' step='0.5' value='3.5' oninput='vN1Q.innerText=parseFloat(this.value).toFixed(1);drawEQ()'></div>
    </div>

    <div id='npane2' class='npane'>
      <div class='row'><div class='lbl'><span class='qtitle' onclick='toggleHelp("hN2Hz")'>Resonanzfrequenz 2 <span class='qbadge'>?</span></span><b><span id='vN2Hz'>32</span> Hz</b></div>
      <div id='hN2Hz' class='help'>Zweite unabh&auml;ngige Dr&ouml;hnfrequenz (typisch <b>26&ndash;38 Hz</b> f&uuml;r Boden-/Estrich- oder Raummoden Richtung Nachbarwand).</div>
      <input type='range' id='sN2Hz' name='notch2hz' min='25' max='80' value='32' oninput='vN2Hz.innerText=this.value;updNotchBadges();drawEQ()'></div>

      <div class='row'><div class='lbl'><span class='qtitle' onclick='toggleHelp("hN2Db")'>Absenkung 2 <span class='qbadge'>?</span></span><b><span id='vN2Db'>0</span> dB</b></div>
      <div id='hN2Db' class='help'>Senkt Kerbfilter 2 um bis zu -18 dB ab. <b>0 dB = Kerbfilter 2 aus</b>.</div>
      <input type='range' id='sN2Db' name='notch2db' min='-18' max='0' value='0' oninput='vN2Db.innerText=this.value;updNotchBadges();drawEQ()'></div>

      <div class='row'><div class='lbl'><span class='qtitle' onclick='toggleHelp("hN2Q")'>Filterbreite 2 (Q-Wert) <span class='qbadge'>?</span></span><b>Q <span id='vN2Q'>4.0</span></b></div>
      <div id='hN2Q' class='help'><b>1.0&ndash;2.5:</b> Breitbandig | <b>3.5&ndash;5.0:</b> Standard | <b>6.0&ndash;10.0:</b> Sehr schmalbandig (&plusmn;1&ndash;3 Hz).</div>
      <input type='range' id='sN2Q' name='notch2q' min='1.0' max='10.0' step='0.5' value='4.0' oninput='vN2Q.innerText=parseFloat(this.value).toFixed(1);drawEQ()'></div>
    </div>

    <canvas id='eqCanvas' width='460' height='155'></canvas>
    <div class='legend'>
      <span><i class='leg-dot' style='background:#00bcd4;'></i>Gesamtkurve</span>
      <span><i class='leg-dot' style='background:#ff9800;'></i>Kerbfilter 1</span>
      <span><i class='leg-dot' style='background:#e040fb;'></i>Kerbfilter 2</span>
    </div>
  </div>

  <div id='delayCard' class='card' style='display:none;'>
    <h3>Audio-Delay (Line-In Time-Alignment)</h3>
    <div class='row'>
      <label><input type='checkbox' id='cDelayEn' name='delayen' value='1' onchange='updDelayLabel()'> <span class='qtitle' onclick='event.preventDefault();toggleHelp("hDelay")'>Audio-Delay aktivieren <span class='qbadge'>?</span></span></label>
      <div id='hDelay' class='help'>Nur im <b>Line-In-Betrieb</b> aktiv (0 KB RAM im Bluetooth-Modus). Verz&ouml;gert das Shaker-Signal um <b>0&ndash;120 ms</b>, damit der mechanische Schlag im Sofa exakt zeitgleich mit Subwoofer/Soundbar am H&ouml;rplatz eintrifft. Deaktivierbar per Haken oder <b>0 ms</b>.</div>
    </div>
    <div class='row'><div class='lbl'><span>Verz&ouml;gerung</span><b><span id='vDelay'>Aus (0 ms)</span></b></div>
    <input type='range' id='sDelay' name='delayms' min='0' max='120' step='1' value='0' oninput='updDelayLabel()'></div>
  </div>

  <button type='submit' id='btnSave' class='save'>Speichern &amp; Anwenden</button>
  <button type='button' class='resetbtn' onclick='openResetModal()'>Pro-Standardwerte wiederherstellen</button>
</form>

<div id='resetModal' class='modal-bg' onclick='if(event.target===this)closeResetModal()'>
  <div class='modal-box'>
    <h4>&#9888;&#65039; Alle Presets zur&uuml;cksetzen?</h4>
    <p id='resetMsg'>M&ouml;chtest du wirklich alle 4 Presets (Kino, Nacht, Musik, Gaming) und Filter-Optionen auf die Pro-Standardwerte zur&uuml;cksetzen?</p>
    <div class='modal-btns'>
      <button type='button' class='mbtn mbtn-yes' onclick='confirmReset()'>Ja</button>
      <button type='button' class='mbtn mbtn-no' onclick='closeResetModal()'>Nein</button>
      <button type='button' class='mbtn mbtn-maybe' onclick='maybeReset()'>Vielleicht</button>
    </div>
  </div>
</div>

<div class='card'>
  <div class='lbl'><span class='qtitle' onclick='toggleHelp("hTest")'>Testton- &amp; Impuls-Generator <span class='qbadge'>?</span></span><b><span id='vTest'>32</span> Hz</b></div>
  <div id='hTest' class='help'><b>Dauerton &amp; Sweep:</b> Reiner Sinus-Basston (15&ndash;80 Hz) zum Aufsp&uuml;ren von Sofa- und Raum-Resonanzen.<br><b>Bass-Kick (Impuls):</b> Schickt alle 1,5 Sek. einen kurzen 35-Hz-Explosionsimpuls durch deine Filter &ndash; ideal zum Einstellen von Limiter, Gate und Boost.</div>
  <input type='range' id='sTest' min='15' max='80' value='32' oninput='vTest.innerText=this.value;sendTest()'>
  <button type='button' id='bTone' class='tbtn' onclick='setTestMode(1)'>Dauerton</button>
  <button type='button' id='bSweep' class='tbtn' onclick='setTestMode(2)'>Auto-Sweep</button>
  <button type='button' id='bKick' class='tbtn' onclick='setTestMode(3)'>Bass-Kick (Impuls)</button>
</div>

<div class='card'>
  <div class='lbl'>
    <span class='qtitle' onclick='toggleHelp("hStat")'>Statistik (letzte 60 Min.) <span class='qbadge'>?</span></span>
    <button type='button' class='rbtn' onclick='refreshStatus(true)'>Aktualisieren</button>
  </div>
  <div id='hStat' class='help'>Zeigt die wichtigsten Kennwerte der letzten 60 Minuten ohne dauerhaftes WLAN-Polling. Orange Balken im Diagramm zeigen Minuten, in denen der Soft-Limiter eingegriffen hat.</div>
  <div class='stat-grid'>
    <div class='stat-box'><div class='stat-val' id='stPeak'>0 %</div><div class='stat-sub'>Max. Ausgangspegel</div></div>
    <div class='stat-box'><div class='stat-val' id='stLim'>0</div><div class='stat-sub'>Limiter-Eingriffe</div></div>
    <div class='stat-box'><div class='stat-val' id='stAct'>0 Min.</div><div class='stat-sub'>Aktive Spielzeit</div></div>
    <div class='stat-box'><div class='stat-val' id='stDrop'>0</div><div class='stat-sub'>BT-Abbr&uuml;che</div></div>
  </div>
  <div id='histChart' class='chart'></div>
  <div style='display:flex;justify-content:space-between;font-size:11px;color:#777;margin-top:4px;'><span>vor 60 Min.</span><span>Jetzt</span></div>
</div>

<script>
var curTestMode = 0;
var reqChain = Promise.resolve();

function apiFetch(url, opts){
  var run = function(){
    var ctrl = new AbortController();
    var tid = setTimeout(function(){ ctrl.abort(); }, 5000);
    opts = opts || {};
    opts.signal = ctrl.signal;
    opts.cache = 'no-store';
    return fetch(url, opts).then(function(r){
      clearTimeout(tid);
      document.getElementById('connWarn').classList.remove('show');
      return r.json();
    }).catch(function(err){
      clearTimeout(tid);
      document.getElementById('connWarn').classList.add('show');
      throw err;
    });
  };
  var next = reqChain.then(run, run);
  reqChain = next.catch(function(){});
  return next;
}
function toggleHelp(id){
  var el = document.getElementById(id);
  if(el) el.classList.toggle('open');
}
function selNotchTab(idx){
  document.getElementById('ntab1').className = 'ntab' + (idx===1 ? ' act1' : '');
  document.getElementById('ntab2').className = 'ntab' + (idx===2 ? ' act2' : '');
  document.getElementById('npane1').classList.toggle('open', idx===1);
  document.getElementById('npane2').classList.toggle('open', idx===2);
}
function updNotchBadges(){
  var h1 = Math.round(parseFloat(document.getElementById('sN1Hz').value));
  var d1 = Math.round(parseFloat(document.getElementById('sN1Db').value));
  var h2 = Math.round(parseFloat(document.getElementById('sN2Hz').value));
  var d2 = Math.round(parseFloat(document.getElementById('sN2Db').value));
  document.getElementById('nsub1').innerText = h1 + ' Hz \u00b7 ' + (d1 === 0 ? 'Aus' : (d1 + ' dB'));
  document.getElementById('nsub2').innerText = h2 + ' Hz \u00b7 ' + (d2 === 0 ? 'Aus' : (d2 + ' dB'));
}
function updSubH(val){
  var v = parseInt(val, 10) || 0;
  document.getElementById('vSubH').innerText = (v <= 0) ? 'Aus (0 %)' : (v + ' %');
}
function updGate(val){
  var v = parseInt(val, 10);
  document.getElementById('vGate').innerText = (v <= -65) ? 'Aus (-65 dB)' : (v + ' dB');
}
function updDelayLabel(){
  var en = document.getElementById('cDelayEn').checked;
  var ms = parseInt(document.getElementById('sDelay').value, 10) || 0;
  if(!en || ms <= 0){
    document.getElementById('vDelay').innerText = 'Aus (' + ms + ' ms)';
  } else {
    var dist = (ms * 0.343).toFixed(1).replace('.', ',');
    document.getElementById('vDelay').innerText = ms + ' ms (~' + dist + ' m)';
  }
}
function saveSettings(e){
  e.preventDefault();
  var btn = document.getElementById('btnSave');
  btn.innerText = 'Speichere...';
  var fd = new FormData(document.getElementById('cfgForm'));
  var params = new URLSearchParams();
  fd.forEach(function(v, k){ params.append(k, v); });
  apiFetch('/save', { method: 'POST', body: params })
    .then(function(d){
      loadUI(d);
      btn.classList.add('ok');
      btn.innerText = 'Gespeichert!';
      setTimeout(function(){
        btn.classList.remove('ok');
        btn.innerText = 'Speichern & Anwenden';
      }, 1500);
    })
    .catch(function(){
      btn.innerText = 'Fehler - nochmal versuchen';
    });
}
function biquadMagDb(b0,b1,b2,a1,a2,w){
  var cw = Math.cos(w), sw = Math.sin(w);
  var c2w = Math.cos(2*w), s2w = Math.sin(2*w);
  var nr = b0 + b1*cw + b2*c2w;
  var ni = -b1*sw - b2*s2w;
  var dr = 1 + a1*cw + a2*c2w;
  var di = -a1*sw - a2*s2w;
  var mag2 = (nr*nr + ni*ni) / (dr*dr + di*di);
  return 10 * Math.log10(Math.max(1e-10, mag2));
}
function calcNotchCoeffs(fs, nhz, ndb, nq){
  var A = Math.pow(10, ndb/40), wn = 2*Math.PI*nhz/fs, aln = Math.sin(wn)/(2*nq), cwn = Math.cos(wn), a0n = 1+aln/A;
  return [(1+aln*A)/a0n, (-2*cwn)/a0n, (1-aln*A)/a0n, (-2*cwn)/a0n, (1-aln/A)/a0n];
}
function drawEQ(){
  var c = document.getElementById('eqCanvas');
  if(!c) return;
  var ctx = c.getContext('2d');
  var W = c.width, H = c.height;
  ctx.clearRect(0,0,W,H);

  var fs = 44100;
  var fc = parseFloat(document.getElementById('sCut').value);
  var fsub = parseFloat(document.getElementById('sSub').value);
  var gain = parseFloat(document.getElementById('sGain').value);
  var n1hz = parseFloat(document.getElementById('sN1Hz').value);
  var n1db = parseFloat(document.getElementById('sN1Db').value);
  var n1q = parseFloat(document.getElementById('sN1Q').value);
  var n2hz = parseFloat(document.getElementById('sN2Hz').value);
  var n2db = parseFloat(document.getElementById('sN2Db').value);
  var n2q = parseFloat(document.getElementById('sN2Q').value);
  var en = document.getElementById('cEn').checked;

  function fToX(f){ return ((f - 10) / 90) * W; }
  function dbToY(db){ return ((18 - db) / 48) * H; }

  ctx.strokeStyle = '#252528';
  ctx.lineWidth = 1;
  ctx.font = '10px system-ui,sans-serif';
  ctx.fillStyle = '#666';
  var freqs = [20,30,40,50,60,70,80,90];
  for(var i=0;i<freqs.length;i++){
    var x = fToX(freqs[i]);
    ctx.beginPath(); ctx.moveTo(x,0); ctx.lineTo(x,H); ctx.stroke();
    ctx.fillText(freqs[i]+'Hz', x+2, H-4);
  }
  var dbs = [12, 0, -12, -24];
  for(var j=0;j<dbs.length;j++){
    var y = dbToY(dbs[j]);
    ctx.strokeStyle = (dbs[j]===0) ? '#3a3a3c' : '#252528';
    ctx.beginPath(); ctx.moveTo(0,y); ctx.lineTo(W,y); ctx.stroke();
    ctx.fillText((dbs[j]>0?'+':'')+dbs[j]+'dB', 4, y-2);
  }

  var qVals = [0.50979558, 0.60134489, 0.89997622, 2.56291545];
  var lpfs = [];
  for(var k=0;k<4;k++){
    var w0 = 2*Math.PI*fc/fs, al = Math.sin(w0)/(2*qVals[k]), cw = Math.cos(w0), a0 = 1+al;
    lpfs.push([((1-cw)*0.5)/a0, (1-cw)/a0, ((1-cw)*0.5)/a0, (-2*cw)/a0, (1-al)/a0]);
  }
  var wh = 2*Math.PI*fsub/fs, alh = Math.sin(wh)/(2*0.70710678), cwh = Math.cos(wh), a0h = 1+alh;
  var hpf = [((1+cwh)*0.5)/a0h, -(1+cwh)/a0h, ((1+cwh)*0.5)/a0h, (-2*cwh)/a0h, (1-alh)/a0h];

  var notch1 = calcNotchCoeffs(fs, n1hz, n1db, n1q);
  var notch2 = calcNotchCoeffs(fs, n2hz, n2db, n2q);

  ctx.save();
  ctx.setLineDash([4,3]);
  ctx.strokeStyle = '#ff9800';
  ctx.lineWidth = 1.5;
  ctx.beginPath();
  for(var px=0; px<=W; px+=2){
    var f = 10 + (px/W)*90;
    var w = 2*Math.PI*f/fs;
    var dbN1 = (Math.abs(n1db)<0.1) ? 0 : biquadMagDb(notch1[0],notch1[1],notch1[2],notch1[3],notch1[4],w);
    var yN1 = dbToY(dbN1);
    if(px===0) ctx.moveTo(px,yN1); else ctx.lineTo(px,yN1);
  }
  ctx.stroke();

  ctx.strokeStyle = '#e040fb';
  ctx.beginPath();
  for(var px=0; px<=W; px+=2){
    var f = 10 + (px/W)*90;
    var w = 2*Math.PI*f/fs;
    var dbN2 = (Math.abs(n2db)<0.1) ? 0 : biquadMagDb(notch2[0],notch2[1],notch2[2],notch2[3],notch2[4],w);
    var yN2 = dbToY(dbN2);
    if(px===0) ctx.moveTo(px,yN2); else ctx.lineTo(px,yN2);
  }
  ctx.stroke();
  ctx.restore();

  ctx.strokeStyle = en ? '#00bcd4' : '#666';
  ctx.lineWidth = 2.2;
  ctx.beginPath();
  for(var px=0; px<=W; px+=2){
    var f = 10 + (px/W)*90;
    var w = 2*Math.PI*f/fs;
    var totDb = 0;
    if(en){
      totDb += biquadMagDb(hpf[0],hpf[1],hpf[2],hpf[3],hpf[4],w);
      for(var k=0;k<4;k++) totDb += biquadMagDb(lpfs[k][0],lpfs[k][1],lpfs[k][2],lpfs[k][3],lpfs[k][4],w);
      if(Math.abs(n1db)>=0.1) totDb += biquadMagDb(notch1[0],notch1[1],notch1[2],notch1[3],notch1[4],w);
      if(Math.abs(n2db)>=0.1) totDb += biquadMagDb(notch2[0],notch2[1],notch2[2],notch2[3],notch2[4],w);
      totDb += gain;
    }
    var yT = dbToY(totDb);
    if(px===0) ctx.moveTo(px,yT); else ctx.lineTo(px,yT);
  }
  ctx.stroke();
}

function loadUI(d){
  if(d.ver) document.getElementById('fwVer').innerText = 'v' + d.ver;
  var btwb = document.getElementById('btWifiBanner');
  if(btwb) btwb.style.display = d.wifi_override ? 'flex' : 'none';
  for(var i=0;i<4;i++){
    var btn = document.getElementById('p'+i);
    if(btn) btn.classList.toggle('active', d.preset===i);
  }
  document.getElementById('sCut').value = document.getElementById('vCut').innerText = Math.round(d.cutoff);
  document.getElementById('sSub').value = document.getElementById('vSub').innerText = Math.round(d.subsonic);
  document.getElementById('sGain').value = document.getElementById('vGain').innerText = Math.round(d.gain);

  var sh = (d.subharm !== undefined) ? Math.round(d.subharm) : 0;
  document.getElementById('sSubH').value = sh;
  updSubH(sh);

  var gdb = (d.gatedb !== undefined) ? Math.round(d.gatedb) : -52;
  document.getElementById('sGate').value = gdb;
  updGate(gdb);

  var n1hz = (d.notch1hz !== undefined) ? d.notch1hz : d.notchhz;
  var n1db = (d.notch1db !== undefined) ? d.notch1db : d.notchdb;
  var n1q  = (d.notch1q  !== undefined) ? d.notch1q  : d.notchq;
  document.getElementById('sN1Hz').value = document.getElementById('vN1Hz').innerText = Math.round(n1hz);
  document.getElementById('sN1Db').value = document.getElementById('vN1Db').innerText = Math.round(n1db);
  var q1Val = n1q ? parseFloat(n1q).toFixed(1) : '3.5';
  document.getElementById('sN1Q').value = q1Val;
  document.getElementById('vN1Q').innerText = q1Val;

  var n2hz = (d.notch2hz !== undefined) ? d.notch2hz : 32;
  var n2db = (d.notch2db !== undefined) ? d.notch2db : 0;
  var n2q  = (d.notch2q  !== undefined) ? d.notch2q  : 4.0;
  document.getElementById('sN2Hz').value = document.getElementById('vN2Hz').innerText = Math.round(n2hz);
  document.getElementById('sN2Db').value = document.getElementById('vN2Db').innerText = Math.round(n2db);
  var q2Val = n2q ? parseFloat(n2q).toFixed(1) : '4.0';
  document.getElementById('sN2Q').value = q2Val;
  document.getElementById('vN2Q').innerText = q2Val;
  updNotchBadges();

  document.getElementById('sLim').value = document.getElementById('vLim').innerText = d.limiter;
  document.getElementById('cEn').checked = d.en;

  var dCard = document.getElementById('delayCard');
  if(dCard){
    var isLineIn = (d.inmode === 1 || d.inmode === 2);
    dCard.style.display = isLineIn ? 'block' : 'none';
    if(d.delay_en !== undefined) document.getElementById('cDelayEn').checked = !!d.delay_en;
    if(d.delay_ms !== undefined) document.getElementById('sDelay').value = d.delay_ms;
    updDelayLabel();
  }

  var ll = document.getElementById('logLink');
  if(ll){
    if(d.has_crash){
      ll.classList.add('warn');
      ll.innerHTML = '&#128220; System-Log (!)';
    } else {
      ll.classList.remove('warn');
      ll.innerHTML = '&#128220; System-Log';
    }
  }

  if(d.max_peak !== undefined){
    document.getElementById('stPeak').innerText = d.max_peak + ' %';
    document.getElementById('stLim').innerText = d.limit_hits;
    document.getElementById('stAct').innerText = d.active_mins + ' Min.';
    document.getElementById('stDrop').innerText = d.bt_drops;
  }
  if(d.hist && d.hist_lim){
    var html = '';
    for(var i=0;i<d.hist.length;i++){
      var v = d.hist[i];
      var cls = v===0 ? 'bar empty' : (d.hist_lim[i]>0 ? 'bar lim' : 'bar');
      var h = v===0 ? 4 : Math.max(8, Math.round(v*0.44));
      html += '<div class="' + cls + '" style="height:' + h + 'px" title="' + v + '%"></div>';
    }
    document.getElementById('histChart').innerHTML = html;
  }
  var ip = d.ip || window.location.hostname;
  document.getElementById('directIp').innerText = ip;
  var dev = (d.bt_name && d.bt_name.length > 0) ? d.bt_name : 'BT-Ger&auml;t';
  var ramInfo = '';
  if(d.heap_kb !== undefined){
    var rCls = (d.heap_kb >= 34) ? 'ram-ok' : ((d.heap_kb >= 24) ? 'ram-warn' : 'ram-crit');
    ramInfo = ' | RAM: <span class="' + rCls + '">' + d.heap_kb + ' KB</span> frei';
  }
  var timeInfo = (d.time_str && d.time_str.length > 0) ? (' | ' + d.time_str) : '';
  var srcInfo = '';
  if(d.inmode === 1) srcInfo = ' | Line-In (ADC)';
  else if(d.inmode === 2) srcInfo = ' | Line-In (PCM1808)';
  else srcInfo = d.bt_conn ? (' | ' + dev + ' (' + (d.sr/1000).toFixed(1) + ' kHz)') : ' | BT getrennt';

  document.getElementById('ipDisp').innerHTML = ip + srcInfo + ramInfo + timeInfo;
  drawEQ();
}
function switchToBtOnly(){
  if(!confirm('WLAN deaktivieren und in den stabilen BT-Only Modus (blaue LED an) wechseln?')) return;
  apiFetch('/api/btonly', { method: 'POST' }).then(function(){
    document.getElementById('btWifiBanner').innerHTML = '<b>&#9989; Wechsel zu BT-Only...</b> WLAN wird abgeschaltet, blaue LED leuchtet dauerhaft.';
  }).catch(function(){});
}
function refreshStatus(full){
  var url = full ? '/api/status?full=1' : '/api/status';
  apiFetch(url).then(loadUI);
}
function setPreset(id){ apiFetch('/api/preset?id='+id).then(loadUI); }
function setTestMode(m){
  curTestMode = (curTestMode === m) ? 0 : m;
  sendTest();
}
function sendTest(){
  document.getElementById('bTone').classList.toggle('on', curTestMode === 1);
  document.getElementById('bSweep').classList.toggle('on', curTestMode === 2);
  document.getElementById('bKick').classList.toggle('on', curTestMode === 3);
  apiFetch('/api/test?mode=' + curTestMode + '&hz=' + document.getElementById('sTest').value);
}
function openResetModal(){
  document.getElementById('resetMsg').innerHTML = 'M&ouml;chtest du wirklich alle 4 Presets (Kino, Nacht, Musik, Gaming) und Filter-Optionen auf die Pro-Standardwerte zur&uuml;cksetzen?';
  document.getElementById('resetModal').classList.add('open');
}
function closeResetModal(){
  document.getElementById('resetModal').classList.remove('open');
}
function maybeReset(){
  document.getElementById('resetMsg').innerHTML = 'Unentschlossen? Tipp: Notiere dir deine aktuellen Werte kurz &ndash; oder klicke auf <b>Nein</b>, um alles so zu lassen, wie es ist.';
}
function confirmReset(){
  apiFetch('/api/reset').then(function(d){
    loadUI(d);
    closeResetModal();
  });
}
updNotchBadges();
drawEQ();
setTimeout(function(){ refreshStatus(true); }, 60);
</script></body></html>
'@

    # ==========================================================
    # 2. EINSTELLUNGSSEITE (/settings) - Hardware, WLAN, HA, Sprache, Reboot
    # ==========================================================
    $SettingsHtml = @'
<!DOCTYPE html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>
<title>Shaker DSP - Einstellungen</title><style>
body{font-family:system-ui,sans-serif;background:#111;color:#eee;max-width:520px;margin:15px auto;padding:12px;}
.card{background:#1c1c1e;padding:16px;border-radius:12px;margin-bottom:12px;border:1px solid #2c2c2e;}
h2{margin:0 0 12px 0;font-size:19px;display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;}
h3{margin:0 0 12px 0;font-size:16px;color:#00bcd4;}
.verpill{font-size:11px;padding:2px 7px;border-radius:6px;background:#252528;color:#00bcd4;border:1px solid #3a3a3c;vertical-align:middle;}
.navlink{display:inline-flex;align-items:center;gap:5px;padding:6px 10px;border-radius:8px;background:#252528;border:1px solid #3a3a3c;color:#00bcd4;text-decoration:none;font-size:12.5px;font-weight:600;}
.row{margin-bottom:14px;}
.row:last-child{margin-bottom:0;}
.lbl{display:flex;justify-content:space-between;align-items:center;font-size:14px;margin-bottom:4px;}
.qtitle{cursor:pointer;display:inline-flex;align-items:center;gap:6px;user-select:none;}
.qbadge{display:inline-block;width:17px;height:17px;line-height:17px;text-align:center;border-radius:50%;background:#333;color:#00bcd4;font-size:11px;font-weight:bold;}
.rbadge{display:inline-block;padding:2px 6px;border-radius:5px;background:rgba(255,152,0,0.16);color:#ffb74d;border:1px solid rgba(255,152,0,0.45);font-size:10.5px;font-weight:700;vertical-align:middle;}
.help{display:none;background:#252528;color:#bbb;font-size:12.5px;line-height:1.45;padding:8px 10px;border-radius:8px;margin:5px 0 8px 0;border-left:3px solid #00bcd4;}
.help.open{display:block;}
select.sel,input.txt{width:100%;box-sizing:border-box;padding:9px 10px;border-radius:8px;background:#252528;color:#fff;border:1px solid #3a3a3c;font-size:13.5px;margin-top:4px;}
.wifi-grid{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-bottom:12px;}
.wbox{background:#141416;padding:8px 10px;border-radius:8px;border:1px solid #2c2c2e;}
.wval{font-size:13.5px;font-weight:700;color:#00bcd4;word-break:break-all;}
.wsub{font-size:11px;color:#888;}
.ap-banner{background:#16262e;border:1px solid #00bcd4;border-radius:8px;padding:9px 10px;font-size:12.5px;color:#b2ebf2;margin-top:8px;line-height:1.45;}
.bt-pill{display:inline-block;padding:4px 9px;border-radius:7px;background:#141416;border:1px solid #2c2c2e;font-size:12px;color:#80deea;margin-bottom:10px;}
.rb-notice{display:none;background:rgba(255,152,0,0.14);border:1px solid #ff9800;border-radius:8px;padding:9px 11px;font-size:12.5px;color:#ffcc80;margin-bottom:10px;line-height:1.4;font-weight:600;}
.rb-notice.show{display:block;}
button.save{width:100%;padding:12px;background:#00bcd4;color:#000;border:none;border-radius:8px;font-size:15.5px;font-weight:bold;cursor:pointer;margin-bottom:10px;transition:background 0.2s;}
button.save.reboot{background:#ff9800;color:#000;}
button.save.ok{background:#00e676;}
button.rebootbtn{width:100%;padding:11px;background:#2c2c2e;color:#ffb74d;border:1px solid #664d19;border-radius:8px;font-size:14.5px;font-weight:700;cursor:pointer;margin-bottom:12px;}
.tbtn{padding:8px 10px;border-radius:8px;border:none;font-weight:bold;cursor:pointer;background:#3a3a3c;color:#fff;margin-top:6px;font-size:13px;}
.bak-grid{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-top:8px;}
.bbtn{padding:10px 8px;border-radius:8px;border:1px solid #3a3a3c;background:#252528;color:#00bcd4;font-weight:700;font-size:13px;cursor:pointer;text-align:center;}
.bbtn.ok{background:#00e676;color:#000;border-color:#00e676;}
.bbtn.rest{color:#ffb74d;border-color:#664d19;}
input[type=file].finput{width:100%;box-sizing:border-box;padding:8px;border-radius:8px;background:#141416;color:#ccc;border:1px dashed #3a3a3c;font-size:12.5px;margin-top:8px;}
details summary{cursor:pointer;font-weight:bold;color:#00bcd4;user-select:none;}
pre{background:#111;padding:10px;border-radius:8px;overflow-x:auto;font-size:12px;color:#a5d6a7;border:1px solid #333;}
table.ptbl{width:100%;border-collapse:collapse;font-size:12px;margin-top:8px;}
table.ptbl th,table.ptbl td{border:1px solid #2c2c2e;padding:6px;text-align:left;}
table.ptbl th{background:#252528;color:#00bcd4;}
.modal-bg{display:none;position:fixed;inset:0;background:rgba(0,0,0,0.78);z-index:999;align-items:center;justify-content:center;padding:16px;}
.modal-bg.open{display:flex;}
.modal-box{background:#1c1c1e;border:1px solid #3a3a3c;border-radius:14px;padding:18px;max-width:350px;width:100%;text-align:center;}
.modal-box h4{margin:0 0 8px 0;color:#ffb74d;font-size:17px;}
.modal-box p{margin:0 0 16px 0;font-size:13.5px;color:#ccc;line-height:1.45;}
.modal-btns{display:grid;grid-template-columns:1fr 1fr;gap:8px;}
.mbtn{padding:10px;border-radius:8px;border:none;font-weight:bold;cursor:pointer;font-size:13.5px;}
</style></head><body>
<h2>
  <span>&#9881;&#65039; Einstellungen <span id='fwVer' class='verpill'>v2.0.0</span></span>
  <a class='navlink' href='/'>&larr; Zur&uuml;ck</a>
</h2>

<form id='sysForm' onsubmit='saveSysSettings(event)' oninput='updateRebootState()' onchange='updateRebootState()'>
  <div class='card'>
    <h3>Audio-Ein- &amp; Ausgang</h3>
    <div class='row'>
      <div class='lbl'><span class='qtitle' onclick='toggleHelp("hIn")'>Audio-Eingang (Quelle) <span class='qbadge'>?</span></span><span class='rbadge'>&#8635; Neustart</span></div>
      <div id='hIn' class='help'>
        <b>Bluetooth A2DP:</b> Kabellos vom TV/PC (belegt ca. 120 KB RAM).<br>
        <b>Line-In Interner ADC (GPIO 34):</b> Sofort nutzbar per Klinkenbuchse mit 1,65V-Spannungsteiler! Deaktiviert BT komplett (&rarr; <b>&gt;155 KB RAM frei</b>, &lt;3 ms Latenz + Audio-Delay verf&uuml;gbar).<br>
        <b>Line-In PCM1808 I2S-ADC:</b> F&uuml;r externen 24-Bit Stereo I2S-ADC (ebenfalls ohne BT + Audio-Delay verf&uuml;gbar).<br>
        <i>Startet den ESP32 beim Speichern automatisch neu.</i>
      </div>
      <select id='sInMode' name='inmode' class='sel' onchange='toggleBtCard()'>
        <option value='0'>Bluetooth A2DP (Wireless)</option>
        <option value='1'>Line-In: Interner ADC (GPIO 34, BT aus)</option>
        <option value='2'>Line-In: Externer PCM1808 I2S (BT aus)</option>
      </select>
    </div>

    <div class='row'>
      <div class='lbl'><span class='qtitle' onclick='toggleHelp("hOut")'>Audio-Ausgang (DAC) <span class='qbadge'>?</span></span><span class='rbadge'>&#8635; Neustart</span></div>
      <div id='hOut' class='help'>
        <b>Interner 8-Bit DAC:</b> Direkter Analog-Ausgang an GPIO 25 / 26.<br>
        <b>Externer PCM5102A I2S-DAC:</b> Rauschfreier 24-Bit Klinken-DAC ohne Einschalt-Klicken.<br>
        <i>Startet den ESP32 beim Speichern automatisch neu.</i>
      </div>
      <select id='sOutMode' name='outmode' class='sel'>
        <option value='0'>Interner ESP32 DAC (GPIO 25/26)</option>
        <option value='1'>Externer PCM5102A I2S-DAC (Klinke)</option>
      </select>
    </div>

    <div class='row'>
      <div class='lbl'>
        <label><input type='checkbox' id='cKa' name='kaen' value='1' checked> <span class='qtitle' onclick='event.preventDefault();toggleHelp("hKa")'>I2S Ruhespannung halten (0 KB RAM) <span class='qbadge'>?</span></span></label>
        <span class='rbadge'>&#8635; Neustart</span>
      </div>
      <div id='hKa' class='help'>Nutzt den hardwareseitigen I2S-DMA-Auto-Clear des ESP32 (0 KB RAM, 0 % CPU). H&auml;lt den DAC in der Pause auf exakter Ruhespannung gegen Brummen. <i>Startet den ESP32 beim Speichern automatisch neu.</i></div>
    </div>
  </div>

  <div id='btCard' class='card'>
    <h3>Bluetooth-Einstellungen</h3>
    <div id='btLiveState' class='bt-pill'>Status: L&auml;dt...</div>

    <div class='row'>
      <div class='lbl'><span class='qtitle' onclick='toggleHelp("hBtName")'>Bluetooth-Ger&auml;tename <span class='qbadge'>?</span></span><span class='rbadge'>&#8635; Neustart</span></div>
      <div id='hBtName' class='help'>Unter diesem Namen erscheint der ESP32 in den Bluetooth-Einstellungen deines Fernsehers, PCs oder Smartphones (Standard: <b>Shaker-DSP</b>). <i>Startet den ESP32 beim Speichern automatisch neu.</i></div>
      <input type='text' id='iBtName' name='btdev' class='txt' maxlength='30' placeholder='Shaker-DSP'>
    </div>

    <div class='row'>
      <label><input type='checkbox' id='cBtAuto' name='btauto' value='1' checked> <span class='qtitle' onclick='event.preventDefault();toggleHelp("hBtAuto")'>Automatischer Reconnect <span class='qbadge'>?</span></span></label>
      <div id='hBtAuto' class='help'>Verbindet sich nach dem Einschalten oder einer kurzen Trennung automatisch wieder mit dem zuletzt gekoppelten Zuspieler.</div>
    </div>

    <div class='row'>
      <div class='lbl'><span class='qtitle' onclick='toggleHelp("hBtPwr")'>Bluetooth Sendeleistung <span class='qbadge'>?</span></span></div>
      <div id='hBtPwr' class='help'>Steuert die Funkleistung des Classic-Bluetooth-Moduls. Weniger Leistung spart Strom und reduziert Funk-St&ouml;rungen zum WLAN auf demselben Chip.</div>
      <select id='sBtPwr' name='btpwr' class='sel'>
        <option value='4'>Niedrig (0 dBm &ndash; im selben Raum)</option>
        <option value='5'>Standard (+3 dBm &ndash; empfohlen)</option>
        <option value='6'>Hoch (+6 dBm)</option>
        <option value='7'>Maximum (+9 dBm)</option>
      </select>
    </div>
  </div>

  <div class='card'>
    <h3>WLAN, Fallback-AP &amp; Sendeleistung</h3>
    <div class='wifi-grid'>
      <div class='wbox'><div class='wval' id='wSsid'>--</div><div class='wsub' id='wModeSub'>Aktives Netzwerk</div></div>
      <div class='wbox'><div class='wval' id='wIp'>--</div><div class='wsub'>Aktuelle IP-Adresse</div></div>
      <div class='wbox'><div class='wval' id='wRssi'>--</div><div class='wsub'>Signalst&auml;rke (RSSI)</div></div>
      <div class='wbox'><div class='wval' id='wMac'>--</div><div class='wsub'>MAC-Adresse</div></div>
    </div>

    <div class='row'>
      <div class='lbl'><span class='qtitle' onclick='toggleHelp("hWifiPwr")'>WLAN Sendeleistung (Wi-Fi TX Power) <span class='qbadge'>?</span></span></div>
      <div id='hWifiPwr' class='help'>Steuert die Funkleistung des WLAN-Moduls. Bei gr&ouml;&szlig;erer Entfernung zum Router <b>17 bis 19.5 dBm</b> w&auml;hlen; direkt neben dem Router gen&uuml;gen <b>11 bis 15 dBm</b>.</div>
      <select id='sWifiPwr' name='wifipwr' class='sel'>
        <option value='34'>Minimal (8.5 dBm &ndash; direkt neben Router)</option>
        <option value='44'>Niedrig (11 dBm)</option>
        <option value='52'>Mittel (13 dBm)</option>
        <option value='60'>Hoch (15 dBm)</option>
        <option value='68'>Sehr hoch (17 dBm)</option>
        <option value='78'>Maximum (19.5 dBm &ndash; Standard)</option>
      </select>
    </div>

    <div class='row'>
      <div class='lbl'><span class='qtitle' onclick='toggleHelp("hWifi")'>Heim-WLAN Zugangsdaten <span class='qbadge'>?</span></span><span class='rbadge'>&#8635; Neustart</span></div>
      <div id='hWifi' class='help'>Leer lassen, um das aktuell gespeicherte WLAN beizubehalten. <i>Bei &Auml;nderung startet der ESP32 nach dem Speichern automatisch neu.</i></div>
      <input type='text' id='iSsid' name='ssid' class='txt' placeholder='Neuer WLAN-Name (SSID) - leer = unver&auml;ndert' autocomplete='off'>
      <input type='password' id='iPass' name='pass' class='txt' style='margin-top:8px;' placeholder='Neues WLAN-Passwort (leer = unver&auml;ndert)' autocomplete='new-password'>
    </div>

    <div class='row'>
      <label><input type='checkbox' id='cApEn' name='apen' value='1' checked> <span class='qtitle' onclick='event.preventDefault();toggleHelp("hAp")'>Fallback WLAN-Access-Point aktivieren <span class='qbadge'>?</span></span></label>
      <div id='hAp' class='help'>Wenn das Heim-WLAN nach 12 Sekunden nicht erreichbar ist, spannt der ESP32 automatisch ein eigenes Setup-WLAN auf (<b>192.168.4.1</b>), damit du ihn jederzeit ohne Neuflashen konfigurieren kannst.</div>
      <input type='text' id='iApSsid' name='apssid' class='txt' placeholder='AP-Name (z.B. Shaker-DSP-Setup)'>
      <input type='text' id='iApPass' name='appass' class='txt' style='margin-top:8px;' placeholder='AP-Passwort (mind. 8 Zeichen)'>
      <div class='ap-banner'>Notfall-Zugang im AP-Modus: WLAN <b>Shaker-DSP-Setup</b> verbinden &rarr; Browser &ouml;ffnet automatisch <b>http://192.168.4.1</b></div>
    </div>
  </div>

  <div class='card'>
    <h3>Sprache &amp; Konfigurations-Backup</h3>
    <div class='row'>
      <div class='lbl'><span>Oberfl&auml;chen-Sprache</span></div>
      <select id='sLang' name='lang' class='sel'>
        <option value='de'>Deutsch (Standard)</option>
        <option value='en'>English (Vorbereitet)</option>
      </select>
    </div>

    <div class='row'>
      <div class='lbl'><span class='qtitle' onclick='toggleHelp("hBak")'>Sicherung &amp; Wiederherstellung (.ini) <span class='qbadge'>?</span></span></div>
      <div id='hBak' class='help'>Exportiert alle 4 Presets (inkl. Dual-Notch, Sub-Harmonic, Gate), Line-In-Delay, Audio-Routing, Bluetooth- und WLAN-Einstellungen als kompakte <b>.ini-Datei</b> (0 KB RAM auf dem ESP32!).</div>
      <div class='bak-grid'>
        <button type='button' id='btnBackup' class='bbtn' onclick='downloadBackup()'>&#11015;&#65039; Backup (.ini)</button>
        <button type='button' id='btnRestore' class='bbtn rest' onclick='restoreBackup()'>&#11014;&#65039; Restore (.ini)</button>
      </div>
      <input type='file' id='iniFile' class='finput' accept='.ini,.txt'>
      <div id='bakStatus' style='font-size:12px;color:#888;margin-top:6px;'></div>
    </div>
  </div>

  <div id='rebootNotice' class='rb-notice'>&#8635; Ge&auml;nderte Einstellung erfordert einen Neustart &ndash; der ESP32 startet nach dem Klick auf Speichern automatisch neu.</div>
  <button type='submit' id='btnSave' class='save'>Einstellungen speichern</button>
</form>

<button type='button' class='rebootbtn' onclick='openRebootModal()'>&#128260; ESP32 jetzt neu starten</button>

<div class='card'><details>
  <summary>Pinbelegung (PCM5102A DAC &amp; PCM1808 I2S-ADC)</summary>
  <table class='ptbl'>
    <tr><th>Signal</th><th>ESP32 Pin</th><th>PCM5102A (DAC)</th><th>PCM1808 (ADC)</th></tr>
    <tr><td>BCK (Bit-Clock)</td><td><b>GPIO 26</b></td><td>BCK</td><td>BCK</td></tr>
    <tr><td>LRCK (Word-Sel)</td><td><b>GPIO 25</b></td><td>LCK</td><td>LRC</td></tr>
    <tr><td>DOUT (Audio Out)</td><td><b>GPIO 22</b></td><td>DIN</td><td>&ndash;</td></tr>
    <tr><td>DIN (Audio In)</td><td><b>GPIO 33</b></td><td>&ndash;</td><td>OUT</td></tr>
    <tr><td>MCLK (Sys-Clock)</td><td><b>GPIO 0</b></td><td>SCK &rarr; GND</td><td>SCK</td></tr>
  </table>
</details></div>

<div class='card'><details>
  <summary>Home Assistant Integration (Anleitung &amp; YAML)</summary>
  <p style='font-size:13px;color:#ccc;line-height:1.45;'>
    1. Gib dem ESP32 in deinem Router eine feste IP-Adresse.<br>
    2. F&uuml;ge folgenden Block in deine <code>configuration.yaml</code> ein und lade die REST-Entit&auml;ten neu:
  </p>
  <pre id='haYaml'></pre>
  <button type='button' class='tbtn' onclick='copyHa()'>YAML kopieren</button>
</details></div>

<div id='rebootModal' class='modal-bg' onclick='if(event.target===this)closeRebootModal()'>
  <div class='modal-box'>
    <h4>&#128260; ESP32 neu starten?</h4>
    <p>Der ESP32 wird f&uuml;r ca. 3 Sekunden neu gestartet. Laufende Bluetooth- oder Audio-Verbindungen werden kurz getrennt.</p>
    <div class='modal-btns'>
      <button type='button' class='mbtn' style='background:#ff9800;color:#000;' onclick='confirmReboot()'>Neu starten</button>
      <button type='button' class='mbtn' style='background:#3a3a3c;color:#fff;' onclick='closeRebootModal()'>Abbrechen</button>
    </div>
  </div>
</div>

<script>
function toggleHelp(id){
  var el = document.getElementById(id);
  if(el) el.classList.toggle('open');
}
var origCfg = { inmode:'0', outmode:'0', kaen:true, btdev:'Shaker-DSP', apActive:false };
function updateRebootState(){
  var inChg = document.getElementById('sInMode').value !== origCfg.inmode;
  var outChg = document.getElementById('sOutMode').value !== origCfg.outmode;
  var kaChg = document.getElementById('cKa').checked !== origCfg.kaen;
  var btChg = document.getElementById('iBtName').value.trim() !== '' && document.getElementById('iBtName').value.trim() !== origCfg.btdev;
  var wifiChg = document.getElementById('iSsid').value.trim() !== '' || (origCfg.apActive && document.getElementById('iPass').value !== '');
  var needRb = inChg || outChg || kaChg || btChg || wifiChg;
  var notice = document.getElementById('rebootNotice');
  var btn = document.getElementById('btnSave');
  if(needRb){
    notice.classList.add('show');
    btn.classList.add('reboot');
    btn.innerText = 'Speichern & ESP32 neu starten';
  } else {
    notice.classList.remove('show');
    btn.classList.remove('reboot');
    btn.innerText = 'Einstellungen speichern';
  }
}
function toggleBtCard(){
  var m = document.getElementById('sInMode').value;
  document.getElementById('btCard').style.display = (m === '0') ? 'block' : 'none';
}
function loadSys(){
  fetch('/api/sysinfo', {cache:'no-store'}).then(function(r){return r.json();}).then(function(d){
    if(d.ver) document.getElementById('fwVer').innerText = 'v' + d.ver;
    document.getElementById('sInMode').value = String(d.inmode);
    document.getElementById('sOutMode').value = String(d.outmode);
    document.getElementById('cKa').checked = d.ka_en;
    toggleBtCard();

    if(d.bt_dev) document.getElementById('iBtName').value = d.bt_dev;
    origCfg = {
      inmode: String(d.inmode),
      outmode: String(d.outmode),
      kaen: !!d.ka_en,
      btdev: (d.bt_dev || 'Shaker-DSP').trim(),
      apActive: !!d.ap_active
    };
    updateRebootState();
    document.getElementById('cBtAuto').checked = (d.bt_auto !== false);
    if(d.bt_pwr !== undefined) document.getElementById('sBtPwr').value = String(d.bt_pwr);
    var btPill = document.getElementById('btLiveState');
    if(d.bt_conn){
      btPill.style.color = '#00e676';
      btPill.innerText = 'Status: Verbunden' + (d.bt_peer ? ' (' + d.bt_peer + ')' : '');
    } else {
      btPill.style.color = '#80deea';
      btPill.innerText = 'Status: Bereit (sichtbar als ' + (d.bt_dev || 'Shaker-DSP') + ')';
    }

    if(d.wifi_pwr !== undefined) document.getElementById('sWifiPwr').value = String(d.wifi_pwr);
    document.getElementById('cApEn').checked = (d.ap_en !== false);
    if(d.ap_ssid) document.getElementById('iApSsid').value = d.ap_ssid;
    if(d.ap_pass) document.getElementById('iApPass').value = d.ap_pass;
    if(d.lang) document.getElementById('sLang').value = d.lang;

    if(d.ap_active){
      document.getElementById('wSsid').innerText = (d.ap_ssid || 'Shaker-DSP-Setup') + ' (AP)';
      document.getElementById('wModeSub').innerText = 'Fallback-AP aktiv!';
      document.getElementById('wIp').innerText = '192.168.4.1';
      document.getElementById('wRssi').innerText = 'AP-Modus';
    } else {
      document.getElementById('wSsid').innerText = d.ssid || '--';
      document.getElementById('wModeSub').innerText = 'Aktives Netzwerk (STA)';
      document.getElementById('wIp').innerText = d.ip || '--';
      var rssi = d.rssi;
      var q = (rssi >= -65) ? 'Gut' : ((rssi >= -77) ? 'Mittel' : 'Schwach');
      document.getElementById('wRssi').innerText = rssi + ' dBm (' + q + ')';
    }
    document.getElementById('wMac').innerText = d.mac || '--';

    var ip = d.ap_active ? '192.168.4.1' : (d.ip || window.location.hostname);
    document.getElementById('haYaml').innerText =
      'rest_command:\n' +
      '  shaker_preset_kino:\n' +
      '    url: "http://' + ip + '/api/preset?id=1"\n' +
      '    method: get\n' +
      '  shaker_preset_nacht:\n' +
      '    url: "http://' + ip + '/api/preset?id=2"\n' +
      '    method: get\n' +
      '  shaker_preset_musik:\n' +
      '    url: "http://' + ip + '/api/preset?id=3"\n' +
      '    method: get\n' +
      '  shaker_preset_gaming:\n' +
      '    url: "http://' + ip + '/api/preset?id=4"\n' +
      '    method: get\n\n' +
      'sensor:\n' +
      '  - platform: rest\n' +
      '    name: "Shaker DSP Status"\n' +
      '    unique_id: shaker_dsp_status\n' +
      '    resource: "http://' + ip + '/api/status"\n' +
      '    scan_interval: 30\n' +
      '    value_template: "{{ value_json.preset_name }}"';
  });
}
function waitForRebootAndGoHome(){
  var tries = 0;
  var poll = setInterval(function(){
    tries++;
    fetch('/api/status', {cache:'no-store'})
      .then(function(r){ if(r.ok){ clearInterval(poll); location.href = '/'; } })
      .catch(function(){});
    if(tries >= 12){ clearInterval(poll); location.href = '/'; }
  }, 500);
}
function saveSysSettings(e){
  e.preventDefault();
  var btn = document.getElementById('btnSave');
  btn.disabled = true;
  btn.innerText = 'Speichere...';
  var fd = new FormData(document.getElementById('sysForm'));
  var params = new URLSearchParams();
  fd.forEach(function(v, k){ params.append(k, v); });
  fetch('/api/syssave', { method: 'POST', body: params, cache: 'no-store' })
    .then(function(r){ return r.json(); })
    .then(function(d){
      if(d.ok === false){
        btn.disabled = false;
        btn.innerText = d.err || 'Fehler beim Speichern';
        setTimeout(function(){ updateRebootState(); }, 2500);
        return;
      }
      if(d.reboot){
        btn.classList.add('reboot');
        btn.innerText = 'Gespeichert! ESP32 startet neu...';
        setTimeout(waitForRebootAndGoHome, 2200);
        return;
      }
      btn.disabled = false;
      btn.classList.remove('reboot');
      btn.classList.add('ok');
      btn.innerText = 'Gespeichert!';
      setTimeout(function(){
        btn.classList.remove('ok');
        loadSys();
      }, 1400);
    })
    .catch(function(){
      btn.disabled = false;
      btn.innerText = 'Fehler - nochmal versuchen';
    });
}
function copyHa(){
  var txt = document.getElementById('haYaml').innerText;
  var ta = document.createElement('textarea');
  ta.value = txt; document.body.appendChild(ta); ta.select();
  document.execCommand('copy'); document.body.removeChild(ta);
  alert('Home Assistant YAML kopiert!');
}
function openRebootModal(){ document.getElementById('rebootModal').classList.add('open'); }
function closeRebootModal(){ document.getElementById('rebootModal').classList.remove('open'); }
function confirmReboot(){
  closeRebootModal();
  var btn = document.querySelector('.rebootbtn');
  btn.innerText = 'Neustart l\u00e4uft...';
  fetch('/api/reboot', { method: 'POST', cache: 'no-store' }).finally(function(){
    setTimeout(function(){ location.href = '/'; }, 3500);
  });
}
function downloadBackup(){
  var btn = document.getElementById('btnBackup');
  var st = document.getElementById('bakStatus');
  btn.innerText = 'Erstelle...';
  fetch('/api/backup', {cache:'no-store'})
    .then(function(r){
      if(!r.ok) throw new Error('HTTP ' + r.status);
      return r.text();
    })
    .then(function(txt){
      var blob = new Blob([txt], {type:'text/plain;charset=utf-8'});
      var url = URL.createObjectURL(blob);
      var a = document.createElement('a');
      a.href = url;
      a.download = 'shaker-dsp-backup.ini';
      document.body.appendChild(a);
      a.click();
      document.body.removeChild(a);
      setTimeout(function(){ URL.revokeObjectURL(url); }, 1000);
      btn.classList.add('ok');
      btn.innerText = 'Gespeichert!';
      st.style.color = '#00e676';
      st.innerText = 'Backup-Datei shaker-dsp-backup.ini wurde heruntergeladen.';
      setTimeout(function(){
        btn.classList.remove('ok');
        btn.innerHTML = '&#11015;&#65039; Backup (.ini)';
      }, 2000);
    })
    .catch(function(){
      btn.innerHTML = '&#11015;&#65039; Backup (.ini)';
      st.style.color = '#ff5252';
      st.innerText = 'Fehler beim Erstellen des Backups.';
    });
}
function restoreBackup(){
  var inp = document.getElementById('iniFile');
  var btn = document.getElementById('btnRestore');
  var st = document.getElementById('bakStatus');
  if(!inp.files || inp.files.length === 0){
    st.style.color = '#ffb74d';
    st.innerText = 'Bitte zuerst oben eine .ini-Backup-Datei ausw\u00e4hlen.';
    return;
  }
  var file = inp.files[0];
  var reader = new FileReader();
  reader.onload = function(ev){
    var content = ev.target.result || '';
    if(content.indexOf('[system]') === -1 && content.indexOf('[preset_1]') === -1){
      st.style.color = '#ff5252';
      st.innerText = 'Ung\u00fcltige Datei: Keine Shaker-DSP INI-Sektionen gefunden.';
      return;
    }
    btn.innerText = 'Lade hoch...';
    fetch('/api/restore', {
      method: 'POST',
      headers: {'Content-Type': 'text/plain;charset=utf-8'},
      body: content,
      cache: 'no-store'
    })
    .then(function(r){ return r.json(); })
    .then(function(d){
      if(d.ok){
        btn.classList.add('ok');
        btn.innerText = 'Wiederhergestellt!';
        st.style.color = '#00e676';
        st.innerText = 'Backup erfolgreich eingespielt (' + (d.keys || 0) + ' Werte). ESP32 startet neu...';
        setTimeout(function(){ location.href = '/'; }, 4000);
      } else {
        btn.innerHTML = '&#11014;&#65039; Restore (.ini)';
        st.style.color = '#ff5252';
        st.innerText = d.err || 'Fehler beim Wiederherstellen.';
      }
    })
    .catch(function(){
      btn.innerHTML = '&#11014;&#65039; Restore (.ini)';
      st.style.color = '#ff5252';
      st.innerText = 'Verbindungsfehler beim Hochladen.';
    });
  };
  reader.readAsText(file, 'UTF-8');
}
loadSys();
</script></body></html>
'@

    # ==========================================================
    # 3. SYSTEM-LOG SEITE (/logs) - Crash-Telemetrie & RAM/CPU
    # ==========================================================
    $LogsHtml = @'
<!DOCTYPE html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>
<title>Shaker DSP - System-Log</title><style>
body{font-family:system-ui,sans-serif;background:#111;color:#eee;max-width:560px;margin:15px auto;padding:12px;}
.card{background:#1c1c1e;padding:16px;border-radius:12px;margin-bottom:12px;border:1px solid #2c2c2e;}
h2{margin:0 0 12px 0;font-size:19px;display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;}
h3{margin:0 0 12px 0;font-size:16px;color:#00bcd4;}
.verpill{font-size:11.5px;padding:2px 8px;border-radius:6px;background:#00bcd4;color:#000;font-weight:700;vertical-align:middle;}
.navlink{display:inline-flex;align-items:center;padding:5px 10px;border-radius:8px;background:#252528;border:1px solid #3a3a3c;color:#00bcd4;text-decoration:none;font-size:12.5px;font-weight:600;}
.hw-row{margin-bottom:12px;}
.hw-row:last-child{margin-bottom:0;}
.hw-lbl{display:flex;justify-content:space-between;font-size:13px;margin-bottom:4px;}
.bar-bg{width:100%;height:10px;background:#111;border-radius:6px;overflow:hidden;border:1px solid #2c2c2e;}
.bar-fill{height:100%;background:#00e676;transition:width 0.3s,background 0.3s;}
.bar-fill.warn{background:#ff9800;}
.bar-fill.crit{background:#ff5252;}
.hw-sub{font-size:11.5px;color:#888;margin-top:3px;}
.filters{display:grid;grid-template-columns:repeat(4,1fr);gap:6px;margin-bottom:10px;}
.fbtn{padding:8px 4px;border-radius:8px;border:1px solid #3a3a3c;background:#252528;color:#ddd;font-size:12px;font-weight:600;cursor:pointer;}
.fbtn.active{border-color:#00bcd4;background:#00bcd4;color:#000;}
.fbtn.f1.active{border-color:#4dd0e1;background:#4dd0e1;color:#000;}
.fbtn.f2.active{border-color:#ffb74d;background:#ffb74d;color:#000;}
.fbtn.f3.active{border-color:#ff5252;background:#ff5252;color:#fff;}
.actions{display:flex;gap:8px;margin-bottom:10px;flex-wrap:wrap;}
.abtn{padding:7px 11px;border-radius:8px;border:1px solid #3a3a3c;background:#2c2c2e;color:#eee;font-size:12.5px;font-weight:600;cursor:pointer;}
.abtn.del{color:#ff8a80;border-color:#5c2b29;}
.logbox{background:#111;border:1px solid #2c2c2e;border-radius:8px;padding:8px;max-height:380px;overflow-y:auto;scrollbar-width:thin;scrollbar-color:#3a3a3c #111;font-family:ui-monospace,Consolas,monospace;font-size:12px;line-height:1.45;}
.litem{padding:6px 8px;border-bottom:1px solid #1e1e22;word-break:break-word;}
.litem:last-child{border-bottom:none;}
.sev1{color:#4dd0e1;}
.sev2{color:#ffb74d;}
.sev3{color:#ff5252;font-weight:600;}
.tag{display:inline-block;padding:1px 5px;border-radius:4px;font-size:10.5px;font-weight:bold;margin-right:6px;}
.sev1 .tag{background:rgba(77,208,225,0.16);border:1px solid rgba(77,208,225,0.4);}
.sev2 .tag{background:rgba(255,183,77,0.16);border:1px solid rgba(255,183,77,0.4);}
.sev3 .tag{background:rgba(255,82,82,0.18);border:1px solid rgba(255,82,82,0.5);}
.ts{color:#888;margin-right:6px;}

/* Visueller Changelog (nur Major-Releases) */
details.cl-ver{background:#141416;border:1px solid #2c2c2e;border-radius:10px;margin-bottom:8px;overflow:hidden;}
details.cl-ver:last-child{margin-bottom:0;}
details.cl-ver summary{padding:10px 12px;cursor:pointer;list-style:none;display:flex;justify-content:space-between;align-items:center;gap:8px;font-weight:600;font-size:13.5px;user-select:none;}
details.cl-ver summary::-webkit-details-marker{display:none;}
.cl-left{display:flex;align-items:center;gap:8px;flex-wrap:wrap;}
.cl-vnum{font-family:ui-monospace,Consolas,monospace;font-weight:700;padding:2px 7px;border-radius:6px;font-size:12px;}
.v-major .cl-vnum{background:rgba(0,188,212,0.2);color:#00bcd4;border:1px solid rgba(0,188,212,0.45);}
.v-fix .cl-vnum{background:rgba(0,230,118,0.18);color:#00e676;border:1px solid rgba(0,230,118,0.4);}
.v-perf .cl-vnum{background:rgba(179,136,255,0.2);color:#b388ff;border:1px solid rgba(179,136,255,0.45);}
.cl-scope{font-size:10.5px;padding:2px 6px;border-radius:5px;text-transform:uppercase;letter-spacing:0.3px;}
.v-major .cl-scope{background:#00bcd4;color:#000;}
.v-fix .cl-scope{background:#00e676;color:#000;}
.v-perf .cl-scope{background:#b388ff;color:#000;}
.cl-body{padding:4px 12px 12px 12px;border-top:1px solid #222226;font-size:12.5px;color:#ccc;}
.cl-list{margin:6px 0 0 0;padding:0;list-style:none;}
.cl-list li{display:flex;align-items:baseline;gap:8px;padding:4px 0;line-height:1.4;}
.badge{display:inline-block;min-width:44px;text-align:center;padding:1px 5px;border-radius:4px;font-size:10px;font-weight:700;flex-shrink:0;}
.b-new{background:rgba(0,188,212,0.2);color:#4dd0e1;border:1px solid rgba(0,188,212,0.4);}
.b-fix{background:rgba(0,230,118,0.18);color:#69f0ae;border:1px solid rgba(0,230,118,0.4);}
.b-ram{background:rgba(179,136,255,0.2);color:#d1c4e9;border:1px solid rgba(179,136,255,0.4);}
</style></head><body>
<h2>
  <span>&#128220; System-Log <span id='fwVer' class='verpill'>v2.0.0</span> <span id='hdrTime' style='font-size:13px;color:#888;font-weight:normal;'></span></span>
  <a class='navlink' href='/'>&larr; Zur&uuml;ck</a>
</h2>

<div class='card'>
  <h3>Hardware-Auslastung &amp; Zustand</h3>

  <div class='hw-row'>
    <div class='hw-lbl'><span>Arbeitsspeicher (RAM / Heap)</span><b id='ramTxt'>--</b></div>
    <div class='bar-bg'><div id='ramBar' class='bar-fill' style='width:0%'></div></div>
    <div class='hw-sub' id='ramSub'>Frei: -- KB | Tiefstwert seit Start: -- KB</div>
  </div>

  <div class='hw-row'>
    <div class='hw-lbl'><span>CPU- &amp; Loop-Auslastung</span><b id='cpuTxt'>--</b></div>
    <div class='bar-bg'><div id='cpuBar' class='bar-fill' style='width:0%'></div></div>
    <div class='hw-sub' id='cpuSub'>Max. Loop-Verz&ouml;gerung: -- ms</div>
  </div>

  <div class='hw-row'>
    <div class='hw-lbl'><span>WLAN-Signalst&auml;rke (RSSI)</span><b id='wifiTxt'>--</b></div>
    <div class='bar-bg'><div id='wifiBar' class='bar-fill' style='width:0%'></div></div>
    <div class='hw-sub' id='wifiSub'>Laufzeit (Uptime): --</div>
  </div>

  <div class='hw-row'>
    <div class='hw-lbl'><span>Programm-Flash &amp; Letzter Startgrund</span><b id='flashTxt'>--</b></div>
    <div class='bar-bg'><div id='flashBar' class='bar-fill' style='width:0%'></div></div>
    <div class='hw-sub' id='rstSub'>Startgrund: --</div>
  </div>
</div>

<div class='card'>
  <h3>Ereignis-Protokoll</h3>
  <div class='filters'>
    <button type='button' id='f0' class='fbtn active' onclick='setFilter(0)'>Alle (<span id='c0'>0</span>)</button>
    <button type='button' id='f1' class='fbtn f1' onclick='setFilter(1)'>Leicht (<span id='c1'>0</span>)</button>
    <button type='button' id='f2' class='fbtn f2' onclick='setFilter(2)'>Mittel (<span id='c2'>0</span>)</button>
    <button type='button' id='f3' class='fbtn f3' onclick='setFilter(3)'>Schwer (<span id='c3'>0</span>)</button>
  </div>
  <div class='actions'>
    <button type='button' class='abtn' onclick='loadLogs()'>Aktualisieren</button>
    <button type='button' class='abtn' onclick='copyLogs()'>Logs kopieren</button>
    <button type='button' class='abtn del' onclick='clearLogs()'>Logs l&ouml;schen</button>
  </div>
  <div id='logList' class='logbox'>Lade Logs...</div>
</div>

<div class='card'>
  <h3>Versions-Historie &amp; Changelog</h3>

  <details class='cl-ver v-major' open>
    <summary>
      <span class='cl-left'><span class='cl-vnum'>v2.0.0</span><span>BT-Only Modus (WLAN aus), LED-Status &amp; Android-TV BT-SPP</span></span>
      <span class='cl-scope'>Major</span>
    </summary>
    <div class='cl-body'>
      <ul class='cl-list'>
        <li><span class='badge b-ram'>RAM</span><span><b>BT-Only Modus (WLAN aus):</b> Im Bluetooth-Modus bleibt WLAN komplett abgeschaltet (~95&ndash;105 KB freier RAM, 0 Funk-Kollisionen, 3&times;256 I2S-Puffer).</span></li>
        <li><span class='badge b-new'>LED</span><span><b>Status-LED (GPIO 2):</b> Zweite Onboard-LED leuchtet dauerhaft im BT-Only Modus (aus im WLAN-Modus).</span></li>
        <li><span class='badge b-new'>SPP</span><span><b>Android-TV BT-SPP &amp; 3s BOOT-Taste:</b> Live-Steuerung &uuml;ber Bluetooth SPP; Wechsel zu WLAN per App-Button oder 3 Sek. BOOT-Taste (GPIO 0) halten.</span></li>
      </ul>
    </div>
  </details>

  <details class='cl-ver v-fix'>
    <summary>
      <span class='cl-left'><span class='cl-vnum'>v1.9.2</span><span>Auto-Neustart-Hinweis &amp; BT-Latenz-Optimierung</span></span>
      <span class='cl-scope'>Update</span>
    </summary>
    <div class='cl-body'>
      <ul class='cl-list'>
        <li><span class='badge b-new'>NEU</span><span>Eindeutige &bdquo;&#8635; Neustart&ldquo;-Kennzeichnung &amp; Live-Hinweis bei allen neustartpflichtigen Einstellungen.</span></li>
        <li><span class='badge b-fix'>FIX</span><span>Automatischer Neustart nach dem Speichern pr&uuml;ft direkt gegen die aktive Hardware-Konfiguration.</span></li>
        <li><span class='badge b-ram'>OPT</span><span>Halbierter BT-I2S-DMA-Puffer (8,7 ms statt 17,4 ms) f&uuml;r k&uuml;rzere Audio-Ausgabeverz&ouml;gerung.</span></li>
      </ul>
    </div>
  </details>

  <details class='cl-ver v-major'>
    <summary>
      <span class='cl-left'><span class='cl-vnum'>v1.9.1</span><span>Gaming-Preset, Dual-Notch, Sub-Harmonic &amp; Audio-Delay</span></span>
      <span class='cl-scope'>Major</span>
    </summary>
    <div class='cl-body'>
      <ul class='cl-list'>
        <li><span class='badge b-new'>NEU</span><span>4. Preset &bdquo;Gaming&ldquo; (inkl. Home-Assistant-Webhook) f&uuml;r knackige Explosionen &amp; Effekte.</span></li>
        <li><span class='badge b-new'>NEU</span><span>Zweiter parametrischer Kerbfilter (Dual-Notch) gegen zwei Raummoden gleichzeitig.</span></li>
        <li><span class='badge b-new'>NEU</span><span>Sub-Harmonic-Generator, Dynamic Bass EQ &amp; Noise-Gate f&uuml;r tiefen, rauschfreien Bass.</span></li>
        <li><span class='badge b-new'>NEU</span><span>Einstellbares Audio-Delay (0&ndash;120 ms) im Line-In-Modus f&uuml;r lippensynchronen TV-Ton.</span></li>
      </ul>
    </div>
  </details>

  <details class='cl-ver v-major'>
    <summary>
      <span class='cl-left'><span class='cl-vnum'>v1.8.0</span><span>Captive-Portal-Setup, .ini-Backup &amp; Funk-Tuning</span></span>
      <span class='cl-scope'>Major</span>
    </summary>
    <div class='cl-body'>
      <ul class='cl-list'>
        <li><span class='badge b-new'>NEU</span><span>Ersteinrichtungs-Assistent (/setup) mit WLAN-Scanner &amp; automatischem Captive Portal.</span></li>
        <li><span class='badge b-new'>NEU</span><span>Konfigurations-Backup &amp; Wiederherstellung als .ini-Datei (WLAN, BT, Hardware &amp; alle 3 Presets).</span></li>
        <li><span class='badge b-new'>NEU</span><span>Bluetooth-Einstellungen: Ger&auml;tename, Auto-Reconnect, Sendeleistung (0 bis +9 dBm) &amp; Live-Status.</span></li>
        <li><span class='badge b-new'>NEU</span><span>Konfigurierbarer Fallback-Access-Point (192.168.4.1) &amp; einstellbare WLAN-Sendeleistung (8,5&ndash;19,5 dBm).</span></li>
        <li><span class='badge b-fix'>FIX</span><span>Stabile BT/WLAN-Koexistenz durch dynamischen Modem-Sleep &amp; Audio-Pause bei Web-Zugriffen.</span></li>
        <li><span class='badge b-fix'>FIX</span><span>Entkoppelter Hardware-I/O-Status, sofortiges NVS-Speichern vor Neustart &amp; erweiterte RTC-Crash-Telemetrie.</span></li>
        <li><span class='badge b-fix'>FIX</span><span>Komplettes Flash-L&ouml;schen (erase_flash inkl. NVS) im Updater-Skript f&uuml;r saubere Upgrades.</span></li>
      </ul>
    </div>
  </details>

  <details class='cl-ver v-major'>
    <summary>
      <span class='cl-left'><span class='cl-vnum'>v1.6.0</span><span>Einstellungsseite, WLAN-Config &amp; Multi-I/O</span></span>
      <span class='cl-scope'>Major</span>
    </summary>
    <div class='cl-body'>
      <ul class='cl-list'>
        <li><span class='badge b-new'>NEU</span><span>Eigene Einstellungsseite (&uuml;ber Zahnrad) f&uuml;r Hardware &amp; System.</span></li>
        <li><span class='badge b-new'>NEU</span><span>WLAN-Status &amp; Zugangsdaten-Konfiguration direkt im Web-UI.</span></li>
        <li><span class='badge b-new'>NEU</span><span>Eingang (BT / Line-In ADC / PCM1808) &amp; Ausgang (DAC / PCM5102A) w&auml;hlbar.</span></li>
        <li><span class='badge b-new'>NEU</span><span>Neustart-Button &amp; Sprachauswahl (Deutsch) integriert.</span></li>
        <li><span class='badge b-ram'>RAM</span><span>BT-Abschaltung im Line-In-Modus gibt &gt;120 KB RAM frei.</span></li>
      </ul>
    </div>
  </details>

  <details class='cl-ver v-fix'>
    <summary>
      <span class='cl-left'><span class='cl-vnum'>v1.4.0</span><span>Einzel-Slot Flash-Logs &amp; Direkt-JSON</span></span>
      <span class='cl-scope'>Stabilit&auml;t</span>
    </summary>
    <div class='cl-body'>
      <ul class='cl-list'>
        <li><span class='badge b-fix'>FIX</span><span>24 einzelne 64-Byte Flash-Eintr&auml;ge statt 2-KB-Stackblock.</span></li>
        <li><span class='badge b-ram'>RAM</span><span>Statischer JSON-Antwortpuffer verhindert Heap-Spitzen.</span></li>
      </ul>
    </div>
  </details>

  <details class='cl-ver v-perf'>
    <summary>
      <span class='cl-left'><span class='cl-vnum'>v1.3.0</span><span>NTP-Uhrzeit, GZIP-UI &amp; BLE-Freigabe</span></span>
      <span class='cl-scope'>Performance</span>
    </summary>
    <div class='cl-body'>
      <ul class='cl-list'>
        <li><span class='badge b-new'>NEU</span><span>Echte Uhrzeit (NTP) im System-Log &amp; in der Kopfzeile.</span></li>
        <li><span class='badge b-ram'>RAM</span><span>Ungenutzten BLE-Speicher freigegeben (+35 KB RAM).</span></li>
        <li><span class='badge b-ram'>RAM</span><span>HTML-Oberfl&auml;chen per GZIP im Flash komprimiert.</span></li>
      </ul>
    </div>
  </details>

  <details class='cl-ver v-fix'>
    <summary>
      <span class='cl-left'><span class='cl-vnum'>v1.2.0</span><span>Absturz-Diagnose &amp; Hardware-Monitor</span></span>
      <span class='cl-scope'>Diagnose</span>
    </summary>
    <div class='cl-body'>
      <ul class='cl-list'>
        <li><span class='badge b-new'>NEU</span><span>Eigene System-Log-Seite mit RAM-, CPU- &amp; WLAN-Balken.</span></li>
        <li><span class='badge b-fix'>FIX</span><span>I2S-DMA Auto-Clear h&auml;lt DAC-Ruhespannung gegen Brummen.</span></li>
      </ul>
    </div>
  </details>

  <details class='cl-ver v-major'>
    <summary>
      <span class='cl-left'><span class='cl-vnum'>v1.1.0</span><span>Anti-Dr&ouml;hn Kerbfilter &amp; EQ-Kurve</span></span>
      <span class='cl-scope'>Audio</span>
    </summary>
    <div class='cl-body'>
      <ul class='cl-list'>
        <li><span class='badge b-new'>NEU</span><span>Parametrischer Kerbfilter mit Q-Faktor &amp; Live-EQ-Grafik.</span></li>
        <li><span class='badge b-new'>NEU</span><span>Testton-, Auto-Sweep- &amp; Bass-Kick-Impulsgenerator.</span></li>
      </ul>
    </div>
  </details>

  <details class='cl-ver v-major'>
    <summary>
      <span class='cl-left'><span class='cl-vnum'>v1.0.0</span><span>Basis-Firmware &amp; 48-dB-Frequenzweiche</span></span>
      <span class='cl-scope'>Release</span>
    </summary>
    <div class='cl-body'>
      <ul class='cl-list'>
        <li><span class='badge b-new'>NEU</span><span>48-dB/Okt. Tiefpass, Subsonic-Filter, Soft-Limiter &amp; 3 Presets.</span></li>
        <li><span class='badge b-new'>NEU</span><span>Home Assistant REST-Integration &amp; 60-Minuten-Statistik.</span></li>
      </ul>
    </div>
  </details>
</div>

<script>
var allEntries = [];
var curFilter = 0;

function setBar(id, pct, warnAt, critAt){
  var el = document.getElementById(id);
  var p = Math.max(2, Math.min(100, Math.round(pct)));
  el.style.width = p + '%';
  el.classList.remove('warn', 'crit');
  if(pct >= critAt) el.classList.add('crit');
  else if(pct >= warnAt) el.classList.add('warn');
}

function fmtUptime(s){
  var h = Math.floor(s / 3600);
  var m = Math.floor((s % 3600) / 60);
  var sec = s % 60;
  if(h > 0) return h + ' Std. ' + m + ' Min.';
  return m + ' Min. ' + sec + ' Sek.';
}

function fmtLogTime(e){
  if(e.e && e.e > 1700000000){
    var d = new Date(e.e * 1000);
    var now = new Date();
    var hh = ('0' + d.getHours()).slice(-2);
    var mm = ('0' + d.getMinutes()).slice(-2);
    var ss = ('0' + d.getSeconds()).slice(-2);
    if(d.toDateString() !== now.toDateString()){
      var dd = ('0' + d.getDate()).slice(-2);
      var mo = ('0' + (d.getMonth() + 1)).slice(-2);
      return dd + '.' + mo + '. ' + hh + ':' + mm + ':' + ss;
    }
    return hh + ':' + mm + ':' + ss;
  }
  return '+' + fmtUptime(e.t);
}

function setFilter(f){
  curFilter = f;
  for(var i=0;i<=3;i++){
    document.getElementById('f'+i).classList.toggle('active', i===f);
  }
  renderLogs();
}

function escHtml(str){
  return str.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;');
}

function renderLogs(){
  var box = document.getElementById('logList');
  var c1=0, c2=0, c3=0;
  for(var i=0;i<allEntries.length;i++){
    if(allEntries[i].s===1) c1++;
    else if(allEntries[i].s===2) c2++;
    else if(allEntries[i].s===3) c3++;
  }
  document.getElementById('c0').innerText = allEntries.length;
  document.getElementById('c1').innerText = c1;
  document.getElementById('c2').innerText = c2;
  document.getElementById('c3').innerText = c3;

  var html = '';
  for(var i=allEntries.length-1; i>=0; i--){
    var e = allEntries[i];
    if(curFilter !== 0 && e.s !== curFilter) continue;
    var lbl = (e.s===1) ? 'LEICHT' : ((e.s===2) ? 'MITTEL' : 'SCHWER');
    html += '<div class="litem sev' + e.s + '">' +
            '<span class="tag">' + lbl + '</span>' +
            '<span class="ts">[' + fmtLogTime(e) + ']</span>' +
            '<span>' + escHtml(e.m) + '</span></div>';
  }
  box.innerHTML = html || '<div style="color:#777;padding:8px;">Keine Eintr&auml;ge f&uuml;r diesen Filter vorhanden.</div>';
}

function loadLogs(){
  fetch('/api/logs', {cache:'no-store'}).then(function(r){return r.json();}).then(function(d){
    if(d.ver) document.getElementById('fwVer').innerText = 'v' + d.ver;
    if(d.time_str) document.getElementById('hdrTime').innerText = '(' + d.time_str + ')';
    var usedRam = d.heap_total - d.heap_free;
    var ramPct = (usedRam / Math.max(1, d.heap_total)) * 100;
    document.getElementById('ramTxt').innerText = Math.round(ramPct) + ' % belegt (' + Math.round(d.heap_free/1024) + ' KB frei)';
    document.getElementById('ramSub').innerText = 'Tiefstwert seit Start: ' + Math.round(d.heap_min/1024) + ' KB | Gr\u00f6\u00dfter Block: ' + Math.round(d.heap_max_blk/1024) + ' KB';
    setBar('ramBar', ramPct, 78, 88);

    document.getElementById('cpuTxt').innerText = d.cpu_pct.toFixed(1) + ' %';
    document.getElementById('cpuSub').innerText = 'Max. Loop-Verz\u00f6gerung: ' + (d.max_jitter_us/1000).toFixed(1) + ' ms | Starts gesamt: ' + d.boots;
    setBar('cpuBar', d.cpu_pct, 65, 85);

    var rssi = d.rssi;
    var sigPct = Math.max(5, Math.min(100, (rssi + 95) * 2));
    var sigLabel = (rssi >= -65) ? 'Gut' : ((rssi >= -77) ? 'Grenzwertig' : 'Schwach');
    document.getElementById('wifiTxt').innerText = rssi + ' dBm (' + sigLabel + ')';
    document.getElementById('wifiSub').innerText = 'Laufzeit (Uptime): ' + fmtUptime(d.uptime);
    var wBar = document.getElementById('wifiBar');
    wBar.style.width = Math.round(sigPct) + '%';
    wBar.classList.remove('warn','crit');
    if(rssi < -77) wBar.classList.add('crit');
    else if(rssi < -67) wBar.classList.add('warn');

    var flashTot = d.flash_used + d.flash_free;
    var flashPct = (d.flash_used / Math.max(1, flashTot)) * 100;
    document.getElementById('flashTxt').innerText = Math.round(flashPct) + ' % (' + Math.round(d.flash_used/1024) + ' KB)';
    document.getElementById('rstSub').innerText = 'Letzter Startgrund: ' + d.reset_reason;
    setBar('flashBar', flashPct, 80, 92);

    allEntries = d.logs || [];
    renderLogs();
  });
}

function copyLogs(){
  var lines = [];
  for(var i=0;i<allEntries.length;i++){
    var e = allEntries[i];
    var lbl = (e.s===1) ? 'LEICHT' : ((e.s===2) ? 'MITTEL' : 'SCHWER');
    lines.push('[' + lbl + '] [' + fmtLogTime(e) + '] ' + e.m);
  }
  var ta = document.createElement('textarea');
  ta.value = lines.join('\n');
  document.body.appendChild(ta); ta.select();
  document.execCommand('copy'); document.body.removeChild(ta);
  alert('Log-Eintr\u00e4ge in die Zwischenablage kopiert!');
}

function clearLogs(){
  fetch('/api/logs/clear', {cache:'no-store'}).then(function(){ loadLogs(); });
}

loadLogs();
</script></body></html>
'@

    # ==========================================================
    # 4. CAPTIVE-PORTAL ERSTEINRICHTUNGS-SEITE (/setup)
    # ==========================================================
    $SetupHtml = @'
<!DOCTYPE html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>
<title>Shaker DSP - Ersteinrichtung</title><style>
body{font-family:system-ui,-apple-system,sans-serif;background:#111;color:#eee;max-width:480px;margin:12px auto;padding:12px;}
.hero{background:linear-gradient(135deg,#16262e 0%,#1c1c1e 100%);border:1px solid #00bcd4;border-radius:14px;padding:16px;margin-bottom:12px;}
.hero h1{margin:0 0 6px 0;font-size:20px;color:#fff;display:flex;align-items:center;justify-content:space-between;gap:8px;}
.verpill{font-size:11px;padding:2px 7px;border-radius:6px;background:#252528;color:#00bcd4;border:1px solid #3a3a3c;}
.hero p{margin:0;font-size:13px;color:#b2ebf2;line-height:1.45;}
.meta-row{display:flex;gap:10px;flex-wrap:wrap;margin-top:10px;font-size:11.5px;color:#80deea;}
.meta-pill{background:#111;border:1px solid #2c2c2e;padding:4px 8px;border-radius:6px;}
.card{background:#1c1c1e;padding:16px;border-radius:12px;margin-bottom:12px;border:1px solid #2c2c2e;}
h3{margin:0 0 10px 0;font-size:16px;color:#00bcd4;}
.sub{font-size:12.5px;color:#aaa;line-height:1.45;margin-bottom:12px;}
label.flbl{display:block;font-size:12.5px;color:#bbb;margin-bottom:4px;font-weight:600;}
input.txt{width:100%;box-sizing:border-box;padding:10px 11px;border-radius:8px;background:#252528;color:#fff;border:1px solid #3a3a3c;font-size:14px;}
input.txt:focus{outline:none;border-color:#00bcd4;}
.pw-wrap{position:relative;display:flex;align-items:center;}
.pw-wrap input.txt{padding-right:42px;}
.pw-eye{position:absolute;right:6px;background:none;border:none;color:#00bcd4;font-size:16px;cursor:pointer;padding:6px 8px;}
.scanbtn{width:100%;padding:9px 12px;border-radius:8px;border:1px solid #3a3a3c;background:#252528;color:#00bcd4;font-weight:700;font-size:13.5px;cursor:pointer;margin-bottom:10px;}
.scanbtn:disabled{opacity:0.6;cursor:wait;}
.net-list{display:none;max-height:185px;overflow-y:auto;border:1px solid #2c2c2e;border-radius:8px;background:#141416;margin-bottom:12px;}
.net-list.show{display:block;}
.net-item{display:flex;justify-content:space-between;align-items:center;padding:9px 11px;border-bottom:1px solid #252528;cursor:pointer;font-size:13.5px;}
.net-item:last-child{border-bottom:none;}
.net-item:active,.net-item:hover{background:#252528;}
.net-sig{font-size:11.5px;color:#80deea;white-space:nowrap;margin-left:8px;}
button.primary{width:100%;padding:12px;background:#00bcd4;color:#000;border:none;border-radius:8px;font-size:15px;font-weight:bold;cursor:pointer;margin-top:12px;transition:background 0.2s;}
button.primary.ok{background:#00e676;}
button.secondary{width:100%;padding:11px;background:#252528;color:#ffb74d;border:1px solid #664d19;border-radius:8px;font-size:14px;font-weight:bold;cursor:pointer;margin-top:10px;}
button.secondary.ok{background:#00e676;color:#000;border-color:#00e676;}
input[type=file].finput{width:100%;box-sizing:border-box;padding:9px;border-radius:8px;background:#141416;color:#ccc;border:1px dashed #3a3a3c;font-size:13px;}
.status-msg{font-size:12.5px;margin-top:8px;line-height:1.4;}
details{margin-top:10px;font-size:12.5px;color:#aaa;}
details summary{cursor:pointer;color:#00bcd4;font-weight:600;user-select:none;}
.done-box{display:none;background:#122b1d;border:1px solid #00e676;border-radius:12px;padding:16px;margin-bottom:12px;color:#c8f7dc;line-height:1.5;}
.done-box.show{display:block;}
.done-box h3{color:#00e676;margin-bottom:6px;}
.foot-links{display:flex;justify-content:space-between;gap:8px;flex-wrap:wrap;margin-top:6px;}
.flink{flex:1;text-align:center;padding:9px 8px;border-radius:8px;background:#1c1c1e;border:1px solid #2c2c2e;color:#aaa;text-decoration:none;font-size:12.5px;}
</style></head><body>

<div class='hero'>
  <h1><span>&#127911; Shaker-DSP Setup</span> <span id='fwVer' class='verpill'>v2.0.0</span></h1>
  <p>Willkommen! Verbinde deinen Shaker-DSP jetzt mit deinem Heim-WLAN oder spiele direkt eine gespeicherte <b>.ini</b>-Konfiguration ein.</p>
  <div class='meta-row'>
    <span class='meta-pill'>AP: <b id='apName'>Shaker-DSP-Setup</b></span>
    <span class='meta-pill'>IP: <b>192.168.4.1</b></span>
    <span class='meta-pill'>MAC: <b id='macAddr'>--</b></span>
  </div>
</div>

<div id='doneBox' class='done-box'>
  <h3>&#9989; Einrichtung abgeschlossen!</h3>
  <div id='doneText'>Der ESP32 startet jetzt neu und verbindet sich mit deinem WLAN.</div>
</div>

<div id='setupCards'>
  <div class='card'>
    <h3>1. Mit Heim-WLAN verbinden</h3>
    <p class='sub'>Suche dein 2,4-GHz-WLAN oder gib den Namen (SSID) direkt ein.</p>

    <button type='button' id='btnScan' class='scanbtn' onclick='scanWifi()'>&#128269; WLAN-Netze in der N&auml;he suchen</button>
    <div id='netList' class='net-list'></div>

    <form id='setupForm' onsubmit='saveSetup(event)'>
      <div style='margin-bottom:10px;'>
        <label class='flbl' for='iSsid'>WLAN-Name (SSID)</label>
        <input type='text' id='iSsid' name='ssid' class='txt' maxlength='38' placeholder='z.B. FRITZ!Box 7590' required autocomplete='off'>
      </div>

      <div>
        <label class='flbl' for='iPass'>WLAN-Passwort</label>
        <div class='pw-wrap'>
          <input type='password' id='iPass' name='pass' class='txt' maxlength='66' placeholder='WLAN-Schl&uuml;ssel eingeben' autocomplete='new-password'>
          <button type='button' class='pw-eye' onclick='togglePw()' title='Passwort anzeigen'>&#128065;</button>
        </div>
      </div>

      <details>
        <summary>Fallback-Hotspot anpassen (optional)</summary>
        <div style='display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-top:8px;'>
          <div>
            <label class='flbl' for='iApSsid'>AP-Name</label>
            <input type='text' id='iApSsid' name='apssid' class='txt' maxlength='30' value='Shaker-DSP-Setup'>
          </div>
          <div>
            <label class='flbl' for='iApPass'>AP-Passwort (min. 8)</label>
            <input type='text' id='iApPass' name='appass' class='txt' maxlength='32' value='shaker1234'>
          </div>
        </div>
      </details>

      <button type='submit' id='btnSave' class='primary'>&#128190; Speichern &amp; mit WLAN verbinden</button>
      <div id='setupStatus' class='status-msg'></div>
    </form>
  </div>

  <div class='card'>
    <h3>2. Oder Backup (.ini) hochladen</h3>
    <p class='sub'>Du hast bereits eine <b>shaker-dsp-backup.ini</b> gesichert? Lade sie hier hoch &ndash; WLAN-Daten, alle 4 Presets und Hardware-Einstellungen werden sofort &uuml;bernommen.</p>
    <input type='file' id='iniFile' class='finput' accept='.ini,.txt'>
    <button type='button' id='btnRestore' class='secondary' onclick='restoreBackup()'>&#11014;&#65039; Backup (.ini) hochladen &amp; starten</button>
    <div id='bakStatus' class='status-msg' style='color:#999;'>Tipp: Falls das WLAN-Pop-up den Datei-Dialog blockiert, &ouml;ffne <b>http://192.168.4.1</b> in Chrome oder Safari.</div>
  </div>
</div>

<div class='foot-links'>
  <a class='flink' href='/?dsp=1'>&#127899;&#65039; Ohne WLAN weiter (DSP-Steuerung)</a>
  <a class='flink' href='/settings'>&#9881;&#65039; Erweiterte Einstellungen</a>
</div>

<script>
function togglePw(){
  var p = document.getElementById('iPass');
  p.type = (p.type === 'password') ? 'text' : 'password';
}
function loadInfo(){
  fetch('/api/sysinfo', {cache:'no-store'}).then(function(r){return r.json();}).then(function(d){
    if(d.ver) document.getElementById('fwVer').innerText = 'v' + d.ver;
    if(d.ap_ssid){
      document.getElementById('apName').innerText = d.ap_ssid;
      document.getElementById('iApSsid').value = d.ap_ssid;
    }
    if(d.ap_pass) document.getElementById('iApPass').value = d.ap_pass;
    if(d.mac) document.getElementById('macAddr').innerText = d.mac;
  }).catch(function(){});
}
function scanWifi(){
  var btn = document.getElementById('btnScan');
  var list = document.getElementById('netList');
  btn.disabled = true;
  btn.innerText = 'Suche WLAN-Netze...';
  fetch('/api/wifiscan', {cache:'no-store'})
    .then(function(r){ return r.json(); })
    .then(function(d){
      btn.disabled = false;
      btn.innerHTML = '&#128269; Erneut nach WLAN-Netzen suchen';
      list.innerHTML = '';
      if(!d.nets || d.nets.length === 0){
        list.innerHTML = "<div class='net-item' style='color:#999;'>Keine 2,4-GHz-Netze gefunden. Bitte SSID manuell eingeben.</div>";
        list.classList.add('show');
        return;
      }
      d.nets.forEach(function(n){
        var div = document.createElement('div');
        div.className = 'net-item';
        var q = (n.rssi >= -65) ? 'Stark' : ((n.rssi >= -77) ? 'Mittel' : 'Schwach');
        var lock = n.enc ? '&#128274; ' : '';
        div.innerHTML = '<span>' + lock + '<b>' + escHtml(n.ssid) + '</b></span><span class="net-sig">' + q + ' (' + n.rssi + ' dBm)</span>';
        div.onclick = function(){
          document.getElementById('iSsid').value = n.ssid;
          document.getElementById('iPass').focus();
          list.classList.remove('show');
        };
        list.appendChild(div);
      });
      list.classList.add('show');
    })
    .catch(function(){
      btn.disabled = false;
      btn.innerHTML = '&#128269; WLAN-Netze in der N&auml;he suchen';
    });
}
function escHtml(s){
  return String(s).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;');
}
function showDone(msg){
  document.getElementById('setupCards').style.display = 'none';
  document.getElementById('doneText').innerHTML = msg;
  document.getElementById('doneBox').classList.add('show');
}
function saveSetup(e){
  e.preventDefault();
  var ssid = document.getElementById('iSsid').value.trim();
  var st = document.getElementById('setupStatus');
  var btn = document.getElementById('btnSave');
  if(!ssid){
    st.style.color = '#ffb74d';
    st.innerText = 'Bitte einen WLAN-Namen (SSID) eingeben.';
    return;
  }
  btn.innerText = 'Speichere & starte neu...';
  var fd = new FormData(document.getElementById('setupForm'));
  var params = new URLSearchParams();
  fd.forEach(function(v, k){ params.append(k, v); });
  fetch('/api/setup', { method: 'POST', body: params, cache: 'no-store' })
    .then(function(r){ return r.json(); })
    .then(function(d){
      if(!d.ok){
        btn.innerHTML = '&#128190; Speichern &amp; mit WLAN verbinden';
        st.style.color = '#ff5252';
        st.innerText = d.err || 'Fehler beim Speichern.';
        return;
      }
      showDone('Der ESP32 startet jetzt neu und verbindet sich mit <b>' + escHtml(ssid) + '</b>.<br><br>Dein Ger&auml;t wechselt gleich automatisch zur&uuml;ck ins Heim-WLAN. Danach erreichst du Shaker-DSP unter <b>http://shaker.local</b> oder der IP-Adresse aus deinem Router.');
    })
    .catch(function(){
      btn.innerHTML = '&#128190; Speichern &amp; mit WLAN verbinden';
      st.style.color = '#ff5252';
      st.innerText = 'Verbindungsfehler - bitte erneut versuchen.';
    });
}
function restoreBackup(){
  var inp = document.getElementById('iniFile');
  var btn = document.getElementById('btnRestore');
  var st = document.getElementById('bakStatus');
  if(!inp.files || inp.files.length === 0){
    st.style.color = '#ffb74d';
    st.innerText = 'Bitte zuerst oben eine .ini-Backup-Datei ausw\u00e4hlen.';
    return;
  }
  var reader = new FileReader();
  reader.onload = function(ev){
    var content = ev.target.result || '';
    if(content.indexOf('[system]') === -1 && content.indexOf('[preset_1]') === -1){
      st.style.color = '#ff5252';
      st.innerText = 'Ung\u00fcltige Datei: Keine Shaker-DSP INI-Sektionen gefunden.';
      return;
    }
    btn.innerText = 'Lade Backup hoch...';
    fetch('/api/restore', {
      method: 'POST',
      headers: {'Content-Type': 'text/plain;charset=utf-8'},
      body: content,
      cache: 'no-store'
    })
    .then(function(r){ return r.json(); })
    .then(function(d){
      if(d.ok){
        showDone('Backup erfolgreich wiederhergestellt (<b>' + (d.keys || 0) + ' Parameter</b>).<br><br>Der ESP32 startet jetzt neu und verbindet sich mit deinem gespeicherten WLAN. Danach ist Shaker-DSP wieder wie gewohnt im Heimnetz erreichbar.');
      } else {
        btn.innerHTML = '&#11014;&#65039; Backup (.ini) hochladen &amp; starten';
        st.style.color = '#ff5252';
        st.innerText = d.err || 'Fehler beim Wiederherstellen.';
      }
    })
    .catch(function(){
      btn.innerHTML = '&#11014;&#65039; Backup (.ini) hochladen &amp; starten';
      st.style.color = '#ff5252';
      st.innerText = 'Verbindungsfehler beim Hochladen.';
    });
  };
  reader.readAsText(inp.files[0], 'UTF-8');
}
loadInfo();
</script></body></html>
'@

    $IndexGzCode    = ConvertTo-CppGzArray -HtmlText $IndexHtml    -VarName "INDEX_HTML_GZ"
    $SettingsGzCode = ConvertTo-CppGzArray -HtmlText $SettingsHtml -VarName "SETTINGS_HTML_GZ"
    $LogsGzCode     = ConvertTo-CppGzArray -HtmlText $LogsHtml     -VarName "LOGS_HTML_GZ"
    $SetupGzCode    = ConvertTo-CppGzArray -HtmlText $SetupHtml    -VarName "SETUP_HTML_GZ"

    $SketchTemplate = @'
#include <WiFi.h>
#include <WebServer.h>
#include <DNSServer.h>
#include <ESPmDNS.h>
#include <Preferences.h>
#include <time.h>
#include <esp_system.h>
#include <esp_wifi.h>
#include "esp_bt.h"
#include <math.h>
#include "driver/i2s.h"
#include "driver/adc.h"
#include "BluetoothA2DPSink.h"
#include "BluetoothSerial.h"

#define BT_MODE_LED_PIN 2
#define BOOT_BTN_PIN    0
#define WIFI_OVR_MAGIC  0x57494649UL

#define FW_VERSION "2.0.0"

const char DEFAULT_WIFI_SSID[] = "__WIFI_SSID__";
const char DEFAULT_WIFI_PASS[] = "__WIFI_PASS__";

char activeWifiSsid[33] = "";
char activeWifiPass[65] = "";
char uiLang[6]          = "de";

// Bluetooth-Einstellungen
char btDeviceName[28]   = "Shaker-DSP";
bool btAutoReconnect    = true;
int8_t btTxPower        = 5;   // ESP_PWR_LVL_P3 (+3 dBm)

// Fallback-AP & WLAN-Sendeleistung
bool apFallbackEn       = true;
bool apModeActive       = false;
char apWifiSsid[25]     = "Shaker-DSP-Setup";
char apWifiPass[25]     = "shaker1234";
int8_t wifiTxPower      = 78;  // WIFI_POWER_19_5dBm (19.5 dBm)

// ==========================================================
// Einzeln im Flash gespeicherte 64-Byte Log-Einträge
// + Konkrete Crash-Telemetrie in RTC_NOINIT_ATTR (leichtgewichtig!)
// ==========================================================
#define MAX_LOG_SLOTS 24

struct LogEntry {
  uint32_t epoch;
  uint32_t uptimeSec;
  uint8_t  severity; // 1 = Leicht, 2 = Mittel, 3 = Schwerwiegend
  char     msg[55];
};

struct LogMeta {
  uint32_t magic;
  uint32_t bootCount;
  uint16_t head;
  uint16_t count;
};

RTC_NOINIT_ATTR uint32_t rtcStageMagic;
RTC_NOINIT_ATTR uint16_t rtcLastStage;
RTC_NOINIT_ATTR uint16_t rtcSubStage;
RTC_NOINIT_ATTR uint16_t rtcFreeHeapKb;
RTC_NOINIT_ATTR uint16_t rtcMinBlkKb;
RTC_NOINIT_ATTR uint8_t  rtcBtState;     // 0=Aus, 1=Getrennt, 2=Verbunden, 3=Stream
RTC_NOINIT_ATTR uint32_t rtcUptimeSec;
RTC_NOINIT_ATTR char     rtcLastUri[20];
RTC_NOINIT_ATTR uint32_t rtcWifiOverrideMagic;

bool wifiOverrideActive = false;
bool btOnlyModeActive   = false;
unsigned long bootBtnPressedMs = 0;
bool bootBtnTriggered   = false;

uint32_t totalBootCount    = 0;
char     lastResetText[92] = "Unbekannt";
bool     lastResetWasCrash = false;
bool     ntpBackfilled     = false;

volatile bool savingFlash      = false;
volatile bool i2sBusy          = false;
volatile bool pendingReboot    = false;
volatile unsigned long webSuspendUntilMs = 0;

inline void markWebActivity(uint32_t holdMs = 350UL) {
  unsigned long target = millis() + holdMs;
  if ((long)(target - webSuspendUntilMs) > 0) {
    webSuspendUntilMs = target;
  }
}
bool          pendingFlashSave = false;
unsigned long flashSaveDueMs   = 0;
unsigned long rebootDueMs      = 0;

// Hardware-Modus getrennt von der gespeicherten Konfiguration halten,
// damit ein Wechsel von Line-In -> BT vor dem Reboot nicht den I2S-Task crasht!
uint8_t activeHwInputMode  = 0;
uint8_t activeHwOutputMode = 0;
bool    activeHwKeepAlive  = true;

Preferences prefs;

// Kompakter statischer JSON-Antwortpuffer im .bss (0 Stack, 0 Heap-Spitzen!)
static char jsonBuf[1800];

// Hilfsfunktion ohne Arduino-String-Heap-Allokation
void copyTrimmedStr(char* dst, size_t dstSize, const char* src) {
  if (!dst || dstSize == 0) return;
  if (!src) { dst[0] = '\0'; return; }
  while (*src == ' ' || *src == '\t' || *src == '\r' || *src == '\n') src++;
  size_t len = strlen(src);
  while (len > 0 && (src[len - 1] == ' ' || src[len - 1] == '\t' || src[len - 1] == '\r' || src[len - 1] == '\n')) {
    len--;
  }
  if (len >= dstSize) len = dstSize - 1;
  memcpy(dst, src, len);
  dst[len] = '\0';
}

inline void setStage(uint16_t st, uint16_t sub = 0) {
  rtcStageMagic = 0x53544736UL;
  rtcLastStage  = st;
  rtcSubStage   = sub;
}

inline void setLastUri(const char* uri) {
  if (!uri) return;
  strncpy(rtcLastUri, uri, sizeof(rtcLastUri) - 1);
  rtcLastUri[sizeof(rtcLastUri) - 1] = '\0';
}

uint32_t getNowEpoch() {
  time_t now = time(nullptr);
  return (now > 1700000000L) ? (uint32_t)now : 0UL;
}

void formatNowTimeStr(char* out, size_t maxLen) {
  time_t now = time(nullptr);
  if (now > 1700000000L) {
    struct tm tmInfo;
    localtime_r(&now, &tmInfo);
    snprintf(out, maxLen, "%02d:%02d:%02d", tmInfo.tm_hour, tmInfo.tm_min, tmInfo.tm_sec);
  } else {
    out[0] = '\0';
  }
}

void waitIfI2sBusy() {
  uint32_t t0 = millis();
  while (i2sBusy && (millis() - t0 < 8UL)) {
    delay(1);
  }
}

void writeLogToFlash(uint8_t severity, const char* text, bool isBootStart) {
  waitIfI2sBusy();
  savingFlash = true;

  LogMeta meta;
  memset(&meta, 0, sizeof(meta));

  prefs.begin("shakerlog2", false);
  size_t mLen = prefs.getBytes("meta", &meta, sizeof(meta));
  if (mLen != sizeof(meta) || meta.magic != 0x4C4D4532UL || meta.head >= MAX_LOG_SLOTS || meta.count > MAX_LOG_SLOTS) {
    memset(&meta, 0, sizeof(meta));
    meta.magic = 0x4C4D4532UL;
  }

  LogEntry entry;
  memset(&entry, 0, sizeof(entry));
  entry.epoch     = getNowEpoch();
  entry.uptimeSec = millis() / 1000UL;
  entry.severity  = severity;

  if (isBootStart) {
    meta.bootCount++;
    totalBootCount = meta.bootCount;
    snprintf(entry.msg, sizeof(entry.msg), "#%lu: %s", (unsigned long)meta.bootCount, text);
  } else {
    snprintf(entry.msg, sizeof(entry.msg), "%s", text);
  }

  char key[8];
  snprintf(key, sizeof(key), "e%u", (unsigned)meta.head);
  prefs.putBytes(key, &entry, sizeof(entry));

  meta.head = (meta.head + 1) % MAX_LOG_SLOTS;
  if (meta.count < MAX_LOG_SLOTS) meta.count++;
  prefs.putBytes("meta", &meta, sizeof(meta));

  prefs.end();
  savingFlash = false;
}

void addLog(uint8_t severity, const char* text) {
  writeLogToFlash(severity, text, false);
}

void backfillBootLogTimestamps() {
  uint32_t nowEp = getNowEpoch();
  if (nowEp == 0) return;
  uint32_t nowUp = millis() / 1000UL;

  waitIfI2sBusy();
  savingFlash = true;
  prefs.begin("shakerlog2", false);

  LogMeta meta;
  if (prefs.getBytes("meta", &meta, sizeof(meta)) == sizeof(meta) &&
      meta.magic == 0x4C4D4532UL && meta.count <= MAX_LOG_SLOTS) {
    uint16_t cnt = meta.count;
    uint16_t start = (cnt < MAX_LOG_SLOTS) ? 0 : meta.head;
    for (uint16_t i = 0; i < cnt; i++) {
      uint16_t idx = (start + i) % MAX_LOG_SLOTS;
      char key[8];
      snprintf(key, sizeof(key), "e%u", (unsigned)idx);
      LogEntry entry;
      if (prefs.getBytes(key, &entry, sizeof(entry)) == sizeof(entry)) {
        if (entry.epoch == 0 && entry.uptimeSec <= nowUp) {
          entry.epoch = nowEp - (nowUp - entry.uptimeSec);
          prefs.putBytes(key, &entry, sizeof(entry));
        }
      }
    }
  }
  prefs.end();
  savingFlash = false;
}

void initLogsAndResetReason() {
  bool validRtc   = (rtcStageMagic == 0x53544736UL);
  uint16_t st     = validRtc ? rtcLastStage : 0;
  uint16_t sub    = validRtc ? rtcSubStage : 0;
  uint16_t fHeap  = validRtc ? rtcFreeHeapKb : 0;
  uint16_t mBlk   = validRtc ? rtcMinBlkKb : 0;
  uint8_t  btSt   = validRtc ? rtcBtState : 0;
  uint32_t upSec  = validRtc ? rtcUptimeSec : 0;

  char prevUri[20] = "-";
  if (validRtc && rtcLastUri[0] >= 32 && rtcLastUri[0] < 127) {
    strncpy(prevUri, rtcLastUri, sizeof(prevUri) - 1);
    prevUri[sizeof(prevUri) - 1] = '\0';
  }

  rtcFreeHeapKb = (uint16_t)(ESP.getFreeHeap() / 1024UL);
  rtcMinBlkKb   = (uint16_t)(ESP.getMaxAllocHeap() / 1024UL);
  rtcBtState    = 0;
  rtcUptimeSec  = 0;
  strcpy(rtcLastUri, "-");
  setStage(1, 0);

  const char* btLbl = (btSt == 3) ? "Stream" : ((btSt == 2) ? "Conn" : ((btSt == 1) ? "Idle" : "Off"));

  esp_reset_reason_t r = esp_reset_reason();
  uint8_t sev = 1;
  char shortLog[55];

  if (r == ESP_RST_SW && rtcWifiOverrideMagic == WIFI_OVR_MAGIC) {
    wifiOverrideActive = true;
  } else {
    wifiOverrideActive = false;
  }
  rtcWifiOverrideMagic = 0;

  switch (r) {
    case ESP_RST_POWERON:
      snprintf_P(lastResetText, sizeof(lastResetText), PSTR("Regulaerer Kaltstart (Strom ein)"));
      snprintf(shortLog, sizeof(shortLog), "%s", lastResetText);
      sev = 1;
      break;
    case ESP_RST_EXT:
      snprintf_P(lastResetText, sizeof(lastResetText), PSTR("Externer Reset (EN-Taste)"));
      snprintf(shortLog, sizeof(shortLog), "%s", lastResetText);
      sev = 1;
      break;
    case ESP_RST_SW:
      snprintf_P(lastResetText, sizeof(lastResetText), PSTR("Software-Neustart (ESP.restart)"));
      snprintf(shortLog, sizeof(shortLog), "%s", lastResetText);
      sev = 1;
      break;
    case ESP_RST_PANIC:
      snprintf_P(lastResetText, sizeof(lastResetText), PSTR("CPU-Exception St.%u.%u (%s) | BT:%s | RAM:%u/%uKB | Up:%lus"),
                 st, sub, prevUri, btLbl, fHeap, mBlk, (unsigned long)upSec);
      snprintf_P(shortLog, sizeof(shortLog), PSTR("PANIC St.%u.%u %s BT:%s RAM:%u/%uK"),
                 st, sub, prevUri, btLbl, fHeap, mBlk);
      sev = 3;
      lastResetWasCrash = true;
      break;
    case ESP_RST_INT_WDT:
      snprintf_P(lastResetText, sizeof(lastResetText), PSTR("Interrupt-WDT St.%u.%u (%s) | BT:%s | RAM:%uKB | Up:%lus"),
                 st, sub, prevUri, btLbl, fHeap, (unsigned long)upSec);
      snprintf_P(shortLog, sizeof(shortLog), PSTR("INT-WDT St.%u.%u %s BT:%s RAM:%uK"),
                 st, sub, prevUri, btLbl, fHeap);
      sev = 3;
      lastResetWasCrash = true;
      break;
    case ESP_RST_TASK_WDT:
    case ESP_RST_WDT:
      snprintf_P(lastResetText, sizeof(lastResetText), PSTR("Task-WDT St.%u.%u (%s) | BT:%s | RAM:%uKB | Up:%lus"),
                 st, sub, prevUri, btLbl, fHeap, (unsigned long)upSec);
      snprintf_P(shortLog, sizeof(shortLog), PSTR("TASK-WDT St.%u.%u %s BT:%s RAM:%uK"),
                 st, sub, prevUri, btLbl, fHeap);
      sev = 3;
      lastResetWasCrash = true;
      break;
    case ESP_RST_BROWNOUT:
      snprintf_P(lastResetText, sizeof(lastResetText), PSTR("Spannungseinbruch (Brownout) St.%u.%u | Up:%lus"),
                 st, sub, (unsigned long)upSec);
      snprintf_P(shortLog, sizeof(shortLog), PSTR("BROWNOUT St.%u.%u (Up:%lus)"), st, sub, (unsigned long)upSec);
      sev = 3;
      lastResetWasCrash = true;
      break;
    default:
      snprintf_P(lastResetText, sizeof(lastResetText), PSTR("Reset %d St.%u.%u (%s) | RAM:%uKB"),
                 (int)r, st, sub, prevUri, fHeap);
      snprintf_P(shortLog, sizeof(shortLog), PSTR("Reset %d St.%u.%u %s RAM:%uK"), (int)r, st, sub, prevUri, fHeap);
      sev = 2;
      break;
  }

  writeLogToFlash(sev, shortLog, true);
}

class ShakerA2DPSink : public BluetoothA2DPSink {
  public:
    const char* getSourceName() {
      return get_peer_name();
    }
};

ShakerA2DPSink a2dp_sink;
BluetoothSerial SerialBT;
static char sppRxBuf[256];
static uint16_t sppRxLen = 0;
WebServer server(80);
DNSServer* dnsServer = nullptr;

struct PresetConfig {
  float   cutoffHz;
  float   subsonicHz;
  float   gainDb;
  float   notch1Hz;
  float   notch1Db;
  float   notch1Q;
  float   notch2Hz;
  float   notch2Db;
  float   notch2Q;
  float   gateThreshDb;
  uint8_t limiterPct;
  uint8_t subHarmPct;
};

struct StoredSettings {
  uint32_t     magic;
  uint8_t      activePreset;
  bool         filterEnabled;
  uint8_t      inputMode;
  uint8_t      outputMode;
  bool         keepAliveEnabled;
  bool         delayEnabled;
  uint8_t      delayMs;
  char         lang[6];
  PresetConfig presets[4];
};

PresetConfig presets[4] = {
  { 38.0f, 18.0f, 6.0f, 50.0f,  0.0f, 3.5f, 32.0f,  0.0f, 4.0f, -52.0f, 85,  0 }, // Preset 1: Kino
  { 34.0f, 22.0f, 2.0f, 50.0f, -6.0f, 3.5f, 32.0f, -6.0f, 4.0f, -45.0f, 55,  0 }, // Preset 2: Nacht
  { 48.0f, 20.0f, 4.0f, 50.0f,  0.0f, 3.5f, 32.0f,  0.0f, 4.0f, -55.0f, 90, 25 }, // Preset 3: Musik
  { 45.0f, 18.0f, 5.0f, 50.0f,  0.0f, 3.5f, 32.0f,  0.0f, 4.0f, -48.0f, 85, 35 }  // Preset 4: Gaming
};

uint8_t activePreset     = 0;
float   cutoffHz         = 38.0f;
float   subsonicHz       = 18.0f;
float   gainDb           = 6.0f;
float   notch1Hz         = 50.0f;
float   notch1Db         = 0.0f;
float   notch1Q          = 3.5f;
float   notch2Hz         = 32.0f;
float   notch2Db         = 0.0f;
float   notch2Q          = 4.0f;
uint8_t limiterPct       = 85;
uint8_t subHarmPct       = 0;
float   gateThreshDb     = -52.0f;
bool    filterEnabled    = true;
uint8_t inputMode        = 0;
uint8_t outputMode       = 0;
bool    keepAliveEnabled = true;
bool    delayEnabled     = false;
uint8_t delayMs          = 0;

// Testton-Generator
uint8_t testMode   = 0;
float   testFreq   = 32.0f;
float   testPhase  = 0.0f;
unsigned long lastSweepMs    = 0;
unsigned long kickCycleStart = 0;

volatile bool btAudioStreaming = false;
volatile unsigned long lastBtAudioMs = 0;

// Hardware-Monitoring & CPU-Auslastung
uint32_t loopWorkUsAcc    = 0;
uint32_t loopTotalUsAcc   = 0;
uint32_t maxLoopJitterUs  = 0;
float    cpuLoadPct       = 0.0f;
unsigned long lastCpuCalcMs = 0;
unsigned long lastHealthCheckMs = 0;
unsigned long btConnectedAtMs   = 0;
bool     btRamLogged      = false;
bool     lowHeapWarned    = false;
char     cachedBtName[32] = "";

// Kompakte 60-Minuten Statistik-Ringpuffer (189 Bytes statt 304 Bytes!)
uint8_t  histPeak[60]       = {0};
uint8_t  histLimitHits[60]  = {0};
uint8_t  histBtDrops[60]    = {0};
uint64_t histActiveBits     = 0ULL;
uint8_t  histIdx            = 0;
unsigned long lastMinuteMs  = 0;

volatile float curMinPeak = 0.0f;
volatile uint16_t curMinLimitEvents = 0;
volatile bool curMinHadAudio = false;
bool wasLimitActive = false;
bool wasBtConnected = false;

float envLevel = 0.0f;
float adcDcOffset = 2048.0f;

// Smart-Noise-Gate Zustand
float gateEnv       = 0.0f;
float gateGain      = 1.0f;
float gateOpenLin   = 0.0f;
float gateCloseLin  = 0.0f;
uint32_t gateHoldSamples = 0;

// Sub-Harmonic-Synthesizer Zustand
float subHarmEnv      = 0.0f;
float subHarmPrevBp   = 0.0f;
float subHarmFlipSign = 1.0f;
float subHarmMix      = 0.0f;

// Line-In Audio-Delay Ringpuffer (0..120 ms bei 44.1 kHz -> max 5292 Samples = ~10.3 KB, nur im Line-In allokiert!)
#define MAX_DELAY_SAMPLES 5292
int16_t* delayRingBuf  = nullptr;
uint32_t delayWriteIdx = 0;

struct Biquad {
  float b0, b1, b2, a1, a2;
  float z1 = 0.0f, z2 = 0.0f;

  void setLowPass(float fs, float fc, float Q) {
    float w0 = 2.0f * (float)M_PI * fc / fs;
    float alpha = sinf(w0) / (2.0f * Q);
    float cosw0 = cosf(w0);
    float a0 = 1.0f + alpha;
    b0 = ((1.0f - cosw0) * 0.5f) / a0;
    b1 = (1.0f - cosw0) / a0;
    b2 = ((1.0f - cosw0) * 0.5f) / a0;
    a1 = (-2.0f * cosw0) / a0;
    a2 = (1.0f - alpha) / a0;
  }

  void setHighPass(float fs, float fc, float Q) {
    float w0 = 2.0f * (float)M_PI * fc / fs;
    float alpha = sinf(w0) / (2.0f * Q);
    float cosw0 = cosf(w0);
    float a0 = 1.0f + alpha;
    b0 = ((1.0f + cosw0) * 0.5f) / a0;
    b1 = (-(1.0f + cosw0)) / a0;
    b2 = ((1.0f + cosw0) * 0.5f) / a0;
    a1 = (-2.0f * cosw0) / a0;
    a2 = (1.0f - alpha) / a0;
  }

  void setBandPass(float fs, float fc, float Q) {
    float w0 = 2.0f * (float)M_PI * fc / fs;
    float alpha = sinf(w0) / (2.0f * Q);
    float cosw0 = cosf(w0);
    float a0 = 1.0f + alpha;
    b0 = alpha / a0;
    b1 = 0.0f;
    b2 = -alpha / a0;
    a1 = (-2.0f * cosw0) / a0;
    a2 = (1.0f - alpha) / a0;
  }

  void setPeakingEQ(float fs, float fc, float Q, float dbGain) {
    if (fabsf(dbGain) < 0.1f) {
      b0 = 1.0f; b1 = 0.0f; b2 = 0.0f; a1 = 0.0f; a2 = 0.0f;
      return;
    }
    float A = powf(10.0f, dbGain / 40.0f);
    float w0 = 2.0f * (float)M_PI * fc / fs;
    float alpha = sinf(w0) / (2.0f * Q);
    float cosw0 = cosf(w0);
    float a0 = 1.0f + alpha / A;
    b0 = (1.0f + alpha * A) / a0;
    b1 = (-2.0f * cosw0) / a0;
    b2 = (1.0f - alpha * A) / a0;
    a1 = (-2.0f * cosw0) / a0;
    a2 = (1.0f - alpha / A) / a0;
  }

  inline float process(float in) {
    float out = in * b0 + z1;
    z1 = in * b1 + z2 - a1 * out;
    z2 = in * b2 - a2 * out;
    return out;
  }
};

Biquad lpf[4];
Biquad hpf;
Biquad notchEq1;
Biquad notchEq2;
Biquad subHarmBp;
Biquad subHarmLp;
uint32_t currentSampleRate = 44100;
float linearGain = 2.0f;

static const float Q_VALUES[4] = { 0.50979558f, 0.60134489f, 0.89997622f, 2.56291545f };

void updateFilterCoefficients() {
  float fs = (float)currentSampleRate;
  for (uint8_t i = 0; i < 4; i++) {
    lpf[i].setLowPass(fs, cutoffHz, Q_VALUES[i]);
  }
  hpf.setHighPass(fs, subsonicHz, 0.70710678f);
  notchEq1.setPeakingEQ(fs, notch1Hz, notch1Q, notch1Db);
  notchEq2.setPeakingEQ(fs, notch2Hz, notch2Q, notch2Db);
  subHarmBp.setBandPass(fs, 72.0f, 1.4f);
  subHarmLp.setLowPass(fs, 45.0f, 0.70710678f);
  linearGain = powf(10.0f, gainDb / 20.0f);
  subHarmMix = ((float)subHarmPct / 100.0f) * 1.45f;

  if (gateThreshDb <= -64.5f) {
    gateOpenLin  = 0.0f;
    gateCloseLin = 0.0f;
  } else {
    gateOpenLin  = powf(10.0f, gateThreshDb / 20.0f) * 32767.0f;
    gateCloseLin = powf(10.0f, (gateThreshDb - 4.0f) / 20.0f) * 32767.0f;
  }
}

void scheduleFlashSave(bool withReboot) {
  pendingFlashSave = true;
  flashSaveDueMs   = millis() + 200UL;
  if (withReboot) {
    pendingReboot = true;
    rebootDueMs   = millis() + 550UL;
  }
}

void executeFlashSaveNow() {
  setStage(20, 1);
  StoredSettings cfg;
  cfg.magic            = 0x53484B3BUL;
  cfg.activePreset     = activePreset;
  cfg.filterEnabled    = filterEnabled;
  cfg.inputMode        = inputMode;
  cfg.outputMode       = outputMode;
  cfg.keepAliveEnabled = keepAliveEnabled;
  cfg.delayEnabled     = delayEnabled;
  cfg.delayMs          = delayMs;
  strncpy(cfg.lang, uiLang, sizeof(cfg.lang) - 1);
  cfg.lang[sizeof(cfg.lang) - 1] = '\0';
  for (uint8_t i = 0; i < 4; i++) cfg.presets[i] = presets[i];

  waitIfI2sBusy();
  savingFlash = true;
  prefs.begin("shakercfg", false);
  size_t written = prefs.putBytes("blob11", &cfg, sizeof(cfg));
  prefs.putString("wssid", activeWifiSsid);
  prefs.putString("wpass", activeWifiPass);
  prefs.putString("btdev", btDeviceName);
  prefs.putBool("btauto", btAutoReconnect);
  prefs.putChar("btpwr", btTxPower);
  prefs.putBool("apen", apFallbackEn);
  prefs.putString("apssid", apWifiSsid);
  prefs.putString("appass", apWifiPass);
  prefs.putChar("wifipwr", wifiTxPower);
  prefs.end();
  savingFlash = false;

  if (written == sizeof(cfg)) {
    addLog(1, "Einstellungen im Flash gespeichert");
  } else {
    addLog(3, "Flash-Schreibfehler beim Speichern!");
  }
  setStage(10, 0);
}

const char* getPresetName(uint8_t idx) {
  if (idx == 0) return "Kino";
  if (idx == 1) return "Nacht";
  if (idx == 2) return "Musik";
  return "Gaming";
}

void loadPreset(uint8_t idx, bool persist) {
  if (idx > 3) return;
  activePreset = idx;
  cutoffHz     = presets[idx].cutoffHz;
  subsonicHz   = presets[idx].subsonicHz;
  gainDb       = presets[idx].gainDb;
  notch1Hz     = presets[idx].notch1Hz;
  notch1Db     = presets[idx].notch1Db;
  notch1Q      = presets[idx].notch1Q;
  notch2Hz     = presets[idx].notch2Hz;
  notch2Db     = presets[idx].notch2Db;
  notch2Q      = presets[idx].notch2Q;
  limiterPct   = presets[idx].limiterPct;
  subHarmPct   = presets[idx].subHarmPct;
  gateThreshDb = presets[idx].gateThreshDb;
  updateFilterCoefficients();
  if (persist) {
    char msg[44];
    snprintf_P(msg, sizeof(msg), PSTR("Preset gewechselt: %s"), getPresetName(idx));
    addLog(1, msg);
    scheduleFlashSave(false);
  }
}

void loadAllFromFlash() {
  StoredSettings cfg;
  char tmpBuf[68];

  prefs.begin("shakercfg", true);
  size_t len = prefs.getBytes("blob11", &cfg, sizeof(cfg));

  if (prefs.getString("wssid", tmpBuf, sizeof(tmpBuf)) > 0 && tmpBuf[0] != '\0') {
    strncpy(activeWifiSsid, tmpBuf, sizeof(activeWifiSsid) - 1);
    activeWifiSsid[sizeof(activeWifiSsid) - 1] = '\0';
    prefs.getString("wpass", activeWifiPass, sizeof(activeWifiPass));
  } else {
    strncpy(activeWifiSsid, DEFAULT_WIFI_SSID, sizeof(activeWifiSsid) - 1);
    strncpy(activeWifiPass, DEFAULT_WIFI_PASS, sizeof(activeWifiPass) - 1);
    activeWifiSsid[sizeof(activeWifiSsid) - 1] = '\0';
    activeWifiPass[sizeof(activeWifiPass) - 1] = '\0';
  }

  if (prefs.getString("btdev", tmpBuf, sizeof(tmpBuf)) > 0 && tmpBuf[0] != '\0') {
    strncpy(btDeviceName, tmpBuf, sizeof(btDeviceName) - 1);
    btDeviceName[sizeof(btDeviceName) - 1] = '\0';
  }

  btAutoReconnect = prefs.getBool("btauto", true);
  btTxPower       = (int8_t)constrain((int)prefs.getChar("btpwr", 5), 4, 7);
  apFallbackEn    = prefs.getBool("apen", true);

  if (prefs.getString("apssid", tmpBuf, sizeof(tmpBuf)) > 0 && tmpBuf[0] != '\0') {
    strncpy(apWifiSsid, tmpBuf, sizeof(apWifiSsid) - 1);
    apWifiSsid[sizeof(apWifiSsid) - 1] = '\0';
  }
  if (prefs.getString("appass", tmpBuf, sizeof(tmpBuf)) >= 8) {
    strncpy(apWifiPass, tmpBuf, sizeof(apWifiPass) - 1);
    apWifiPass[sizeof(apWifiPass) - 1] = '\0';
  }
  wifiTxPower = (int8_t)constrain((int)prefs.getChar("wifipwr", 78), 34, 78);
  prefs.end();

  if (len == sizeof(cfg) && cfg.magic == 0x53484B3BUL) {
    activePreset     = (cfg.activePreset <= 3) ? cfg.activePreset : 0;
    filterEnabled    = cfg.filterEnabled;
    inputMode        = (cfg.inputMode <= 2) ? cfg.inputMode : 0;
    outputMode       = (cfg.outputMode <= 1) ? cfg.outputMode : 0;
    keepAliveEnabled = cfg.keepAliveEnabled;
    delayEnabled     = cfg.delayEnabled;
    delayMs          = (cfg.delayMs <= 120) ? cfg.delayMs : 120;
    if (cfg.lang[0] != '\0') {
      strncpy(uiLang, cfg.lang, sizeof(uiLang) - 1);
      uiLang[sizeof(uiLang) - 1] = '\0';
    }
    for (uint8_t i = 0; i < 4; i++) presets[i] = cfg.presets[i];
  }
  loadPreset(activePreset, false);
}

void onAudioStateChanged(esp_a2d_audio_state_t state, void *ptr) {
  if (state == ESP_A2D_AUDIO_STATE_STARTED) {
    btAudioStreaming = true;
    lastBtAudioMs = millis();
  } else {
    btAudioStreaming = false;
    lastBtAudioMs = millis();
  }
}

inline int16_t processOutputSample(float sample) {
  // 1. Smart-Noise-Gate mit Hysterese, Hold & Soft-Fade (90 ms Release / 12 ms Attack)
  if (gateThreshDb > -64.5f) {
    float gAbs = fabsf(sample);
    if (gAbs > gateEnv) {
      gateEnv = 0.92f * gateEnv + 0.08f * gAbs;
    } else {
      gateEnv = 0.9985f * gateEnv + 0.0015f * gAbs;
    }

    if (gateEnv >= gateOpenLin) {
      gateHoldSamples = currentSampleRate / 5; // ~200 ms Hold gegen Flattern
      gateGain += 0.0020f;                     // ~11 ms weicher Attack
      if (gateGain > 1.0f) gateGain = 1.0f;
    } else if (gateEnv < gateCloseLin) {
      if (gateHoldSamples > 0) {
        gateHoldSamples--;
      } else {
        gateGain -= 0.00025f;                  // ~90 ms sanfter Soft-Fade auf 0
        if (gateGain < 0.0f) gateGain = 0.0f;
      }
    }
    sample *= gateGain;
  } else {
    gateGain = 1.0f;
  }

  // 2. Soft-Limiter
  float thresh = ((float)limiterPct / 100.0f) * 32767.0f;
  float absVal = fabsf(sample);

  if (absVal > envLevel) {
    envLevel = 0.85f * envLevel + 0.15f * absVal;
  } else {
    envLevel = 0.9992f * envLevel + 0.0008f * absVal;
  }

  bool limitingNow = false;
  if (envLevel > thresh && envLevel > 1.0f) {
    sample *= (thresh / envLevel);
    limitingNow = true;
  }

  if (sample > 32767.0f)  { sample = 32767.0f;  limitingNow = true; }
  if (sample < -32768.0f) { sample = -32768.0f; limitingNow = true; }

  if (limitingNow && !wasLimitActive && curMinLimitEvents < 65535) {
    curMinLimitEvents++;
  }
  wasLimitActive = limitingNow;

  float norm = fabsf(sample) / 32767.0f;
  if (norm > curMinPeak) curMinPeak = norm;
  if (norm > 0.015f) curMinHadAudio = true;

  int16_t outVal = (int16_t)sample;

  // 3. Optionales Audio-Delay (0..120 ms, ausschliesslich im Line-In Betrieb!)
  if (activeHwInputMode > 0 && delayEnabled && delayMs > 0 && delayRingBuf != nullptr) {
    uint32_t dSamples = ((uint32_t)delayMs * currentSampleRate) / 1000UL;
    if (dSamples >= MAX_DELAY_SAMPLES) dSamples = MAX_DELAY_SAMPLES - 1;
    delayRingBuf[delayWriteIdx] = outVal;
    uint32_t readIdx = (delayWriteIdx + MAX_DELAY_SAMPLES - dSamples) % MAX_DELAY_SAMPLES;
    outVal = delayRingBuf[readIdx];
    delayWriteIdx = (delayWriteIdx + 1) % MAX_DELAY_SAMPLES;
  }

  return outVal;
}

inline float runDspChain(float monoIn) {
  if (!filterEnabled) return monoIn;

  float sig = monoIn;

  // Optionaler Sub-Harmonic-Synthesizer (Oktavteiler aus 55..95 Hz Kick-Energie)
  if (subHarmPct > 0) {
    float bp = subHarmBp.process(monoIn);
    float absBp = fabsf(bp);
    if (absBp > subHarmEnv) {
      subHarmEnv = 0.96f * subHarmEnv + 0.04f * absBp;
    } else {
      subHarmEnv = 0.9993f * subHarmEnv + 0.0007f * absBp;
    }
    if (subHarmPrevBp <= 0.0f && bp > 25.0f) {
      subHarmFlipSign = -subHarmFlipSign;
    }
    subHarmPrevBp = bp;
    float subWave = subHarmLp.process(subHarmFlipSign * subHarmEnv);
    sig += subWave * subHarmMix;
  }

  sig = hpf.process(sig);
  for (uint8_t stage = 0; stage < 4; stage++) {
    sig = lpf[stage].process(sig);
  }
  sig = notchEq1.process(sig);
  sig = notchEq2.process(sig);
  return sig * linearGain;
}

float generateTestSample(float sr) {
  if (testMode == 3) {
    unsigned long elapsed = (millis() - kickCycleStart) % 1500UL;
    if (elapsed > 220UL) return 0.0f;
    float env = sinf((float)M_PI * ((float)elapsed / 220.0f));
    float s = sinf(testPhase) * 28000.0f * env;
    testPhase += 2.0f * (float)M_PI * 35.0f / sr;
    if (testPhase >= 2.0f * (float)M_PI) testPhase -= 2.0f * (float)M_PI;
    return s;
  } else {
    float s = sinf(testPhase) * 18000.0f;
    testPhase += 2.0f * (float)M_PI * testFreq / sr;
    if (testPhase >= 2.0f * (float)M_PI) testPhase -= 2.0f * (float)M_PI;
    return s;
  }
}

void audioStreamFilter(const uint8_t *data, uint32_t length) {
  if (length == 0) return;
  if (savingFlash || pendingReboot) {
    btAudioStreaming = true;
    lastBtAudioMs = millis();
    memset((void*)data, 0, length);
    return;
  }
  i2sBusy = true;
  btAudioStreaming = true;
  lastBtAudioMs = millis();

  uint32_t sr = a2dp_sink.sample_rate();
  if (sr > 0 && sr != currentSampleRate) {
    currentSampleRate = sr;
    updateFilterCoefficients();
  }

  int16_t *samples = (int16_t *)data;
  uint32_t numFrames = length / 4;

  for (uint32_t i = 0; i < numFrames; i++) {
    float sig = 0.0f;
    if (testMode > 0) {
      sig = generateTestSample((float)currentSampleRate);
      if (testMode == 3) sig = runDspChain(sig);
    } else {
      float mono = ((float)samples[i * 2] + (float)samples[i * 2 + 1]) * 0.5f;
      sig = runDspChain(mono);
    }
    int16_t outSample = processOutputSample(sig);
    samples[i * 2]     = outSample;
    samples[i * 2 + 1] = outSample;
  }
  i2sBusy = false;
}

void lineInAudioTask(void* param) {
  const uint8_t BLOCK_FRAMES = 128;
  int16_t txBuf[BLOCK_FRAMES * 2];
  uint16_t adcDmaBuf[BLOCK_FRAMES];
  int16_t i2sRxBuf[BLOCK_FRAMES * 2];

  // Hardware-Ports einmalig aus dem Boot-Zustand bestimmen (niemals live umschalten!)
  const uint8_t hwIn  = activeHwInputMode;
  const uint8_t hwOut = activeHwOutputMode;

  i2s_port_t txPort = I2S_NUM_0;
  i2s_port_t rxPort = I2S_NUM_0;

  if (hwIn == 1 && hwOut == 1) {
    rxPort = I2S_NUM_0;
    txPort = I2S_NUM_1;
  } else if (hwIn == 2 && hwOut == 0) {
    txPort = I2S_NUM_0;
    rxPort = I2S_NUM_1;
  } else {
    txPort = I2S_NUM_0;
    rxPort = I2S_NUM_0;
  }

  for (;;) {
    if (savingFlash || pendingReboot) {
      i2sBusy = false;
      vTaskDelay(pdMS_TO_TICKS(8));
      continue;
    }

    i2sBusy = true;

    if (testMode > 0) {
      for (uint8_t i = 0; i < BLOCK_FRAMES; i++) {
        float sig = generateTestSample(44100.0f);
        if (testMode == 3) sig = runDspChain(sig);
        int16_t s = processOutputSample(sig);
        txBuf[i * 2]     = s;
        txBuf[i * 2 + 1] = s;
      }
    } else if (hwIn == 1) {
      if (hwOut == 1) {
        size_t bytesRead = 0;
        esp_err_t rErr = i2s_read(rxPort, adcDmaBuf, sizeof(adcDmaBuf), &bytesRead, pdMS_TO_TICKS(50));
        if (rErr != ESP_OK || bytesRead == 0) {
          i2sBusy = false;
          vTaskDelay(pdMS_TO_TICKS(5));
          continue;
        }
        uint16_t frames = bytesRead / 2;
        for (uint16_t i = 0; i < frames; i++) {
          float raw = (float)(adcDmaBuf[i] & 0x0FFF);
          adcDcOffset = 0.9992f * adcDcOffset + 0.0008f * raw;
          float mono = (raw - adcDcOffset) * 16.0f;
          int16_t s = processOutputSample(runDspChain(mono));
          txBuf[i * 2]     = s;
          txBuf[i * 2 + 1] = s;
        }
      } else {
        for (uint8_t i = 0; i < BLOCK_FRAMES; i += 4) {
          float raw = (float)adc1_get_raw(ADC1_CHANNEL_6);
          adcDcOffset = 0.997f * adcDcOffset + 0.003f * raw;
          float mono = (raw - adcDcOffset) * 16.0f;
          for (uint8_t k = 0; k < 4; k++) {
            int16_t s = processOutputSample(runDspChain(mono));
            txBuf[(i + k) * 2]     = s;
            txBuf[(i + k) * 2 + 1] = s;
          }
        }
      }
    } else {
      size_t bytesRead = 0;
      esp_err_t rErr = i2s_read(rxPort, i2sRxBuf, sizeof(i2sRxBuf), &bytesRead, pdMS_TO_TICKS(50));
      if (rErr != ESP_OK || bytesRead == 0) {
        i2sBusy = false;
        vTaskDelay(pdMS_TO_TICKS(5));
        continue;
      }
      uint16_t frames = bytesRead / 4;
      for (uint16_t i = 0; i < frames; i++) {
        float mono = ((float)i2sRxBuf[i * 2] + (float)i2sRxBuf[i * 2 + 1]) * 0.5f;
        int16_t s = processOutputSample(runDspChain(mono));
        txBuf[i * 2]     = s;
        txBuf[i * 2 + 1] = s;
      }
    }

    size_t bytesWritten = 0;
    i2s_write(txPort, txBuf, sizeof(txBuf), &bytesWritten, pdMS_TO_TICKS(50));
    i2sBusy = false;
  }
}

void update60MinStats() {
  uint8_t pk = (uint8_t)min(100, (int)roundf(curMinPeak * 100.0f));
  histPeak[histIdx]      = pk;
  histLimitHits[histIdx] = (curMinLimitEvents > 255U) ? 255U : (uint8_t)curMinLimitEvents;
  if (curMinHadAudio) histActiveBits |= (1ULL << histIdx);
  else                histActiveBits &= ~(1ULL << histIdx);

  if (millis() - lastMinuteMs >= 60000UL) {
    lastMinuteMs += 60000UL;
    histIdx = (histIdx + 1) % 60;
    histPeak[histIdx]      = 0;
    histLimitHits[histIdx] = 0;
    histBtDrops[histIdx]   = 0;
    histActiveBits        &= ~(1ULL << histIdx);
    curMinPeak             = 0.0f;
    curMinLimitEvents      = 0;
    curMinHadAudio         = false;
  }
}

// ==========================================================
// GZIP-komprimierte Weboberflächen im PROGMEM
// ==========================================================
__INDEX_GZ_ARRAY__
__SETTINGS_GZ_ARRAY__
__LOGS_GZ_ARRAY__
__SETUP_GZ_ARRAY__

const char CAPTIVE_REDIRECT_HTML[] PROGMEM =
  "<!DOCTYPE html><html><head><meta http-equiv='refresh' content='0;url=http://192.168.4.1/setup'></head>"
  "<body><a href='http://192.168.4.1/setup'>Shaker-DSP Ersteinrichtung &ouml;ffnen</a></body></html>";

void sendNoCacheHeaders() {
  server.sendHeader(F("Cache-Control"), F("no-store"));
  server.sendHeader(F("Connection"), F("close"));
}

// Null-Heap-Allokation: sendet direkt aus statischem jsonBuf bzw. PROGMEM ohne String-Kopie!
void sendJsonBuf(int code, size_t len) {
  if (len >= sizeof(jsonBuf)) len = sizeof(jsonBuf) - 1;
  jsonBuf[len] = '\0';
  server.send_P(code, PSTR("application/json"), jsonBuf, len);
}

void sendStaticJson(int code, PGM_P pgmJson) {
  server.send_P(code, PSTR("application/json"), pgmJson, strlen_P(pgmJson));
}

void sendProgmemGz(uint16_t pageId, const char* uri, const uint8_t* gzData, size_t gzLen) {
  setLastUri(uri);
  setStage(30, pageId);
  sendNoCacheHeaders();
  server.sendHeader(F("Content-Encoding"), F("gzip"));
  server.setContentLength(gzLen);
  server.send(200, "text/html", "");
  WiFiClient client = server.client();
  uint8_t chunk[512];
  size_t sent = 0;
  while (sent < gzLen && client.connected()) {
    size_t n = gzLen - sent;
    if (n > sizeof(chunk)) n = sizeof(chunk);
    memcpy_P(chunk, gzData + sent, n);
    size_t w = client.write(chunk, n);
    if (w == 0) break;
    sent += w;
    delay(0);
  }
  setStage(10, 0);
}

void handleSetupPage() {
  sendProgmemGz(4, "/setup", SETUP_HTML_GZ, SETUP_HTML_GZ_LEN);
}

void handleRoot() {
  if (apModeActive && !server.hasArg("dsp")) {
    handleSetupPage();
    return;
  }
  sendProgmemGz(1, "/", INDEX_HTML_GZ, INDEX_HTML_GZ_LEN);
}

void handleCaptivePortalRedirect() {
  markWebActivity(350UL);
  sendNoCacheHeaders();
  server.sendHeader(F("Location"), F("http://192.168.4.1/setup"), true);
  server.send_P(302, PSTR("text/html"), CAPTIVE_REDIRECT_HTML, sizeof(CAPTIVE_REDIRECT_HTML) - 1);
}

void handleSettingsPage() {
  sendProgmemGz(2, "/settings", SETTINGS_HTML_GZ, SETTINGS_HTML_GZ_LEN);
}

void handleLogsPage() {
  sendProgmemGz(3, "/logs", LOGS_HTML_GZ, LOGS_HTML_GZ_LEN);
}

void sendStatusJson(bool rebootFlag, bool includeChart) {
  markWebActivity(300UL);
  setLastUri(includeChart ? "/api/status?full" : "/api/status");
  setStage(31, includeChart ? 2 : 1);
  update60MinStats();
  sendNoCacheHeaders();

  const char* pName = getPresetName(activePreset);
  uint32_t heapKb = ESP.getFreeHeap() / 1024UL;
  bool btConn = (activeHwInputMode == 0) ? a2dp_sink.is_connected() : false;

  char timeStr[12];
  formatNowTimeStr(timeStr, sizeof(timeStr));

  IPAddress ip = WiFi.localIP();
  char ipStr[18];
  snprintf(ipStr, sizeof(ipStr), "%u.%u.%u.%u", ip[0], ip[1], ip[2], ip[3]);

  int off = snprintf_P(jsonBuf, sizeof(jsonBuf),
    PSTR("{\"ver\":\"%s\",\"reboot\":%s,\"preset\":%u,\"preset_name\":\"%s\","
         "\"cutoff\":%.1f,\"subsonic\":%.1f,\"gain\":%.1f,\"subharm\":%u,\"gatedb\":%.1f,"
         "\"notchhz\":%.1f,\"notchdb\":%.1f,\"notchq\":%.1f,"
         "\"notch1hz\":%.1f,\"notch1db\":%.1f,\"notch1q\":%.1f,"
         "\"notch2hz\":%.1f,\"notch2db\":%.1f,\"notch2q\":%.1f,"
         "\"limiter\":%u,\"en\":%s,\"inmode\":%u,\"outmode\":%u,"
         "\"delay_en\":%s,\"delay_ms\":%u,"
         "\"bt_conn\":%s,\"bt_name\":\"%s\",\"sr\":%lu,\"heap_kb\":%lu,\"time_str\":\"%s\",\"has_crash\":%s,\"wifi_override\":%s,\"ip\":\"%s\""),
    FW_VERSION,
    rebootFlag ? "true" : "false",
    (unsigned)activePreset, pName,
    cutoffHz, subsonicHz, gainDb, (unsigned)subHarmPct, gateThreshDb,
    notch1Hz, notch1Db, notch1Q,
    notch1Hz, notch1Db, notch1Q,
    notch2Hz, notch2Db, notch2Q,
    (unsigned)limiterPct,
    filterEnabled ? "true" : "false",
    (unsigned)inputMode, (unsigned)outputMode,
    delayEnabled ? "true" : "false",
    (unsigned)delayMs,
    btConn ? "true" : "false",
    btConn ? cachedBtName : "",
    (unsigned long)currentSampleRate,
    (unsigned long)heapKb,
    timeStr,
    lastResetWasCrash ? "true" : "false",
    wifiOverrideActive ? "true" : "false",
    ipStr
  );

  if (!includeChart) {
    if (off > 0 && off < (int)sizeof(jsonBuf) - 2) {
      jsonBuf[off++] = '}';
      jsonBuf[off]   = '\0';
    }
    sendJsonBuf(200, (size_t)off);
    setStage(10, 0);
    return;
  }

  uint8_t maxPeak = 0;
  uint32_t totalLimits = 0;
  uint8_t activeMins = 0;
  uint16_t totalDrops = 0;

  for (uint8_t i = 0; i < 60; i++) {
    uint8_t slot = (histIdx + 1 + i) % 60;
    if (histPeak[slot] > maxPeak) maxPeak = histPeak[slot];
    totalLimits += histLimitHits[slot];
    if ((histActiveBits >> slot) & 1ULL) activeMins++;
    totalDrops += histBtDrops[slot];
  }

  if (off > 0 && off < (int)sizeof(jsonBuf) - 420) {
    off += snprintf_P(jsonBuf + off, sizeof(jsonBuf) - off,
      PSTR(",\"max_peak\":%u,\"limit_hits\":%lu,\"active_mins\":%u,\"bt_drops\":%u,\"hist\":["),
      maxPeak, (unsigned long)totalLimits, activeMins, totalDrops);

    for (uint8_t i = 0; i < 60 && off < (int)sizeof(jsonBuf) - 140; i++) {
      uint8_t slot = (histIdx + 1 + i) % 60;
      off += snprintf(jsonBuf + off, sizeof(jsonBuf) - off, "%s%u", i ? "," : "", histPeak[slot]);
    }

    off += snprintf_P(jsonBuf + off, sizeof(jsonBuf) - off, PSTR("],\"hist_lim\":["));
    for (uint8_t i = 0; i < 60 && off < (int)sizeof(jsonBuf) - 8; i++) {
      uint8_t slot = (histIdx + 1 + i) % 60;
      off += snprintf(jsonBuf + off, sizeof(jsonBuf) - off, "%s%u", i ? "," : "", histLimitHits[slot] > 0 ? 1 : 0);
    }
    if (off < (int)sizeof(jsonBuf) - 3) {
      jsonBuf[off++] = ']';
      jsonBuf[off++] = '}';
      jsonBuf[off]   = '\0';
    }
  }

  sendJsonBuf(200, (size_t)off);
  setStage(10, 0);
}

void sanitizeJsonStr(const char* src, char* dst, size_t maxLen) {
  size_t o = 0;
  for (size_t k = 0; src[k] != '\0' && o + 1 < maxLen; k++) {
    char c = src[k];
    if (c == '"' || c == '\\') dst[o++] = '\'';
    else if ((uint8_t)c >= 32) dst[o++] = c;
  }
  dst[o] = '\0';
}

void handleApiSysInfo() {
  markWebActivity(300UL);
  setLastUri("/api/sysinfo");
  setStage(33, 1);
  sendNoCacheHeaders();

  IPAddress ip = apModeActive ? WiFi.softAPIP() : WiFi.localIP();
  char ipStr[18];
  snprintf(ipStr, sizeof(ipStr), "%u.%u.%u.%u", ip[0], ip[1], ip[2], ip[3]);

  char cleanSsid[36], cleanBtDev[32], cleanPeer[36], cleanApSsid[28], cleanApPass[28];
  sanitizeJsonStr(activeWifiSsid, cleanSsid, sizeof(cleanSsid));
  sanitizeJsonStr(btDeviceName, cleanBtDev, sizeof(cleanBtDev));
  sanitizeJsonStr(cachedBtName, cleanPeer, sizeof(cleanPeer));
  sanitizeJsonStr(apWifiSsid, cleanApSsid, sizeof(cleanApSsid));
  sanitizeJsonStr(apWifiPass, cleanApPass, sizeof(cleanApPass));

  bool btConn = (activeHwInputMode == 0) ? a2dp_sink.is_connected() : false;
  uint8_t mac[6] = {0};
  WiFi.macAddress(mac);
  char macStr[20];
  snprintf(macStr, sizeof(macStr), "%02X:%02X:%02X:%02X:%02X:%02X", mac[0], mac[1], mac[2], mac[3], mac[4], mac[5]);

  int off = snprintf_P(jsonBuf, sizeof(jsonBuf),
    PSTR("{\"ver\":\"%s\",\"inmode\":%u,\"outmode\":%u,\"ka_en\":%s,\"lang\":\"%s\","
         "\"bt_dev\":\"%s\",\"bt_auto\":%s,\"bt_pwr\":%d,\"bt_conn\":%s,\"bt_peer\":\"%s\","
         "\"wifi_pwr\":%d,\"ap_en\":%s,\"ap_active\":%s,\"ap_ssid\":\"%s\",\"ap_pass\":\"%s\","
         "\"ssid\":\"%s\",\"ip\":\"%s\",\"rssi\":%d,\"mac\":\"%s\"}"),
    FW_VERSION,
    (unsigned)inputMode,
    (unsigned)outputMode,
    keepAliveEnabled ? "true" : "false",
    uiLang,
    cleanBtDev,
    btAutoReconnect ? "true" : "false",
    (int)btTxPower,
    btConn ? "true" : "false",
    cleanPeer,
    (int)wifiTxPower,
    apFallbackEn ? "true" : "false",
    apModeActive ? "true" : "false",
    cleanApSsid,
    cleanApPass,
    cleanSsid,
    ipStr,
    (WiFi.status() == WL_CONNECTED) ? WiFi.RSSI() : -100,
    macStr
  );
  sendJsonBuf(200, (size_t)off);
  setStage(10, 0);
}

void handleApiSysSave() {
  markWebActivity(350UL);
  setLastUri("/api/syssave");
  setStage(34, 1);
  uint8_t newIn  = server.hasArg("inmode")  ? (uint8_t)constrain(server.arg("inmode").toInt(), 0, 2)  : inputMode;
  uint8_t newOut = server.hasArg("outmode") ? (uint8_t)constrain(server.arg("outmode").toInt(), 0, 1) : outputMode;
  bool    newKa  = server.hasArg("kaen");

  char tmp[68];

  if (server.hasArg("lang")) {
    copyTrimmedStr(tmp, sizeof(tmp), server.arg("lang").c_str());
    if (tmp[0] != '\0' && strlen(tmp) < sizeof(uiLang)) {
      strcpy(uiLang, tmp);
    }
  }

  bool btNameChanged = false;
  if (server.hasArg("btdev")) {
    copyTrimmedStr(tmp, sizeof(tmp), server.arg("btdev").c_str());
    if (tmp[0] != '\0' && strlen(tmp) < sizeof(btDeviceName)) {
      if (strcmp(btDeviceName, tmp) != 0) {
        strcpy(btDeviceName, tmp);
        btNameChanged = true;
      }
    }
  }

  btAutoReconnect = server.hasArg("btauto");
  if (activeHwInputMode == 0) {
    a2dp_sink.set_auto_reconnect(btAutoReconnect);
  }

  if (server.hasArg("btpwr")) {
    int8_t newBtPwr = (int8_t)constrain(server.arg("btpwr").toInt(), 4, 7);
    if (newBtPwr != btTxPower) {
      btTxPower = newBtPwr;
      if (activeHwInputMode == 0) {
        esp_bredr_tx_power_set((esp_power_level_t)btTxPower, (esp_power_level_t)btTxPower);
      }
    }
  }

  if (server.hasArg("wifipwr")) {
    int8_t newWifiPwr = (int8_t)constrain(server.arg("wifipwr").toInt(), 34, 78);
    if (newWifiPwr != wifiTxPower) {
      wifiTxPower = newWifiPwr;
      WiFi.setTxPower((wifi_power_t)wifiTxPower);
    }
  }

  apFallbackEn = server.hasArg("apen");
  if (server.hasArg("apssid")) {
    copyTrimmedStr(tmp, sizeof(tmp), server.arg("apssid").c_str());
    if (tmp[0] != '\0' && strlen(tmp) < sizeof(apWifiSsid)) {
      strcpy(apWifiSsid, tmp);
    }
  }
  if (server.hasArg("appass")) {
    copyTrimmedStr(tmp, sizeof(tmp), server.arg("appass").c_str());
    size_t aLen = strlen(tmp);
    if (aLen > 0 && aLen < 8) {
      sendNoCacheHeaders();
      sendStaticJson(400, PSTR("{\"ok\":false,\"err\":\"AP-Passwort muss mindestens 8 Zeichen lang sein\"}"));
      setStage(10, 0);
      return;
    }
    if (aLen >= 8 && aLen < sizeof(apWifiPass)) {
      strcpy(apWifiPass, tmp);
    }
  }

  bool wifiChanged = false;
  if (server.hasArg("ssid")) {
    copyTrimmedStr(tmp, sizeof(tmp), server.arg("ssid").c_str());
    if (tmp[0] != '\0' && strlen(tmp) < sizeof(activeWifiSsid)) {
      if (strcmp(activeWifiSsid, tmp) != 0 || apModeActive) {
        strcpy(activeWifiSsid, tmp);
        wifiChanged = true;
      }
      if (server.hasArg("pass")) {
        const char* pRaw = server.arg("pass").c_str();
        size_t pLen = strlen(pRaw);
        if ((pLen > 0 || strcmp(activeWifiSsid, tmp) != 0) && pLen < sizeof(activeWifiPass)) {
          strcpy(activeWifiPass, pRaw);
        }
        wifiChanged = true;
      }
    }
  } else if (apModeActive && server.hasArg("pass")) {
    const char* pRaw = server.arg("pass").c_str();
    size_t pLen = strlen(pRaw);
    if (pLen > 0 && pLen < sizeof(activeWifiPass)) {
      strcpy(activeWifiPass, pRaw);
      wifiChanged = true;
    }
  }

  bool needReboot = (newIn != inputMode) || (newIn != activeHwInputMode) ||
                    (newOut != outputMode) || (newOut != activeHwOutputMode) ||
                    (newKa != keepAliveEnabled) || (newKa != activeHwKeepAlive) ||
                    wifiChanged || btNameChanged;
  inputMode        = newIn;
  outputMode       = newOut;
  keepAliveEnabled = newKa;

  if (needReboot) {
    pendingReboot = true;
    rebootDueMs   = millis() + 450UL;
  }

  if (wifiChanged) {
    addLog(2, "WLAN-Zugangsdaten geändert – Neustart");
  } else if (btNameChanged) {
    addLog(2, "Bluetooth-Name geändert – Neustart");
  } else if (needReboot) {
    addLog(2, "Audio-Routing geändert – Neustart");
  }

  sendNoCacheHeaders();
  int off = snprintf_P(jsonBuf, sizeof(jsonBuf), PSTR("{\"ok\":true,\"reboot\":%s}"), needReboot ? "true" : "false");
  sendJsonBuf(200, (size_t)off);

  if (needReboot) {
    executeFlashSaveNow();
  } else {
    scheduleFlashSave(false);
  }
  setStage(10, 0);
}

void handleApiBackup() {
  markWebActivity(350UL);
  setLastUri("/api/backup");
  setStage(35, 1);
  sendNoCacheHeaders();
  server.sendHeader(F("Content-Disposition"), F("attachment; filename=\"shaker-dsp-backup.ini\""));

  int off = snprintf_P(jsonBuf, sizeof(jsonBuf),
    PSTR("; Shaker DSP Pro Konfigurations-Backup\r\n"
         "[system]\r\n"
         "version=%s\r\n"
         "lang=%s\r\n"
         "active_preset=%u\r\n"
         "filter_enabled=%d\r\n\r\n"
         "[hardware]\r\n"
         "input_mode=%u\r\n"
         "output_mode=%u\r\n"
         "keep_alive=%d\r\n"
         "delay_en=%d\r\n"
         "delay_ms=%u\r\n\r\n"
         "[bluetooth]\r\n"
         "dev_name=%s\r\n"
         "auto_reconnect=%d\r\n"
         "tx_power=%d\r\n\r\n"
         "[wifi]\r\n"
         "ssid=%s\r\n"
         "pass=%s\r\n"
         "tx_power=%d\r\n"
         "ap_enabled=%d\r\n"
         "ap_ssid=%s\r\n"
         "ap_pass=%s\r\n"),
    FW_VERSION,
    uiLang,
    (unsigned)activePreset,
    filterEnabled ? 1 : 0,
    (unsigned)inputMode,
    (unsigned)outputMode,
    keepAliveEnabled ? 1 : 0,
    delayEnabled ? 1 : 0,
    (unsigned)delayMs,
    btDeviceName,
    btAutoReconnect ? 1 : 0,
    (int)btTxPower,
    activeWifiSsid,
    activeWifiPass,
    (int)wifiTxPower,
    apFallbackEn ? 1 : 0,
    apWifiSsid,
    apWifiPass
  );

  for (uint8_t i = 0; i < 4; i++) {
    if (off >= (int)sizeof(jsonBuf) - 210) break;
    off += snprintf_P(jsonBuf + off, sizeof(jsonBuf) - off,
      PSTR("\r\n[preset_%u]\r\n"
           "name=%s\r\n"
           "cutoff=%.1f\r\n"
           "subsonic=%.1f\r\n"
           "gain=%.1f\r\n"
           "sub_harm=%u\r\n"
           "gate_db=%.1f\r\n"
           "notch_hz=%.1f\r\n"
           "notch_db=%.1f\r\n"
           "notch_q=%.1f\r\n"
           "notch2_hz=%.1f\r\n"
           "notch2_db=%.1f\r\n"
           "notch2_q=%.1f\r\n"
           "limiter=%u\r\n"),
      (unsigned)(i + 1),
      getPresetName(i),
      presets[i].cutoffHz,
      presets[i].subsonicHz,
      presets[i].gainDb,
      (unsigned)presets[i].subHarmPct,
      presets[i].gateThreshDb,
      presets[i].notch1Hz,
      presets[i].notch1Db,
      presets[i].notch1Q,
      presets[i].notch2Hz,
      presets[i].notch2Db,
      presets[i].notch2Q,
      (unsigned)presets[i].limiterPct
    );
  }

  jsonBuf[off] = '\0';
  server.send_P(200, PSTR("text/plain; charset=utf-8"), jsonBuf, (size_t)off);
  setStage(10, 0);
}

void handleApiWifiScan() {
  markWebActivity(2500UL);
  setLastUri("/api/wifiscan");
  setStage(37, 1);
  sendNoCacheHeaders();

  if (apModeActive) {
    WiFi.mode(WIFI_AP_STA);
    delay(60);
  }

  int n = WiFi.scanNetworks(false, false, false, 120);
  if (n < 0) n = 0;

  uint8_t order[24];
  uint8_t cnt = (n > 24) ? 24 : (uint8_t)n;
  for (uint8_t i = 0; i < cnt; i++) order[i] = i;
  for (uint8_t i = 0; i + 1 < cnt; i++) {
    for (uint8_t j = i + 1; j < cnt; j++) {
      if (WiFi.RSSI(order[j]) > WiFi.RSSI(order[i])) {
        uint8_t tmp = order[i];
        order[i] = order[j];
        order[j] = tmp;
      }
    }
  }

  char seen[12][33];
  uint8_t seenCount = 0;
  int off = snprintf_P(jsonBuf, sizeof(jsonBuf), PSTR("{\"ok\":true,\"nets\":["));
  bool first = true;
  char ssidTmp[36];

  for (uint8_t i = 0; i < cnt && seenCount < 12; i++) {
    copyTrimmedStr(ssidTmp, sizeof(ssidTmp), WiFi.SSID(order[i]).c_str());
    if (ssidTmp[0] == '\0' || strlen(ssidTmp) >= 33) continue;

    bool dup = false;
    for (uint8_t k = 0; k < seenCount; k++) {
      if (strcmp(seen[k], ssidTmp) == 0) { dup = true; break; }
    }
    if (dup) continue;

    strcpy(seen[seenCount++], ssidTmp);

    char cleanSsid[40];
    sanitizeJsonStr(ssidTmp, cleanSsid, sizeof(cleanSsid));
    int rssi = WiFi.RSSI(order[i]);
    bool enc = (WiFi.encryptionType(order[i]) != WIFI_AUTH_OPEN);

    if (off < (int)sizeof(jsonBuf) - 85) {
      off += snprintf_P(jsonBuf + off, sizeof(jsonBuf) - off,
        PSTR("%s{\"ssid\":\"%s\",\"rssi\":%d,\"enc\":%s}"),
        first ? "" : ",", cleanSsid, rssi, enc ? "true" : "false");
      first = false;
    }
  }

  if (off < (int)sizeof(jsonBuf) - 4) {
    jsonBuf[off++] = ']';
    jsonBuf[off++] = '}';
    jsonBuf[off]   = '\0';
  }

  WiFi.scanDelete();
  if (apModeActive) {
    WiFi.mode(WIFI_AP);
  }

  sendJsonBuf(200, (size_t)off);
  setStage(10, 0);
}

void handleApiSetup() {
  markWebActivity(450UL);
  setLastUri("/api/setup");
  setStage(38, 1);
  sendNoCacheHeaders();

  if (!server.hasArg("ssid")) {
    sendStaticJson(400, PSTR("{\"ok\":false,\"err\":\"Bitte WLAN-Namen (SSID) eingeben\"}"));
    setStage(10, 0);
    return;
  }

  char sTmp[40];
  copyTrimmedStr(sTmp, sizeof(sTmp), server.arg("ssid").c_str());
  if (sTmp[0] == '\0' || strlen(sTmp) >= sizeof(activeWifiSsid)) {
    sendStaticJson(400, PSTR("{\"ok\":false,\"err\":\"WLAN-Name ungueltig\"}"));
    setStage(10, 0);
    return;
  }

  const char* pRaw = server.hasArg("pass") ? server.arg("pass").c_str() : "";
  if (strlen(pRaw) >= sizeof(activeWifiPass)) {
    sendStaticJson(400, PSTR("{\"ok\":false,\"err\":\"WLAN-Passwort zu lang\"}"));
    setStage(10, 0);
    return;
  }

  char apTmp[32];
  if (server.hasArg("appass")) {
    copyTrimmedStr(apTmp, sizeof(apTmp), server.arg("appass").c_str());
    size_t aLen = strlen(apTmp);
    if (aLen > 0 && aLen < 8) {
      sendStaticJson(400, PSTR("{\"ok\":false,\"err\":\"AP-Passwort muss mindestens 8 Zeichen lang sein\"}"));
      setStage(10, 0);
      return;
    }
    if (aLen >= 8 && aLen < sizeof(apWifiPass)) {
      strcpy(apWifiPass, apTmp);
    }
  }

  if (server.hasArg("apssid")) {
    copyTrimmedStr(apTmp, sizeof(apTmp), server.arg("apssid").c_str());
    if (apTmp[0] != '\0' && strlen(apTmp) < sizeof(apWifiSsid)) {
      strcpy(apWifiSsid, apTmp);
    }
  }

  strcpy(activeWifiSsid, sTmp);
  strcpy(activeWifiPass, pRaw);

  addLog(2, "Ersteinrichtung: WLAN gespeichert – Neustart");
  pendingReboot = true;
  rebootDueMs   = millis() + 600UL;

  sendStaticJson(200, PSTR("{\"ok\":true,\"reboot\":true}"));
  executeFlashSaveNow();
  setStage(10, 0);
}

void handleApiRestore() {
  markWebActivity(450UL);
  setLastUri("/api/restore");
  setStage(36, 1);
  sendNoCacheHeaders();

  if (!server.hasArg("plain")) {
    sendStaticJson(400, PSTR("{\"ok\":false,\"err\":\"Keine Daten empfangen\"}"));
    setStage(10, 0);
    return;
  }

  const String& bodyRef = server.arg("plain");
  size_t bLen = bodyRef.length();
  if (bLen < 20 || bLen >= sizeof(jsonBuf) - 1) {
    sendStaticJson(400, PSTR("{\"ok\":false,\"err\":\"Dateigroesse ungueltig\"}"));
    setStage(10, 0);
    return;
  }

  memcpy(jsonBuf, bodyRef.c_str(), bLen);
  jsonBuf[bLen] = '\0';

  uint8_t section = 0; // 1=system, 2=hardware, 3=wifi, 4=bluetooth, 10..13=preset_1..4
  uint16_t parsedKeys = 0;

  char* line = strtok(jsonBuf, "\n");
  while (line != nullptr) {
    while (*line == ' ' || *line == '\t' || *line == '\r') line++;
    size_t len = strlen(line);
    while (len > 0 && (line[len - 1] == '\r' || line[len - 1] == ' ' || line[len - 1] == '\t')) {
      line[--len] = '\0';
    }

    if (len > 0 && line[0] != ';' && line[0] != '#') {
      if (line[0] == '[' && line[len - 1] == ']') {
        if (strcmp(line, "[system]") == 0) section = 1;
        else if (strcmp(line, "[hardware]") == 0) section = 2;
        else if (strcmp(line, "[wifi]") == 0) section = 3;
        else if (strcmp(line, "[bluetooth]") == 0) section = 4;
        else if (strcmp(line, "[preset_1]") == 0) section = 10;
        else if (strcmp(line, "[preset_2]") == 0) section = 11;
        else if (strcmp(line, "[preset_3]") == 0) section = 12;
        else if (strcmp(line, "[preset_4]") == 0) section = 13;
        else section = 0;
      } else {
        char* eq = strchr(line, '=');
        if (eq != nullptr && section > 0) {
          *eq = '\0';
          char* key = line;
          char* val = eq + 1;

          size_t klen = strlen(key);
          while (klen > 0 && (key[klen - 1] == ' ' || key[klen - 1] == '\t')) key[--klen] = '\0';
          while (*val == ' ' || *val == '\t') val++;

          if (section == 1) {
            if (strcmp(key, "lang") == 0 && strlen(val) > 0 && strlen(val) < sizeof(uiLang)) {
              strcpy(uiLang, val);
              parsedKeys++;
            } else if (strcmp(key, "active_preset") == 0) {
              activePreset = (uint8_t)constrain(atoi(val), 0, 3);
              parsedKeys++;
            } else if (strcmp(key, "filter_enabled") == 0) {
              filterEnabled = (atoi(val) != 0);
              parsedKeys++;
            }
          } else if (section == 2) {
            if (strcmp(key, "input_mode") == 0) {
              inputMode = (uint8_t)constrain(atoi(val), 0, 2);
              parsedKeys++;
            } else if (strcmp(key, "output_mode") == 0) {
              outputMode = (uint8_t)constrain(atoi(val), 0, 1);
              parsedKeys++;
            } else if (strcmp(key, "keep_alive") == 0) {
              keepAliveEnabled = (atoi(val) != 0);
              parsedKeys++;
            } else if (strcmp(key, "delay_en") == 0) {
              delayEnabled = (atoi(val) != 0);
              parsedKeys++;
            } else if (strcmp(key, "delay_ms") == 0) {
              delayMs = (uint8_t)constrain(atoi(val), 0, 120);
              parsedKeys++;
            }
          } else if (section == 3) {
            if (strcmp(key, "ssid") == 0 && strlen(val) > 0 && strlen(val) < sizeof(activeWifiSsid)) {
              strcpy(activeWifiSsid, val);
              parsedKeys++;
            } else if (strcmp(key, "pass") == 0 && strlen(val) < sizeof(activeWifiPass)) {
              strcpy(activeWifiPass, val);
              parsedKeys++;
            } else if (strcmp(key, "tx_power") == 0) {
              wifiTxPower = (int8_t)constrain(atoi(val), 34, 78);
              parsedKeys++;
            } else if (strcmp(key, "ap_enabled") == 0) {
              apFallbackEn = (atoi(val) != 0);
              parsedKeys++;
            } else if (strcmp(key, "ap_ssid") == 0 && strlen(val) > 0 && strlen(val) < sizeof(apWifiSsid)) {
              strcpy(apWifiSsid, val);
              parsedKeys++;
            } else if (strcmp(key, "ap_pass") == 0 && strlen(val) >= 8 && strlen(val) < sizeof(apWifiPass)) {
              strcpy(apWifiPass, val);
              parsedKeys++;
            }
          } else if (section == 4) {
            if (strcmp(key, "dev_name") == 0 && strlen(val) > 0 && strlen(val) < sizeof(btDeviceName)) {
              strcpy(btDeviceName, val);
              parsedKeys++;
            } else if (strcmp(key, "auto_reconnect") == 0) {
              btAutoReconnect = (atoi(val) != 0);
              parsedKeys++;
            } else if (strcmp(key, "tx_power") == 0) {
              btTxPower = (int8_t)constrain(atoi(val), 4, 7);
              parsedKeys++;
            }
          } else if (section >= 10 && section <= 13) {
            uint8_t pIdx = section - 10;
            if (strcmp(key, "cutoff") == 0) {
              presets[pIdx].cutoffHz = constrain((float)atof(val), 25.0f, 65.0f);
              parsedKeys++;
            } else if (strcmp(key, "subsonic") == 0) {
              presets[pIdx].subsonicHz = constrain((float)atof(val), 12.0f, 28.0f);
              parsedKeys++;
            } else if (strcmp(key, "gain") == 0) {
              presets[pIdx].gainDb = constrain((float)atof(val), -6.0f, 18.0f);
              parsedKeys++;
            } else if (strcmp(key, "sub_harm") == 0) {
              presets[pIdx].subHarmPct = (uint8_t)constrain(atoi(val), 0, 100);
              parsedKeys++;
            } else if (strcmp(key, "gate_db") == 0) {
              presets[pIdx].gateThreshDb = constrain((float)atof(val), -65.0f, -25.0f);
              parsedKeys++;
            } else if (strcmp(key, "notch_hz") == 0) {
              presets[pIdx].notch1Hz = constrain((float)atof(val), 25.0f, 80.0f);
              parsedKeys++;
            } else if (strcmp(key, "notch_db") == 0) {
              presets[pIdx].notch1Db = constrain((float)atof(val), -18.0f, 0.0f);
              parsedKeys++;
            } else if (strcmp(key, "notch_q") == 0) {
              presets[pIdx].notch1Q = constrain((float)atof(val), 1.0f, 10.0f);
              parsedKeys++;
            } else if (strcmp(key, "notch2_hz") == 0) {
              presets[pIdx].notch2Hz = constrain((float)atof(val), 25.0f, 80.0f);
              parsedKeys++;
            } else if (strcmp(key, "notch2_db") == 0) {
              presets[pIdx].notch2Db = constrain((float)atof(val), -18.0f, 0.0f);
              parsedKeys++;
            } else if (strcmp(key, "notch2_q") == 0) {
              presets[pIdx].notch2Q = constrain((float)atof(val), 1.0f, 10.0f);
              parsedKeys++;
            } else if (strcmp(key, "limiter") == 0) {
              presets[pIdx].limiterPct = (uint8_t)constrain(atoi(val), 30, 100);
              parsedKeys++;
            }
          }
        }
      }
    }
    line = strtok(nullptr, "\n");
  }

  if (parsedKeys < 3) {
    sendStaticJson(400, PSTR("{\"ok\":false,\"err\":\"Keine gueltigen INI-Parameter erkannt\"}"));
    setStage(10, 0);
    return;
  }

  loadPreset(activePreset, false);
  pendingReboot = true;
  rebootDueMs   = millis() + 500UL;
  addLog(2, "Backup (.ini) wiederhergestellt – Neustart");

  int off = snprintf_P(jsonBuf, sizeof(jsonBuf), PSTR("{\"ok\":true,\"reboot\":true,\"keys\":%u}"), (unsigned)parsedKeys);
  sendJsonBuf(200, (size_t)off);
  executeFlashSaveNow();
  setStage(10, 0);
}

void handleApiLogs() {
  markWebActivity(350UL);
  setLastUri("/api/logs");
  setStage(32, 1);
  sendNoCacheHeaders();

  char timeStr[12];
  formatNowTimeStr(timeStr, sizeof(timeStr));

  LogMeta meta;
  memset(&meta, 0, sizeof(meta));
  prefs.begin("shakerlog2", true);
  size_t mLen = prefs.getBytes("meta", &meta, sizeof(meta));
  if (mLen != sizeof(meta) || meta.magic != 0x4C4D4532UL || meta.head >= MAX_LOG_SLOTS || meta.count > MAX_LOG_SLOTS) {
    memset(&meta, 0, sizeof(meta));
  }

  int off = snprintf_P(jsonBuf, sizeof(jsonBuf),
    PSTR("{\"ver\":\"%s\",\"heap_total\":%lu,\"heap_free\":%lu,\"heap_min\":%lu,\"heap_max_blk\":%lu,\"cpu_pct\":%.1f,\"max_jitter_us\":%lu,\"rssi\":%d,\"uptime\":%lu,\"boots\":%lu,\"flash_used\":%lu,\"flash_free\":%lu,\"time_str\":\"%s\",\"reset_reason\":\"%s\",\"logs\":["),
    FW_VERSION,
    (unsigned long)ESP.getHeapSize(),
    (unsigned long)ESP.getFreeHeap(),
    (unsigned long)ESP.getMinFreeHeap(),
    (unsigned long)ESP.getMaxAllocHeap(),
    cpuLoadPct,
    (unsigned long)maxLoopJitterUs,
    (WiFi.status() == WL_CONNECTED) ? WiFi.RSSI() : -100,
    (unsigned long)(millis() / 1000UL),
    (unsigned long)(meta.bootCount > 0 ? meta.bootCount : totalBootCount),
    (unsigned long)ESP.getSketchSize(),
    (unsigned long)ESP.getFreeSketchSpace(),
    timeStr,
    lastResetText
  );

  uint16_t cnt = meta.count;
  uint16_t maxShow = (cnt > 18) ? 18 : cnt;
  uint16_t skip = cnt - maxShow;
  uint16_t start = (cnt < MAX_LOG_SLOTS) ? 0 : meta.head;
  bool firstItem = true;

  for (uint16_t i = skip; i < cnt; i++) {
    if (off >= (int)sizeof(jsonBuf) - 105) break;
    uint16_t idx = (start + i) % MAX_LOG_SLOTS;
    char key[8];
    snprintf(key, sizeof(key), "e%u", (unsigned)idx);

    LogEntry entry;
    if (prefs.getBytes(key, &entry, sizeof(entry)) == sizeof(entry)) {
      char cleanMsg[60];
      uint8_t o = 0;
      for (uint8_t k = 0; entry.msg[k] != '\0' && o < 56; k++) {
        char c = entry.msg[k];
        if (c == '"' || c == '\\') { cleanMsg[o++] = '\''; }
        else if ((uint8_t)c >= 32) { cleanMsg[o++] = c; }
      }
      cleanMsg[o] = '\0';

      off += snprintf_P(jsonBuf + off, sizeof(jsonBuf) - off, PSTR("%s{\"e\":%lu,\"t\":%lu,\"s\":%u,\"m\":\"%s\"}"),
        firstItem ? "" : ",",
        (unsigned long)entry.epoch,
        (unsigned long)entry.uptimeSec,
        entry.severity,
        cleanMsg
      );
      firstItem = false;
    }
  }
  prefs.end();

  if (off < (int)sizeof(jsonBuf) - 4) {
    jsonBuf[off++] = ']';
    jsonBuf[off++] = '}';
    jsonBuf[off]   = '\0';
  }

  sendJsonBuf(200, (size_t)off);
  setStage(10, 0);
}

void handleSave() {
  setLastUri("/save");
  if (server.hasArg("cutoff"))   cutoffHz     = constrain(server.arg("cutoff").toFloat(), 25.0f, 65.0f);
  if (server.hasArg("subsonic")) subsonicHz   = constrain(server.arg("subsonic").toFloat(), 12.0f, 28.0f);
  if (server.hasArg("gain"))     gainDb       = constrain(server.arg("gain").toFloat(), -6.0f, 18.0f);
  if (server.hasArg("subharm"))  subHarmPct   = (uint8_t)constrain(server.arg("subharm").toInt(), 0, 100);
  if (server.hasArg("gatedb"))   gateThreshDb = constrain(server.arg("gatedb").toFloat(), -65.0f, -25.0f);

  if (server.hasArg("notch1hz")) notch1Hz     = constrain(server.arg("notch1hz").toFloat(), 25.0f, 80.0f);
  else if (server.hasArg("notchhz")) notch1Hz = constrain(server.arg("notchhz").toFloat(), 25.0f, 80.0f);

  if (server.hasArg("notch1db")) notch1Db     = constrain(server.arg("notch1db").toFloat(), -18.0f, 0.0f);
  else if (server.hasArg("notchdb")) notch1Db = constrain(server.arg("notchdb").toFloat(), -18.0f, 0.0f);

  if (server.hasArg("notch1q"))  notch1Q      = constrain(server.arg("notch1q").toFloat(), 1.0f, 10.0f);
  else if (server.hasArg("notchq")) notch1Q   = constrain(server.arg("notchq").toFloat(), 1.0f, 10.0f);

  if (server.hasArg("notch2hz")) notch2Hz     = constrain(server.arg("notch2hz").toFloat(), 25.0f, 80.0f);
  if (server.hasArg("notch2db")) notch2Db     = constrain(server.arg("notch2db").toFloat(), -18.0f, 0.0f);
  if (server.hasArg("notch2q"))  notch2Q      = constrain(server.arg("notch2q").toFloat(), 1.0f, 10.0f);

  if (server.hasArg("limiter"))  limiterPct   = (uint8_t)constrain(server.arg("limiter").toInt(), 30, 100);
  filterEnabled = server.hasArg("en");

  if (activeHwInputMode > 0) {
    delayEnabled = server.hasArg("delayen");
    if (server.hasArg("delayms")) delayMs = (uint8_t)constrain(server.arg("delayms").toInt(), 0, 120);
  }

  presets[activePreset].cutoffHz     = cutoffHz;
  presets[activePreset].subsonicHz   = subsonicHz;
  presets[activePreset].gainDb       = gainDb;
  presets[activePreset].subHarmPct   = subHarmPct;
  presets[activePreset].gateThreshDb = gateThreshDb;
  presets[activePreset].notch1Hz     = notch1Hz;
  presets[activePreset].notch1Db     = notch1Db;
  presets[activePreset].notch1Q      = notch1Q;
  presets[activePreset].notch2Hz     = notch2Hz;
  presets[activePreset].notch2Db     = notch2Db;
  presets[activePreset].notch2Q      = notch2Q;
  presets[activePreset].limiterPct   = limiterPct;

  updateFilterCoefficients();
  sendStatusJson(false, false);
  scheduleFlashSave(false);
}

void handleApiPreset() {
  setLastUri("/api/preset");
  if (server.hasArg("id")) {
    int id = server.arg("id").toInt();
    if (id >= 1 && id <= 4) loadPreset((uint8_t)(id - 1), true);
  }
  sendStatusJson(false, false);
}

void handleApiReset() {
  setLastUri("/api/reset");
  presets[0] = { 38.0f, 18.0f, 6.0f, 50.0f,  0.0f, 3.5f, 32.0f,  0.0f, 4.0f, -52.0f, 85,  0 }; // Kino
  presets[1] = { 34.0f, 22.0f, 2.0f, 50.0f, -6.0f, 3.5f, 32.0f, -6.0f, 4.0f, -45.0f, 55,  0 }; // Nacht
  presets[2] = { 48.0f, 20.0f, 4.0f, 50.0f,  0.0f, 3.5f, 32.0f,  0.0f, 4.0f, -55.0f, 90, 25 }; // Musik
  presets[3] = { 45.0f, 18.0f, 5.0f, 50.0f,  0.0f, 3.5f, 32.0f,  0.0f, 4.0f, -48.0f, 85, 35 }; // Gaming
  filterEnabled    = true;
  keepAliveEnabled = true;
  delayEnabled     = false;
  delayMs          = 0;
  addLog(2, "Presets auf Standardwerte zurückgesetzt");
  loadPreset(0, true);
  sendStatusJson(false, true);
}

void handleApiTest() {
  setLastUri("/api/test");
  if (server.hasArg("mode")) {
    int m = server.arg("mode").toInt();
    if (m == 3 && testMode != 3) kickCycleStart = millis();
    testMode = (uint8_t)constrain(m, 0, 3);
    if (testMode > 0) addLog(1, "Testton-Generator aktiviert");
  }
  if (server.hasArg("hz")) {
    testFreq = constrain(server.arg("hz").toFloat(), 15.0f, 80.0f);
  }
  sendStatusJson(false, false);
}


void sendBtSppStatus() {
  if (!SerialBT.hasClient()) return;
  const char* pName = getPresetName(activePreset);
  uint32_t heapKb   = ESP.getFreeHeap() / 1024UL;
  uint32_t maxBlkKb = ESP.getMaxAllocHeap() / 1024UL;
  bool btConn       = a2dp_sink.is_connected();

  int off = snprintf_P(jsonBuf, sizeof(jsonBuf),
    PSTR("{\"ok\":true,\"ver\":\"%s\",\"preset\":%u,\"preset_name\":\"%s\","
         "\"cutoff\":%.1f,\"subsonic\":%.1f,\"gain\":%.1f,\"subharm\":%u,\"gatedb\":%.1f,"
         "\"limiter\":%u,\"en\":%s,\"bt_conn\":%s,\"bt_name\":\"%s\",\"sr\":%lu,"
         "\"heap_kb\":%lu,\"max_blk_kb\":%lu,\"has_crash\":%s,\"bt_only\":true}\n"),
    FW_VERSION,
    (unsigned)activePreset, pName,
    cutoffHz, subsonicHz, gainDb, (unsigned)subHarmPct, gateThreshDb,
    (unsigned)limiterPct,
    filterEnabled ? "true" : "false",
    btConn ? "true" : "false",
    btConn ? cachedBtName : "",
    (unsigned long)currentSampleRate,
    (unsigned long)heapKb,
    (unsigned long)maxBlkKb,
    lastResetWasCrash ? "true" : "false"
  );
  if (off > 0 && off < (int)sizeof(jsonBuf)) {
    SerialBT.write((const uint8_t*)jsonBuf, (size_t)off);
  }
}

bool parseJsonIntField(const char* json, const char* key, int* outVal) {
  char pat[28];
  snprintf(pat, sizeof(pat), "\"%s\"", key);
  const char* p = strstr(json, pat);
  if (!p) return false;
  p += strlen(pat);
  while (*p == ' ' || *p == '\t' || *p == ':') p++;
  if (*p == '\0') return false;
  if (strncmp(p, "true", 4) == 0)  { *outVal = 1; return true; }
  if (strncmp(p, "false", 5) == 0) { *outVal = 0; return true; }
  char* endPtr = nullptr;
  long v = strtol(p, &endPtr, 10);
  if (endPtr == p) return false;
  *outVal = (int)v;
  return true;
}

bool parseJsonFloatField(const char* json, const char* key, float* outVal) {
  char pat[28];
  snprintf(pat, sizeof(pat), "\"%s\"", key);
  const char* p = strstr(json, pat);
  if (!p) return false;
  p += strlen(pat);
  while (*p == ' ' || *p == '\t' || *p == ':') p++;
  if (*p == '\0') return false;
  char* endPtr = nullptr;
  float v = strtof(p, &endPtr);
  if (endPtr == p) return false;
  *outVal = v;
  return true;
}

void processBtSppLine(const char* line) {
  while (*line == ' ' || *line == '\t' || *line == '\r' || *line == '\n') line++;
  if (*line == '\0') return;

  if (strstr(line, "\"wifi\"") != nullptr) {
    setLastUri("bt:wifi");
    SerialBT.println(F("{\"ok\":true,\"reboot\":true,\"mode\":\"wifi\"}"));
    SerialBT.flush();
    addLog(2, "BT-App: Wechsel zu WLAN-Modus");
    rtcWifiOverrideMagic = WIFI_OVR_MAGIC;
    pendingReboot = true;
    rebootDueMs   = millis() + 350UL;
    return;
  }

  if (strstr(line, "\"ping\"") != nullptr) {
    SerialBT.println(F("{\"ok\":true,\"pong\":1}"));
    return;
  }

  if (strstr(line, "\"preset\"") != nullptr) {
    setLastUri("bt:preset");
    int id = 0;
    if (parseJsonIntField(line, "id", &id) && id >= 1 && id <= 4) {
      loadPreset((uint8_t)(id - 1), true);
    }
    sendBtSppStatus();
    return;
  }

  if (strstr(line, "\"set\"") != nullptr) {
    setLastUri("bt:set");
    float fVal = 0.0f;
    int iVal = 0;
    if (parseJsonFloatField(line, "cutoff", &fVal))   cutoffHz     = constrain(fVal, 25.0f, 65.0f);
    if (parseJsonFloatField(line, "subsonic", &fVal)) subsonicHz   = constrain(fVal, 12.0f, 28.0f);
    if (parseJsonFloatField(line, "gain", &fVal))     gainDb       = constrain(fVal, -6.0f, 18.0f);
    if (parseJsonIntField(line, "subharm", &iVal))    subHarmPct   = (uint8_t)constrain(iVal, 0, 100);
    if (parseJsonFloatField(line, "gatedb", &fVal))   gateThreshDb = constrain(fVal, -65.0f, -25.0f);
    if (parseJsonIntField(line, "limiter", &iVal))    limiterPct   = (uint8_t)constrain(iVal, 30, 100);
    if (parseJsonIntField(line, "en", &iVal))         filterEnabled = (iVal != 0);

    presets[activePreset].cutoffHz     = cutoffHz;
    presets[activePreset].subsonicHz   = subsonicHz;
    presets[activePreset].gainDb       = gainDb;
    presets[activePreset].subHarmPct   = subHarmPct;
    presets[activePreset].gateThreshDb = gateThreshDb;
    presets[activePreset].limiterPct   = limiterPct;

    updateFilterCoefficients();
    sendBtSppStatus();
    scheduleFlashSave(false);
    return;
  }

  // Default / "status"
  setLastUri("bt:status");
  sendBtSppStatus();
}

void pollBtSpp() {
  while (SerialBT.available() > 0) {
    int c = SerialBT.read();
    if (c < 0) break;
    if (c == '\n' || c == '\r') {
      if (sppRxLen > 0) {
        sppRxBuf[sppRxLen] = '\0';
        processBtSppLine(sppRxBuf);
        sppRxLen = 0;
      }
    } else if (sppRxLen < sizeof(sppRxBuf) - 1) {
      sppRxBuf[sppRxLen++] = (char)c;
    } else {
      sppRxLen = 0; // Zeile zu lang -> verwerfen
    }
  }
}

void handleBootButtonToggle() {
  if (activeHwInputMode != 0) return; // GPIO 0 wird im PCM1808-Modus als MCLK genutzt
  bool pressed = (digitalRead(BOOT_BTN_PIN) == LOW);
  if (pressed) {
    if (bootBtnPressedMs == 0) {
      bootBtnPressedMs = millis();
      bootBtnTriggered = false;
    }
    unsigned long heldMs = millis() - bootBtnPressedMs;
    // Schnelles LED-Blinken als optisches Feedback waehrend des Haltens
    digitalWrite(BT_MODE_LED_PIN, ((heldMs / 100UL) % 2UL == 0UL) ? HIGH : LOW);

    if (!bootBtnTriggered && heldMs >= 3000UL) {
      bootBtnTriggered = true;
      if (btOnlyModeActive) {
        digitalWrite(BT_MODE_LED_PIN, LOW);
        addLog(2, "BOOT-Taste (3s): Wechsel zu WLAN-Modus");
        rtcWifiOverrideMagic = WIFI_OVR_MAGIC;
      } else {
        digitalWrite(BT_MODE_LED_PIN, HIGH);
        addLog(2, "BOOT-Taste (3s): Zurueck in BT-Only Modus");
        rtcWifiOverrideMagic = 0;
      }
      pendingReboot = true;
      rebootDueMs   = millis() + 250UL;
    }
  } else if (bootBtnPressedMs != 0) {
    bootBtnPressedMs = 0;
    bootBtnTriggered = false;
    digitalWrite(BT_MODE_LED_PIN, btOnlyModeActive ? HIGH : LOW);
  }
}

void initLineInHardware() {
  currentSampleRate = 44100;
  updateFilterCoefficients();

  // Audio-Delay Ringpuffer ausschliesslich im Line-In Betrieb allokieren (~10.3 KB bei >155 KB freiem RAM)
  if (delayRingBuf == nullptr) {
    delayRingBuf = (int16_t*)calloc(MAX_DELAY_SAMPLES, sizeof(int16_t));
    delayWriteIdx = 0;
  }

  if (activeHwInputMode == 1 && activeHwOutputMode == 0) {
    adc1_config_width(ADC_WIDTH_BIT_12);
    adc1_config_channel_atten(ADC1_CHANNEL_6, ADC_ATTEN_DB_11);

    i2s_config_t txCfg = {
      .mode = (i2s_mode_t)(I2S_MODE_MASTER | I2S_MODE_TX | I2S_MODE_DAC_BUILT_IN),
      .sample_rate = 44100,
      .bits_per_sample = I2S_BITS_PER_SAMPLE_16BIT,
      .channel_format = I2S_CHANNEL_FMT_RIGHT_LEFT,
      .communication_format = I2S_COMM_FORMAT_STAND_MSB,
      .intr_alloc_flags = 0,
      .dma_buf_count = 4,
      .dma_buf_len = 128,
      .use_apll = false,
      .tx_desc_auto_clear = keepAliveEnabled
    };
    i2s_driver_install(I2S_NUM_0, &txCfg, 0, NULL);
    i2s_set_dac_mode(I2S_DAC_CHANNEL_BOTH_EN);
  }
  else if (activeHwInputMode == 1 && activeHwOutputMode == 1) {
    adc1_config_width(ADC_WIDTH_BIT_12);
    adc1_config_channel_atten(ADC1_CHANNEL_6, ADC_ATTEN_DB_11);

    i2s_config_t rxCfg = {
      .mode = (i2s_mode_t)(I2S_MODE_MASTER | I2S_MODE_RX | I2S_MODE_ADC_BUILT_IN),
      .sample_rate = 44100,
      .bits_per_sample = I2S_BITS_PER_SAMPLE_16BIT,
      .channel_format = I2S_CHANNEL_FMT_ONLY_RIGHT,
      .communication_format = I2S_COMM_FORMAT_STAND_I2S,
      .intr_alloc_flags = 0,
      .dma_buf_count = 4,
      .dma_buf_len = 128,
      .use_apll = false,
      .tx_desc_auto_clear = false
    };
    i2s_driver_install(I2S_NUM_0, &rxCfg, 0, NULL);
    i2s_set_adc_mode(ADC_UNIT_1, ADC1_CHANNEL_6);
    i2s_adc_enable(I2S_NUM_0);

    i2s_config_t txCfg = {
      .mode = (i2s_mode_t)(I2S_MODE_MASTER | I2S_MODE_TX),
      .sample_rate = 44100,
      .bits_per_sample = I2S_BITS_PER_SAMPLE_16BIT,
      .channel_format = I2S_CHANNEL_FMT_RIGHT_LEFT,
      .communication_format = I2S_COMM_FORMAT_STAND_I2S,
      .intr_alloc_flags = 0,
      .dma_buf_count = 4,
      .dma_buf_len = 128,
      .use_apll = false,
      .tx_desc_auto_clear = keepAliveEnabled
    };
    i2s_pin_config_t txPins = {
      .mck_io_num = I2S_PIN_NO_CHANGE,
      .bck_io_num = 26,
      .ws_io_num = 25,
      .data_out_num = 22,
      .data_in_num = I2S_PIN_NO_CHANGE
    };
    i2s_driver_install(I2S_NUM_1, &txCfg, 0, NULL);
    i2s_set_pin(I2S_NUM_1, &txPins);
  }
  else if (activeHwInputMode == 2 && activeHwOutputMode == 1) {
    i2s_config_t fdCfg = {
      .mode = (i2s_mode_t)(I2S_MODE_MASTER | I2S_MODE_TX | I2S_MODE_RX),
      .sample_rate = 44100,
      .bits_per_sample = I2S_BITS_PER_SAMPLE_16BIT,
      .channel_format = I2S_CHANNEL_FMT_RIGHT_LEFT,
      .communication_format = I2S_COMM_FORMAT_STAND_I2S,
      .intr_alloc_flags = 0,
      .dma_buf_count = 4,
      .dma_buf_len = 128,
      .use_apll = true,
      .tx_desc_auto_clear = keepAliveEnabled
    };
    i2s_pin_config_t fdPins = {
      .mck_io_num = 0,
      .bck_io_num = 26,
      .ws_io_num = 25,
      .data_out_num = 22,
      .data_in_num = 33
    };
    i2s_driver_install(I2S_NUM_0, &fdCfg, 0, NULL);
    i2s_set_pin(I2S_NUM_0, &fdPins);
  }
  else {
    i2s_config_t txCfg = {
      .mode = (i2s_mode_t)(I2S_MODE_MASTER | I2S_MODE_TX | I2S_MODE_DAC_BUILT_IN),
      .sample_rate = 44100,
      .bits_per_sample = I2S_BITS_PER_SAMPLE_16BIT,
      .channel_format = I2S_CHANNEL_FMT_RIGHT_LEFT,
      .communication_format = I2S_COMM_FORMAT_STAND_MSB,
      .intr_alloc_flags = 0,
      .dma_buf_count = 4,
      .dma_buf_len = 128,
      .use_apll = false,
      .tx_desc_auto_clear = keepAliveEnabled
    };
    i2s_driver_install(I2S_NUM_0, &txCfg, 0, NULL);
    i2s_set_dac_mode(I2S_DAC_CHANNEL_BOTH_EN);

    i2s_config_t rxCfg = {
      .mode = (i2s_mode_t)(I2S_MODE_MASTER | I2S_MODE_RX),
      .sample_rate = 44100,
      .bits_per_sample = I2S_BITS_PER_SAMPLE_16BIT,
      .channel_format = I2S_CHANNEL_FMT_RIGHT_LEFT,
      .communication_format = I2S_COMM_FORMAT_STAND_I2S,
      .intr_alloc_flags = 0,
      .dma_buf_count = 4,
      .dma_buf_len = 128,
      .use_apll = true,
      .tx_desc_auto_clear = false
    };
    i2s_pin_config_t rxPins = {
      .mck_io_num = 0,
      .bck_io_num = 14,
      .ws_io_num = 27,
      .data_out_num = I2S_PIN_NO_CHANGE,
      .data_in_num = 33
    };
    i2s_driver_install(I2S_NUM_1, &rxCfg, 0, NULL);
    i2s_set_pin(I2S_NUM_1, &rxPins);
  }

  xTaskCreatePinnedToCore(lineInAudioTask, "LineInDSP", 3584, NULL, 4, NULL, 1);
}

void setup() {
  Serial.begin(115200);
  delay(250);
  Serial.println(F("\n=== Shaker DSP Pro v2.0.0 Boot ==="));

  initLogsAndResetReason();
  setStage(2, 0);
  loadAllFromFlash();
  activeHwInputMode  = inputMode;
  activeHwOutputMode = outputMode;
  activeHwKeepAlive  = keepAliveEnabled;
  lastMinuteMs = millis();

  btOnlyModeActive = (activeHwInputMode == 0 && !wifiOverrideActive);
  pinMode(BT_MODE_LED_PIN, OUTPUT);
  digitalWrite(BT_MODE_LED_PIN, btOnlyModeActive ? HIGH : LOW);
  if (activeHwInputMode == 0) {
    pinMode(BOOT_BTN_PIN, INPUT_PULLUP);
  }

  if (btOnlyModeActive) {
    setStage(3, 9);
    WiFi.disconnect(true);
    WiFi.mode(WIFI_OFF);
    addLog(1, "BT-Only Modus aktiv (WLAN aus, LED ein)");
  } else {
  setStage(3, 0);
  WiFi.mode(WIFI_STA);
  WiFi.setTxPower((wifi_power_t)wifiTxPower);
  WiFi.setAutoReconnect(true);
  // WICHTIG: Bei aktivem BT ist WLAN-Modem-Sleep (true) fuer die ESP32 RF-Koexistenz Pflicht (sonst abort() auf Core 1)!
  WiFi.setSleep(activeHwInputMode == 0);
  WiFi.begin(activeWifiSsid, activeWifiPass);

  unsigned long startAttempt = millis();
  while (WiFi.status() != WL_CONNECTED && millis() - startAttempt < 12000) {
    delay(250);
  }
  if (WiFi.status() == WL_CONNECTED) {
    apModeActive = false;
    WiFi.setTxPower((wifi_power_t)wifiTxPower);
    // mDNS nur im Line-In Modus starten (spart ~4 KB DRAM + Task im knappen BT-Modus)
    if (activeHwInputMode > 0) {
      MDNS.begin("shaker");
    }
    configTzTime("CET-1CEST,M3.5.0,M10.5.0/3", "pool.ntp.org", "de.pool.ntp.org", "time.nist.gov");
    IPAddress ip = WiFi.localIP();
    char wMsg[54];
    snprintf_P(wMsg, sizeof(wMsg), PSTR("WLAN verbunden (%u.%u.%u.%u, %d dBm)"), ip[0], ip[1], ip[2], ip[3], WiFi.RSSI());
    addLog(1, wMsg);
  } else if (apFallbackEn) {
    setStage(3, 2);
    apModeActive = true;
    WiFi.setAutoReconnect(false);
    WiFi.disconnect(false);
    delay(100);
    WiFi.mode(WIFI_AP);
    delay(100);
    WiFi.softAPConfig(IPAddress(192, 168, 4, 1), IPAddress(192, 168, 4, 1), IPAddress(255, 255, 255, 0));
    bool apStarted = WiFi.softAP(apWifiSsid, apWifiPass, 6, 0, 4);
    delay(100);
    WiFi.setTxPower((wifi_power_t)wifiTxPower);
    if (activeHwInputMode > 0) {
      MDNS.begin("shaker");
    }
    char apMsg[54];
    if (apStarted) {
      if (dnsServer == nullptr) dnsServer = new DNSServer();
      if (dnsServer != nullptr) {
        dnsServer->setTTL(60);
        dnsServer->setErrorReplyCode(DNSReplyCode::NoError);
        dnsServer->start(53, "*", IPAddress(192, 168, 4, 1));
      }
      snprintf_P(apMsg, sizeof(apMsg), PSTR("Fallback-AP + Portal aktiv: %s"), apWifiSsid);
      addLog(2, apMsg);
    } else {
      addLog(3, "Fallback-AP Start fehlgeschlagen!");
    }
  } else {
    apModeActive = false;
    addLog(2, "WLAN beim Start noch nicht verbunden – Retry");
  }

  setStage(4, 0);
  server.on("/", handleRoot);
  server.on("/settings", handleSettingsPage);
  server.on("/logs", handleLogsPage);
  server.on("/setup", HTTP_GET, handleSetupPage);
  server.on("/api/wifiscan", HTTP_GET, handleApiWifiScan);
  server.on("/api/setup", HTTP_POST, handleApiSetup);
  server.on("/generate_204", HTTP_GET, handleCaptivePortalRedirect);
  server.on("/gen_204", HTTP_GET, handleCaptivePortalRedirect);
  server.on("/hotspot-detect.html", HTTP_GET, handleCaptivePortalRedirect);
  server.on("/library/test/success.html", HTTP_GET, handleCaptivePortalRedirect);
  server.on("/connecttest.txt", HTTP_GET, handleCaptivePortalRedirect);
  server.on("/ncsi.txt", HTTP_GET, handleCaptivePortalRedirect);
  server.on("/redirect", HTTP_GET, handleCaptivePortalRedirect);
  server.on("/canonical.html", HTTP_GET, handleCaptivePortalRedirect);
  server.on("/success.txt", HTTP_GET, handleCaptivePortalRedirect);
  server.on("/mobile/status.php", HTTP_GET, handleCaptivePortalRedirect);
  server.onNotFound([]() {
    if (apModeActive) {
      handleCaptivePortalRedirect();
    } else {
      sendNoCacheHeaders();
      server.send_P(404, PSTR("text/plain"), PSTR("Not Found"), 9);
    }
  });
  server.on("/favicon.ico", []() { sendNoCacheHeaders(); server.send(204); });
  server.on("/save", HTTP_POST, handleSave);
  server.on("/api/status", HTTP_GET, []() {
    sendStatusJson(false, server.hasArg("full"));
  });
  server.on("/api/sysinfo", HTTP_GET, handleApiSysInfo);
  server.on("/api/syssave", HTTP_POST, handleApiSysSave);
  server.on("/api/backup", HTTP_GET, handleApiBackup);
  server.on("/api/restore", HTTP_POST, handleApiRestore);
  server.on("/api/reboot", HTTP_POST, []() {
    setLastUri("/api/reboot");
    addLog(2, "Manueller Neustart über Weboberfläche");
    sendNoCacheHeaders();
    sendStaticJson(200, PSTR("{\"ok\":true}"));
    pendingReboot = true;
    rebootDueMs = millis() + 450UL;
  });
  server.on("/api/logs", HTTP_GET, handleApiLogs);
  server.on("/api/logs/clear", HTTP_GET, []() {
    setLastUri("/api/logs/clear");
    waitIfI2sBusy();
    savingFlash = true;
    LogMeta meta;
    memset(&meta, 0, sizeof(meta));
    meta.magic = 0x4C4D4532UL;
    meta.bootCount = totalBootCount;
    prefs.begin("shakerlog2", false);
    prefs.putBytes("meta", &meta, sizeof(meta));
    prefs.end();
    savingFlash = false;
    lastResetWasCrash = false;
    addLog(1, "System-Log geleert");
    sendNoCacheHeaders();
    sendStaticJson(200, PSTR("{\"ok\":true}"));
  });
  server.on("/api/preset", handleApiPreset);
  server.on("/api/reset", handleApiReset);
  server.on("/api/test", handleApiTest);
  server.on("/api/btonly", HTTP_POST, []() {
    setLastUri("/api/btonly");
    addLog(2, "Web-UI: Wechsel zu BT-Only Modus (WLAN aus)");
    rtcWifiOverrideMagic = 0;
    sendNoCacheHeaders();
    sendStaticJson(200, PSTR("{\"ok\":true,\"reboot\":true}"));
    pendingReboot = true;
    rebootDueMs   = millis() + 450UL;
  });
  server.enableDelay(false);
  server.begin();
  } // Ende (!btOnlyModeActive)

  setStage(5, 0);
  delay(100);

  Serial.printf("[BOOT] Starte Audio (In=%u, Out=%u, FreeHeap=%lu KB)...\n", activeHwInputMode, activeHwOutputMode, (unsigned long)(ESP.getFreeHeap() / 1024UL));
  if (activeHwInputMode == 0) {
    if (esp_bt_controller_get_status() == ESP_BT_CONTROLLER_STATUS_IDLE) {
      esp_bt_controller_mem_release(ESP_BT_MODE_BLE);
    }

    if (activeHwOutputMode == 1) {
      i2s_config_t ext_i2s_cfg = {
        .mode = (i2s_mode_t)(I2S_MODE_MASTER | I2S_MODE_TX),
        .sample_rate = 44100,
        .bits_per_sample = I2S_BITS_PER_SAMPLE_16BIT,
        .channel_format = I2S_CHANNEL_FMT_RIGHT_LEFT,
        .communication_format = I2S_COMM_FORMAT_STAND_I2S,
        .intr_alloc_flags = 0,
        .dma_buf_count = 3,
        .dma_buf_len = 256,
        .use_apll = false,
        .tx_desc_auto_clear = keepAliveEnabled
      };
      i2s_pin_config_t pin_config = {
        .mck_io_num = I2S_PIN_NO_CHANGE,
        .bck_io_num = 26,
        .ws_io_num = 25,
        .data_out_num = 22,
        .data_in_num = I2S_PIN_NO_CHANGE
      };
      a2dp_sink.set_i2s_config(ext_i2s_cfg);
      a2dp_sink.set_pin_config(pin_config);
    } else {
      i2s_config_t i2s_config = {
        .mode = (i2s_mode_t)(I2S_MODE_MASTER | I2S_MODE_TX | I2S_MODE_DAC_BUILT_IN),
        .sample_rate = 44100,
        .bits_per_sample = (i2s_bits_per_sample_t)16,
        .channel_format = I2S_CHANNEL_FMT_RIGHT_LEFT,
        .communication_format = (i2s_comm_format_t)I2S_COMM_FORMAT_STAND_MSB,
        .intr_alloc_flags = 0,
        .dma_buf_count = 3,
        .dma_buf_len = 256,
        .use_apll = false,
        .tx_desc_auto_clear = keepAliveEnabled
      };
      a2dp_sink.set_i2s_config(i2s_config);
    }

    a2dp_sink.set_auto_reconnect(btAutoReconnect);
    a2dp_sink.set_on_audio_state_changed(onAudioStateChanged);
    a2dp_sink.set_stream_reader(audioStreamFilter, true);
    a2dp_sink.start(btDeviceName);
    if (btOnlyModeActive) {
      SerialBT.begin(btDeviceName);
    }
    esp_bredr_tx_power_set((esp_power_level_t)btTxPower, (esp_power_level_t)btTxPower);
    rtcBtState = 1;

    char btReadyMsg[54];
    snprintf_P(btReadyMsg, sizeof(btReadyMsg),
               btOnlyModeActive ? PSTR("BT-Only + SPP bereit (RAM: %lu/%lu KB)") : PSTR("BT + WLAN bereit (RAM: %lu/%lu KB)"),
               (unsigned long)(ESP.getFreeHeap() / 1024UL), (unsigned long)(ESP.getMaxAllocHeap() / 1024UL));
    addLog(1, btReadyMsg);
  } else {
    if (esp_bt_controller_get_status() == ESP_BT_CONTROLLER_STATUS_IDLE) {
      esp_bt_controller_mem_release(ESP_BT_MODE_BTDM);
    }
    initLineInHardware();
    rtcBtState = 0;
    char liMsg[54];
    snprintf_P(liMsg, sizeof(liMsg), PSTR("Line-In aktiv, BT aus (RAM: %lu KB)"), (unsigned long)(ESP.getFreeHeap() / 1024UL));
    addLog(1, liMsg);
  }

  setStage(10, 0);
}

void loop() {
  uint32_t loopStartUs = micros();
  setStage(11, 1);

  handleBootButtonToggle();
  if (!btOnlyModeActive) {
    server.handleClient();
    if (apModeActive && dnsServer != nullptr) {
      dnsServer->processNextRequest();
    }
  } else {
    pollBtSpp();
  }
  setStage(11, 2);
  update60MinStats();

  if (!ntpBackfilled && getNowEpoch() > 0) {
    ntpBackfilled = true;
    backfillBootLogTimestamps();
  }

  if (pendingFlashSave && (long)(millis() - flashSaveDueMs) >= 0) {
    pendingFlashSave = false;
    executeFlashSaveNow();
  }
  if (pendingReboot && (long)(millis() - rebootDueMs) >= 0) {
    waitIfI2sBusy();
    delay(30);
    ESP.restart();
  }

  setStage(12, 0);
  if (activeHwInputMode == 0) {
    bool currBt = a2dp_sink.is_connected();
    if (currBt) {
      rtcBtState = (btAudioStreaming && (millis() - lastBtAudioMs < 1500UL)) ? 3 : 2;
    } else {
      rtcBtState = 1;
    }

    if (!wasBtConnected && currBt) {
      btConnectedAtMs = millis();
      btRamLogged = false;
      cachedBtName[0] = '\0';
      char msg[54];
      snprintf_P(msg, sizeof(msg), PSTR("BT verbunden (RAM: %lu/%lu KB)"),
                 (unsigned long)(ESP.getFreeHeap() / 1024UL), (unsigned long)(ESP.getMaxAllocHeap() / 1024UL));
      addLog(2, msg);
    } else if (wasBtConnected && !currBt) {
      cachedBtName[0] = '\0';
      if (histBtDrops[histIdx] < 255) histBtDrops[histIdx]++;
      char msg[54];
      snprintf_P(msg, sizeof(msg), PSTR("BT getrennt (RAM frei: %lu KB)"), (unsigned long)(ESP.getFreeHeap() / 1024UL));
      addLog(2, msg);
    }
    wasBtConnected = currBt;

    if (currBt && !btRamLogged && (millis() - btConnectedAtMs > 2500UL)) {
      setStage(13, 0);
      btRamLogged = true;
      const char* rawName = a2dp_sink.getSourceName();
      if (rawName != nullptr) {
        uint8_t j = 0;
        for (uint8_t i = 0; rawName[i] != '\0' && j < sizeof(cachedBtName) - 1; i++) {
          char ch = rawName[i];
          if (ch == '"' || ch == '\\') cachedBtName[j++] = ' ';
          else if ((uint8_t)ch >= 32) cachedBtName[j++] = ch;
        }
        cachedBtName[j] = '\0';
      }
      uint32_t freeKb = ESP.getFreeHeap() / 1024UL;
      uint32_t blkKb  = ESP.getMaxAllocHeap() / 1024UL;
      char msg[54];
      snprintf_P(msg, sizeof(msg), PSTR("BT aktiv – RAM: %lu/%lu KB (Min: %lu)"),
                 (unsigned long)freeKb, (unsigned long)blkKb, (unsigned long)(ESP.getMinFreeHeap() / 1024UL));
      addLog(freeKb < 22 ? 3 : 1, msg);
    }

    setStage(15, 0);
    if (testMode > 0) {
      if (testMode == 2 && millis() - lastSweepMs > 120) {
        lastSweepMs = millis();
        testFreq += 0.5f;
        if (testFreq > 80.0f) testFreq = 15.0f;
      }
      if (!currBt && !btAudioStreaming && !i2sBusy && (millis() - lastBtAudioMs > 250)) {
        int16_t buf[128];
        for (uint8_t i = 0; i < 64; i++) {
          float sig = generateTestSample(44100.0f);
          if (testMode == 3) sig = runDspChain(sig);
          int16_t s = processOutputSample(sig);
          buf[i * 2] = s;
          buf[i * 2 + 1] = s;
        }
        size_t written = 0;
        i2s_write(I2S_NUM_0, buf, sizeof(buf), &written, 10);
      }
    }
  } else {
    rtcBtState = 0;
    if (testMode == 2 && millis() - lastSweepMs > 120) {
      lastSweepMs = millis();
      testFreq += 0.5f;
      if (testFreq > 80.0f) testFreq = 15.0f;
    }
  }

  setStage(14, 0);
  if (millis() - lastHealthCheckMs >= 10000UL) {
    lastHealthCheckMs = millis();
    if (!btOnlyModeActive && !apModeActive && WiFi.status() != WL_CONNECTED) {
      addLog(2, "WLAN unterbrochen – starte Reconnect");
      WiFi.disconnect();
      WiFi.begin(activeWifiSsid, activeWifiPass);
    }
    uint32_t freeH = ESP.getFreeHeap();
    if (freeH < 18000 && !lowHeapWarned) {
      lowHeapWarned = true;
      char hMsg[54];
      snprintf_P(hMsg, sizeof(hMsg), PSTR("Knapper RAM: %lu/%lu KB frei!"),
                 (unsigned long)(freeH / 1024UL), (unsigned long)(ESP.getMaxAllocHeap() / 1024UL));
      addLog(3, hMsg);
    } else if (freeH > 26000) {
      lowHeapWarned = false;
    }
  }

  setStage(10, 0);

  uint32_t workUs = micros() - loopStartUs;
  if (workUs > maxLoopJitterUs) maxLoopJitterUs = workUs;
  loopWorkUsAcc += workUs;

  delay(2);
  loopTotalUsAcc += (micros() - loopStartUs);

  if (millis() - lastCpuCalcMs >= 1000UL) {
    lastCpuCalcMs = millis();
    rtcUptimeSec  = millis() / 1000UL;
    rtcFreeHeapKb = (uint16_t)(ESP.getFreeHeap() / 1024UL);
    rtcMinBlkKb   = (uint16_t)(ESP.getMaxAllocHeap() / 1024UL);
    if (loopTotalUsAcc > 0) {
      cpuLoadPct = constrain((100.0f * (float)loopWorkUsAcc) / (float)loopTotalUsAcc, 0.0f, 100.0f);
    }
    loopWorkUsAcc = 0;
    loopTotalUsAcc = 0;
  }
}
'@

    $SketchCode = $SketchTemplate.Replace("__WIFI_SSID__", $WifiSsid).Replace("__WIFI_PASS__", $WifiPass).Replace("__INDEX_GZ_ARRAY__", $IndexGzCode).Replace("__SETTINGS_GZ_ARRAY__", $SettingsGzCode).Replace("__LOGS_GZ_ARRAY__", $LogsGzCode).Replace("__SETUP_GZ_ARRAY__", $SetupGzCode)
    [System.IO.File]::WriteAllText("$WorkDir\ShakerDSP\ShakerDSP.ino", $SketchCode, $Utf8NoBom)

    Write-Host "=== 4/5: Kompilieren & COM-Port prüfen ===" -ForegroundColor Cyan
    & $Cli compile --fqbn "esp32:esp32:esp32:PartitionScheme=huge_app" "$WorkDir\ShakerDSP" --config-dir "$WorkDir\config"
    if ($LASTEXITCODE -ne 0) {
        throw "Kompilierung fehlgeschlagen (Exit-Code $LASTEXITCODE)."
    }

    $AvailablePorts = [System.IO.Ports.SerialPort]::getportnames()
    if ([string]::IsNullOrWhiteSpace($ComPort) -or ($AvailablePorts -notcontains $ComPort)) {
        $UsbPorts = $AvailablePorts | Where-Object { $_ -ne "COM1" }
        if ($UsbPorts.Count -eq 1) {
            $ComPort = $UsbPorts[0]
            Write-Host "ESP32 erkannt an: $ComPort" -ForegroundColor Green
        } else {
            Write-Host "Verfügbare COM-Ports: $($AvailablePorts -join ', ')" -ForegroundColor Yellow
            $ComPort = Read-Host "Bitte COM-Port des ESP32 eingeben (z.B. COM3)"
        }
    }

    Write-Host "=== 5/5: Kompletten Flash leeren (erase_flash) & Firmware flashen ===" -ForegroundColor Cyan
    $Esptool = Get-ChildItem -Path "$WorkDir\data\packages\esp32\tools\esptool_py" -Filter "esptool.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
    if ($Esptool) {
        Write-Host "Lösche kompletten ESP32-Flash inkl. NVS an $ComPort..." -ForegroundColor Yellow
        & $Esptool --chip esp32 --port $ComPort --baud 921600 erase_flash
        if ($LASTEXITCODE -ne 0) {
            Write-Host "Wiederhole erase_flash mit 115200 Baud..." -ForegroundColor Yellow
            & $Esptool --chip esp32 --port $ComPort --baud 115200 erase_flash
            if ($LASTEXITCODE -ne 0) {
                throw "Flash-Löschen (erase_flash) auf $ComPort fehlgeschlagen (Exit-Code $LASTEXITCODE)."
            }
        }
        Start-Sleep -Milliseconds 500
    } else {
        Write-Host "Hinweis: esptool.exe nicht separat gefunden, fahre direkt mit Upload fort." -ForegroundColor Yellow
    }

    & $Cli upload -p $ComPort --fqbn "esp32:esp32:esp32:PartitionScheme=huge_app" "$WorkDir\ShakerDSP" --config-dir "$WorkDir\config"
    if ($LASTEXITCODE -ne 0) {
        throw "Upload auf $ComPort fehlgeschlagen (Exit-Code $LASTEXITCODE)."
    }

    Write-Host "`nFERTIG (v2.0.0)! Seite im Browser mit Strg+F5 neu laden." -ForegroundColor Green
}
catch {
    Write-Host "`nFEHLER: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    Read-Host "`nDrücke ENTER zum Schließen des Fensters"
}
