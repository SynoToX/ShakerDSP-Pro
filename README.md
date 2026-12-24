# ShakerDSP Pro 🔊🛋️

**Ein selbstgebauter ESP32-Audio-DSP für Körperschallwandler (Bass-Shaker) – inklusive Web-Oberfläche und Android-TV-Fernbedienungs-App.**

![ShakerDSP Web-UI](images/webui-hauptseite.png)

---

## 💡 Warum dieses Projekt entstanden ist

Wer ein geschlossenes Surround-System wie eine **Sonos** nutzt, hat keinen klassischen Subwoofer-Cinch-Ausgang (LFE), an den man einfach einen Verstärker für Bass-Shaker unter dem Sofa anschließen könnte.

Zwar haben viele Bass-Shaker-Verstärker eine eigene Frequenzweiche eingebaut, deren Flankensteilheit ist in der Praxis aber oft viel zu flach: **Stimmen und tiefe Mitten dringen trotzdem durch** und lassen das Sofa bei Dialogen mitbrummen. Genau das wollte ich lösen – ich wollte selbst exakt bestimmen können, welche Frequenzen bei den Shakern ankommen und welche radikal abgeschnitten werden.

### Mein aktueller Heimkino-Aufbau (Signalfluss)

```text
[ Nvidia Shield ]
       │
       ▼
[ HDMI-Splitter ]
  ├──► HDMI Out 1 ──► [ Sonos Arc ] (bekommt unberührtes Dolby Atmos / DTS / 3D-Audio)
  │
  └──► HDMI Out 2 ──► [ TV ] (dekodiert das Audiosignal zu Stereo-PCM)
                         │
                         ├─► Aktuell: Bluetooth A2DP (einfach, aber noch spürbare BT-Latenz)
                         └─► Geplant: Kopfhörer-Out (3,5 mm Klinke) ──► PCM1808 ADC (für minimale Latenz)
                                │
                                ▼
                     [ ESP32 – ShakerDSP Pro ]
                                │ (I2S Digital-Audio)
                                ▼
                     [ PCM5102A DAC (Cinch/Klinke) ]
                                │
                                ▼
                     [ Bass-Shaker-Verstärker ──► Körperschallwandler ]
```

---

## ⚠️ Hinweis zum Projektstatus („As-Is“)

Dieses Projekt ist aus meinem eigenen Heimkino-Problem heraus entstanden. **Ich bin kein hauptberuflicher Programmierer** und habe die Firmware sowie die Android-TV-App mithilfe von KI entwickelt.

* Bei mir läuft das System im Wohnzimmer-Alltag absolut stabil.
* Das Projekt wird **"as-is"** bereitgestellt – es wird **keine regelmäßigen Updates oder aktiven Support** geben. Wer es nachbauen, forken oder für sich anpassen möchte, ist herzlich eingeladen!

---

## ✨ Was Software & Firmware können

### 🎛️ Audio-DSP-Engine (ESP32)
* **Steilflankiger 48-dB/Oktave-Tiefpass (Linkwitz-Riley / Biquad-Kaskade):** Schneidet Stimmen und Mitten oberhalb der Trennfrequenz (25–65 Hz) extrem sauber ab.
* **Subsonic-Schutzfilter (12–28 Hz):** Schützt die Shaker vor extrem tiefen, mechanisch schädlichen Frequenzen.
* **2× Parametrischer Notch-Filter (EQ):** Gezieltes Herausfiltern von dröhnenden Eigenresonanzen des Sofas oder Fußbodens (Frequenz, Absenkung in dB und Güte Q frei einstellbar).
* **Sub-Harmonic-Synthesizer:** Erzeugt auf Wunsch eine tiefe Sub-Oktave für Filme oder Spiele, deren Tonspur wenig echten Tiefbass enthält.
* **Smart-Noise-Gate:** Blendet das Ausgangssignal in ruhigen Dialogszenen sanft aus, damit Grundrauschen der Soundkarte/TV-Buchse das Sofa nicht anregt.
* **Soft-Limiter & Gain (-6 bis +18 dB):** Verhindert Übersteuern bei lauten Explosionen.
* **Audio-Delay (0–120 ms):** Verzögerung einstellbar, falls der Shaker dem Ton der Soundbar vorauseilt (nur im Line-In-Betrieb).

### 🌐 Bedienung, Betriebsmodi & Apps
* **4 speicherbare Profile (Presets):** *Kino*, *Nacht*, *Musik* und *Gaming* – jeweils mit eigenen Filter-, EQ- und Gain-Werten.
* **Vollständige Web-Oberfläche:** Live-Frequenzgang-Diagramm, Pegelanzeige, System-Logs, Crash-Diagnose, Backup/Restore der Einstellungen als `.ini`-Datei sowie Home-Assistant-YAML-Generator.
* **BT-Only-Modus (WLAN komplett aus):** Im reinen Bluetooth-Betrieb kann WLAN deaktiviert werden (keine Funk-Kollisionen, optimierte I2S-DMA-Puffer für geringere Latenz).
* **Eigene Android-TV-Fernbedienungs-App (`ShakerDSP-TV.apk`):** Steuerung über Bluetooth SPP direkt auf Android TV (inkl. Knopf zum Zurückwechseln in den WLAN-Modus).
* **Hardware-Modus-Taster & Status-LED:** Ein Taster an `GPIO 4` (3 Sekunden halten) schaltet jederzeit zwischen *WLAN-Modus* und *BT-Only-Modus* um; die Onboard-LED (`GPIO 2`) zeigt den aktiven BT-Only-Modus an.

---

## 🛠️ Hardware & Schaltplan

### Benötigte Bauteile
1. **Klassischer ESP32 DevKit** (z. B. **ESP32-WROOM-32** / **ESP32-D0WD**, 30- oder 38-Pin)
   > ⚠️ **Wichtig:** Es muss zwingend ein **klassischer ESP32 mit Bluetooth Classic (A2DP + SPP)** sein! Neuere Varianten wie **ESP32-S3, ESP32-C3 oder ESP32-C6** unterstützen nur Bluetooth Low Energy (BLE) und funktionieren **nicht** mit Bluetooth-Audio oder der Android-TV-App.
2. **PCM5102A I2S-DAC Modul** (wandelt das gefilterte Digitalsignal in Analog-Audio für den Verstärker)
3. **Optional (für Line-In statt Bluetooth):** **PCM1808 I2S-ADC Modul** (wandelt das analoge Kopfhörersignal des TVs in I2S-Audio für den ESP32)
4. **Optional:** Ein einfacher Schließer-Taster (für den 3-Sekunden-Moduswechsel)
5. **Bass-Shaker-Verstärker** (z. B. Reckhorn / Nobsound / Monacor) + **Körperschallwandler**

### Verkabelung (Pinout)

```text
                        ┌─────────────────────────┐
                        │      ESP32 DevKit       │
                        │                         │
   ┌────────────────────┤ 3V3                 GND ├────────────────────┐
   │  ┌─────────────────┤ VIN (5V)                │                    │
   │  │                 │                         │                    │
   │  │                 │ GPIO 26 (BCK)  ─────────┼──► BCK (DAC & ADC) │
   │  │                 │ GPIO 25 (LRCK) ─────────┼──► LCK/LRC (DAC/ADC│
   │  │                 │ GPIO 22 (DOUT) ─────────┼──► DIN (PCM5102A)  │
   │  │                 │ GPIO 33 (DIN)  ◄────────┼─── OUT (PCM1808)   │
   │  │                 │ GPIO 0  (MCLK) ─────────┼──► SCK (nur PCM1808│
   │  │                 │                         │                    │
   │  │                 │ GPIO 4  (D4)   ──[Taster]──► GND             │
   │  │                 │ GPIO 2  (D2)   ──► Onboard-LED (BT-Only)     │
   │  │                 └─────────────────────────┘                    │
   │  │                                                                │
   │  ▼ (5V falls nötig)                                               ▼
┌──────────────────────────────┐            ┌──────────────────────────────┐
│       PCM5102A (DAC)         │            │   PCM1808 (ADC - optional)   │
│                              │            │                              │
│  VIN ◄── 3.3V (oder 5V)      │            │  5V  ◄── VIN (5V)            │
│  GND ◄── GND                 │            │  3V3 ◄── 3.3V                │
│  BCK ◄── GPIO 26             │            │  GND ◄── GND                 │
│  LCK ◄── GPIO 25             │            │  BCK ◄── GPIO 26             │
│  DIN ◄── GPIO 22             │            │  LRC ◄── GPIO 25             │
│  SCK ◄── GND (Lötbrücke!)    │            │  SCK ◄── GPIO 0 (MCLK)       │
│  XMT ◄── 3.3V (Soft-Mute off)│            │  OUT ──► GPIO 33             │
└──────────────┬───────────────┘            └──────────────▲───────────────┘
               │                                           │
               ▼                                           │
      [ 3,5 mm / Cinch Out ]                     [ 3,5 mm Line-In ]
               │                                           │
               ▼                                           │
    [ Bass-Shaker-Verstärker ]                   [ TV Kopfhörer-Out ]
```

| Funktion | ESP32 Pin | PCM5102A (DAC) | PCM1808 (ADC, optional) | Hinweis |
| :--- | :--- | :--- | :--- | :--- |
| **Bit-Clock (BCK)** | `GPIO 26` | `BCK` | `BCK` | Gemeinsame Taktleitung |
| **Word-Select (LRCK)** | `GPIO 25` | `LCK` | `LRC` | Gemeinsame Taktleitung |
| **Audio Out (zum DAC)** | `GPIO 22` | `DIN` | – | Gefiltertes DSP-Signal |
| **Audio In (vom ADC)** | `GPIO 33` | – | `OUT` | Nur bei Line-In-Betrieb nötig |
| **Master-Clock (MCLK)** | `GPIO 0` | `SCK → GND` | `SCK` | PCM5102A nutzt internen Takt (`SCK` auf `GND` brücken) |
| **Modus-Taster (3 Sek.)** | `GPIO 4` | – | – | Taster gegen `GND` (wechselt WLAN ↔ BT-Only) |
| **BT-Only Status-LED** | `GPIO 2` | – | – | Interne blaue Onboard-LED (An = BT-Only) |

---

## 🚀 Installation & Schnellstart

### 1. Firmware auf den ESP32 flashen (Windows)
Du benötigst **keine Arduino-IDE** – das PowerShell-Skript lädt `arduino-cli`, den ESP32-Core und die A2DP-Bibliothek automatisch herunter, kompiliert alles und flasht den ESP32.

1. Lade das Firmware-Paket aus den **Releases** (oder den Ordner `firmware/`) herunter.
2. Öffne `ShakerDSP-Pro-Backup.ps1` mit einem Texteditor und trage oben deine WLAN-Daten ein (oder lasse die Platzhalter stehen – dann fragt dich das Skript beim Start danach):
   ```powershell
   $WifiSsid = "DEIN_WLAN_NAME"
   $WifiPass = "DEIN_WLAN_PASSWORT"
   ```
3. ESP32 per USB an den PC anschließen und **`Start-Update.bat`** per Doppelklick starten.
4. Nach dem Flashen startet der ESP32 im **WLAN-Modus**. (öffnet bei fehlenden/falschen WLAN-Daten automatisch den Access Point **`Shaker-DSP-Setup`** mit Passwort **`shaker1234`** unter **`http://192.168.4.1`**).

### 2. Android-TV-App installieren (Für BT-Betrieb)

1. Lade die fertige **`ShakerDSP-TV.apk`** direkt unter **Releases** herunter (alternativ kannst du sie unter Windows mit `android-tv-app/Build-APK.bat` komplett selbst kompilieren).
2. Kopiere die APK auf dein Android TV und installiere sie über einen Datei-Manager.
3. Kopple den ESP32 (`Shaker-DSP`).

---

## 📄 Lizenz

Dieses Projekt steht unter der **MIT-Lizenz** – siehe [LICENSE](LICENSE).
