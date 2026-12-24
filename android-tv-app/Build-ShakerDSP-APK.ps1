$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

try {
    $OutDir    = $PSScriptRoot
    $WorkDir   = "$env:LOCALAPPDATA\ShakerDSP_APK_Builder"
    $JdkBase   = "$WorkDir\jdk"
    $SdkRoot   = "$WorkDir\android-sdk"
    $GradleDir = "$WorkDir\gradle"
    $AppDir    = "$WorkDir\app_src"
    $Utf8NoBom = New-Object System.Text.UTF8Encoding $false

    New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
    New-Item -ItemType Directory -Path $JdkBase -Force | Out-Null
    New-Item -ItemType Directory -Path $SdkRoot -Force | Out-Null
    New-Item -ItemType Directory -Path $GradleDir -Force | Out-Null

    Write-Host "=== 1/4: Prüfe Java Development Kit (JDK 17) ===" -ForegroundColor Cyan
    $JavacExe = $null
    if ($env:JAVA_HOME -and (Test-Path "$env:JAVA_HOME\bin\javac.exe")) {
        $JavacExe = "$env:JAVA_HOME\bin\javac.exe"
    } else {
        $ExistingJdk = Get-ChildItem -Path $JdkBase -Filter "javac.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($ExistingJdk) {
            $JavacExe = $ExistingJdk.FullName
            $env:JAVA_HOME = Split-Path (Split-Path $JavacExe -Parent) -Parent
        }
    }

    if (-not $JavacExe) {
        Write-Host "Lade portables OpenJDK 17 (Windows x64) herunter..." -ForegroundColor Yellow
        $JdkZip = "$WorkDir\openjdk17.zip"
        $JdkUrl = "https://api.adoptium.net/v3/binary/latest/17/ga/windows/x64/jdk/hotspot/normal/eclipse?project=jdk"
        Invoke-WebRequest -Uri $JdkUrl -OutFile $JdkZip
        Expand-Archive -Path $JdkZip -DestinationPath $JdkBase -Force
        Remove-Item $JdkZip -Force -ErrorAction SilentlyContinue
        $InstalledJdk = Get-ChildItem -Path $JdkBase -Filter "javac.exe" -Recurse | Select-Object -First 1
        if (-not $InstalledJdk) { throw "JDK 17 konnte nicht entpackt werden." }
        $JavacExe = $InstalledJdk.FullName
        $env:JAVA_HOME = Split-Path (Split-Path $JavacExe -Parent) -Parent
    }
    $env:PATH = "$env:JAVA_HOME\bin;$env:PATH"
    Write-Host "JDK aktiv: $env:JAVA_HOME" -ForegroundColor Green

    Write-Host "=== 2/4: Prüfe Android Command-Line Tools & SDK 34 ===" -ForegroundColor Cyan
    $env:ANDROID_HOME = $SdkRoot
    $env:ANDROID_SDK_ROOT = $SdkRoot
    $SdkManager = "$SdkRoot\cmdline-tools\latest\bin\sdkmanager.bat"

    if (-not (Test-Path $SdkManager)) {
        Write-Host "Ermittle aktuelle Android Command-Line Tools URL..." -ForegroundColor Yellow
        $CmdToolsFile = "commandlinetools-win-11076708_latest.zip"
        try {
            $RepoXml = (Invoke-WebRequest -Uri "https://dl.google.com/android/repository/repository2-1.xml" -UseBasicParsing).Content
            if ($RepoXml -match '(commandlinetools-win-\d+_latest\.zip)') {
                $CmdToolsFile = $Matches[1]
            }
        } catch {}

        $CmdZip = "$WorkDir\cmdtools.zip"
        $CmdUrl = "https://dl.google.com/android/repository/$CmdToolsFile"
        Write-Host "Lade $CmdToolsFile herunter..." -ForegroundColor Yellow
        Invoke-WebRequest -Uri $CmdUrl -OutFile $CmdZip

        $TmpCmd = "$WorkDir\cmdtools_tmp"
        if (Test-Path $TmpCmd) { Remove-Item $TmpCmd -Recurse -Force }
        Expand-Archive -Path $CmdZip -DestinationPath $TmpCmd -Force
        Remove-Item $CmdZip -Force -ErrorAction SilentlyContinue

        New-Item -ItemType Directory -Path "$SdkRoot\cmdline-tools\latest" -Force | Out-Null
        Copy-Item -Path "$TmpCmd\cmdline-tools\*" -Destination "$SdkRoot\cmdline-tools\latest" -Recurse -Force
        Remove-Item $TmpCmd -Recurse -Force -ErrorAction SilentlyContinue
    }

    $LicDir = "$SdkRoot\licenses"
    New-Item -ItemType Directory -Path $LicDir -Force | Out-Null
    $SdkLicenses = @(
        "24333f8a63b6825ea9c5514f83c2829b004d1fee",
        "8933bad161af4178b1185d1a37fbf41ea5269c55",
        "d56f5187479451eabf01fb78af6dfcb131a6481e"
    ) -join "`r`n"
    [System.IO.File]::WriteAllText("$LicDir\android-sdk-license", $SdkLicenses, $Utf8NoBom)

    if (-not (Test-Path "$SdkRoot\platforms\android-34\android.jar") -or -not (Test-Path "$SdkRoot\build-tools\34.0.0")) {
        Write-Host "Installiere Android SDK Platform 34 & Build-Tools 34.0.0 (einmalig)..." -ForegroundColor Yellow
        "y`ny`ny`ny`ny`ny`n" | & $SdkManager --sdk_root="$SdkRoot" "platforms;android-34" "build-tools;34.0.0"
        if ($LASTEXITCODE -ne 0) {
            throw "Android SDK Installation fehlgeschlagen (Exit-Code $LASTEXITCODE)."
        }
    }

    Write-Host "=== 3/4: Prüfe portables Gradle 8.5 ===" -ForegroundColor Cyan
    $GradleBat = "$GradleDir\gradle-8.5\bin\gradle.bat"
    if (-not (Test-Path $GradleBat)) {
        Write-Host "Lade Gradle 8.5 herunter..." -ForegroundColor Yellow
        $GradleZip = "$WorkDir\gradle-8.5-bin.zip"
        Invoke-WebRequest -Uri "https://services.gradle.org/distributions/gradle-8.5-bin.zip" -OutFile $GradleZip
        Expand-Archive -Path $GradleZip -DestinationPath $GradleDir -Force
        Remove-Item $GradleZip -Force -ErrorAction SilentlyContinue
    }

    Write-Host "=== 4/4: Erzeuge Android TV Projekt (v1.2) & kompiliere ShakerDSP-TV.apk ===" -ForegroundColor Cyan
    if (Test-Path $AppDir) { Remove-Item $AppDir -Recurse -Force }
    New-Item -ItemType Directory -Path "$AppDir\app\src\main\java\de\shakerdsp\tv" -Force | Out-Null
    New-Item -ItemType Directory -Path "$AppDir\app\src\main\res\drawable" -Force | Out-Null
    New-Item -ItemType Directory -Path "$AppDir\app\src\main\res\values" -Force | Out-Null

    $SettingsGradle = @'
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}
rootProject.name = "ShakerDSP-TV"
include(":app")
'@
    [System.IO.File]::WriteAllText("$AppDir\settings.gradle", $SettingsGradle, $Utf8NoBom)

    $RootBuildGradle = @'
plugins {
    id 'com.android.application' version '8.2.2' apply false
}
'@
    [System.IO.File]::WriteAllText("$AppDir\build.gradle", $RootBuildGradle, $Utf8NoBom)

    $GradleProps = @'
org.gradle.jvmargs=-Xmx1536m -Dfile.encoding=UTF-8
android.useAndroidX=false
'@
    [System.IO.File]::WriteAllText("$AppDir\gradle.properties", $GradleProps, $Utf8NoBom)

    $AppBuildGradle = @'
plugins {
    id 'com.android.application'
}

android {
    namespace 'de.shakerdsp.tv'
    compileSdk 34

    defaultConfig {
        applicationId "de.shakerdsp.tv"
        minSdk 23
        targetSdk 34
        versionCode 3
        versionName "1.2.0"
    }

    buildTypes {
        debug {
            minifyEnabled false
        }
        release {
            minifyEnabled false
        }
    }

    compileOptions {
        sourceCompatibility JavaVersion.VERSION_17
        targetCompatibility JavaVersion.VERSION_17
    }
}

dependencies {
}
'@
    [System.IO.File]::WriteAllText("$AppDir\app\build.gradle", $AppBuildGradle, $Utf8NoBom)

    $ManifestXml = @'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">

    <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
    <uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation" />

    <uses-feature android:name="android.hardware.bluetooth" android:required="true" />
    <uses-feature android:name="android.hardware.touchscreen" android:required="false" />
    <uses-feature android:name="android.software.leanback" android:required="false" />

    <application
        android:allowBackup="true"
        android:banner="@drawable/tv_banner"
        android:icon="@drawable/app_icon"
        android:label="Shaker DSP TV"
        android:theme="@style/AppTheme">

        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:screenOrientation="landscape">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
                <category android:name="android.intent.category.LEANBACK_LAUNCHER" />
            </intent-filter>
        </activity>
    </application>
</manifest>
'@
    [System.IO.File]::WriteAllText("$AppDir\app\src\main\AndroidManifest.xml", $ManifestXml, $Utf8NoBom)

    $StylesXml = @'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <style name="AppTheme" parent="@android:style/Theme.DeviceDefault.NoActionBar">
        <item name="android:windowBackground">#0F1115</item>
        <item name="android:colorBackground">#0F1115</item>
        <item name="android:textColor">#F2F4F8</item>
    </style>
</resources>
'@
    [System.IO.File]::WriteAllText("$AppDir\app\src\main\res\values\styles.xml", $StylesXml, $Utf8NoBom)

    $AppIconXml = @'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path android:fillColor="#132229" android:pathData="M0,0h108v108h-108z" />
    <path android:fillColor="#00BCD4" android:pathData="M54,18 A36,36 0 1,0 54,90 A36,36 0 1,0 54,18 Z M54,28 A26,26 0 1,1 54,80 A26,26 0 1,1 54,28 Z" />
    <path android:fillColor="#00E5FF" android:pathData="M54,38 A16,16 0 1,0 54,70 A16,16 0 1,0 54,38 Z" />
</vector>
'@
    [System.IO.File]::WriteAllText("$AppDir\app\src\main\res\drawable\app_icon.xml", $AppIconXml, $Utf8NoBom)

    $TvBannerXml = @'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="320dp"
    android:height="180dp"
    android:viewportWidth="320"
    android:viewportHeight="180">
    <path android:fillColor="#121B22" android:pathData="M0,0h320v180h-320z" />
    <path android:fillColor="#00BCD4" android:pathData="M0,172h320v8h-320z" />
    <path android:fillColor="#00BCD4" android:pathData="M70,48 A42,42 0 1,0 70,132 A42,42 0 1,0 70,48 Z M70,60 A30,30 0 1,1 70,120 A30,30 0 1,1 70,60 Z" />
    <path android:fillColor="#00E5FF" android:pathData="M70,73 A17,17 0 1,0 70,107 A17,17 0 1,0 70,73 Z" />
    <path android:fillColor="#FFFFFF" android:pathData="M135,68h140v14h-140z" />
    <path android:fillColor="#80DEEA" android:pathData="M135,96h95v10h-95z" />
</vector>
'@
    [System.IO.File]::WriteAllText("$AppDir\app\src\main\res\drawable\tv_banner.xml", $TvBannerXml, $Utf8NoBom)

    $BtnTvBgXml = @'
<?xml version="1.0" encoding="utf-8"?>
<selector xmlns:android="http://schemas.android.com/apk/res/android">
    <item android:state_focused="true">
        <shape android:shape="rectangle">
            <solid android:color="#1E3540" />
            <stroke android:width="3dp" android:color="#00E5FF" />
            <corners android:radius="10dp" />
        </shape>
    </item>
    <item android:state_pressed="true">
        <shape android:shape="rectangle">
            <solid android:color="#00BCD4" />
            <corners android:radius="10dp" />
        </shape>
    </item>
    <item>
        <shape android:shape="rectangle">
            <solid android:color="#232730" />
            <stroke android:width="1dp" android:color="#363C49" />
            <corners android:radius="10dp" />
        </shape>
    </item>
</selector>
'@
    [System.IO.File]::WriteAllText("$AppDir\app\src\main\res\drawable\btn_tv_bg.xml", $BtnTvBgXml, $Utf8NoBom)

    $WifiBtnBgXml = @'
<?xml version="1.0" encoding="utf-8"?>
<selector xmlns:android="http://schemas.android.com/apk/res/android">
    <item android:state_focused="true">
        <shape android:shape="rectangle">
            <solid android:color="#00ACC1" />
            <stroke android:width="3dp" android:color="#FFFFFF" />
            <corners android:radius="10dp" />
        </shape>
    </item>
    <item>
        <shape android:shape="rectangle">
            <solid android:color="#163038" />
            <stroke android:width="2dp" android:color="#00BCD4" />
            <corners android:radius="10dp" />
        </shape>
    </item>
</selector>
'@
    [System.IO.File]::WriteAllText("$AppDir\app\src\main\res\drawable\wifi_btn_bg.xml", $WifiBtnBgXml, $Utf8NoBom)

    $PresetActiveBgXml = @'
<?xml version="1.0" encoding="utf-8"?>
<selector xmlns:android="http://schemas.android.com/apk/res/android">
    <item android:state_focused="true">
        <shape android:shape="rectangle">
            <solid android:color="#00BCD4" />
            <stroke android:width="3dp" android:color="#FFFFFF" />
            <corners android:radius="10dp" />
        </shape>
    </item>
    <item>
        <shape android:shape="rectangle">
            <solid android:color="#0097A7" />
            <stroke android:width="2dp" android:color="#80DEEA" />
            <corners android:radius="10dp" />
        </shape>
    </item>
</selector>
'@
    [System.IO.File]::WriteAllText("$AppDir\app\src\main\res\drawable\preset_active_bg.xml", $PresetActiveBgXml, $Utf8NoBom)

    $ApplyPendingBgXml = @'
<?xml version="1.0" encoding="utf-8"?>
<selector xmlns:android="http://schemas.android.com/apk/res/android">
    <item android:state_focused="true">
        <shape android:shape="rectangle">
            <solid android:color="#00E676" />
            <stroke android:width="3dp" android:color="#FFFFFF" />
            <corners android:radius="10dp" />
        </shape>
    </item>
    <item>
        <shape android:shape="rectangle">
            <solid android:color="#00C853" />
            <stroke android:width="2dp" android:color="#B9F6CA" />
            <corners android:radius="10dp" />
        </shape>
    </item>
</selector>
'@
    [System.IO.File]::WriteAllText("$AppDir\app\src\main\res\drawable\apply_pending_bg.xml", $ApplyPendingBgXml, $Utf8NoBom)

    $MainActivityJava = @'
package de.shakerdsp.tv;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothSocket;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.Typeface;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.TextView;
import android.widget.Toast;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.UUID;

public class MainActivity extends Activity {

    private static final UUID SPP_UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB");
    private static final int REQ_BT_PERM = 101;

    private BluetoothAdapter btAdapter;
    private BluetoothSocket btSocket;
    private OutputStream btOut;
    private volatile boolean connected = false;
    private volatile boolean isSyncingUi = false;
    private boolean hasUnsavedChanges = false;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    private TextView tvStatus;
    private TextView tvSubStatus;
    private Button btnConnect;
    private Button btnWifiMode;
    private Button btnFilterToggle;
    private Button btnApply;
    private Button btnReload;
    private final Button[] presetBtns = new Button[4];

    private SeekBar sbGain, sbCutoff, sbSubsonic, sbSubHarm, sbGate, sbLimiter;
    private TextView valGain, valCutoff, valSubsonic, valSubHarm, valGate, valLimiter;

    private int activePreset = 0;
    private boolean filterEnabled = true;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        btAdapter = BluetoothAdapter.getDefaultAdapter();
        buildTvLayout();
        checkPermissionsAndAutoConnect();
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        closeSocket();
    }

    private int dp(int v) {
        return Math.round(TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_DIP, v, getResources().getDisplayMetrics()));
    }

    private void buildTvLayout() {
        LinearLayout outerRoot = new LinearLayout(this);
        outerRoot.setOrientation(LinearLayout.VERTICAL);
        outerRoot.setBackgroundColor(Color.parseColor("#0F1115"));
        outerRoot.setPadding(dp(44), dp(18), dp(44), dp(18));

        // 1. Header Row (non-scrolling)
        LinearLayout header = new LinearLayout(this);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);
        header.setBackgroundColor(Color.parseColor("#171B22"));
        header.setPadding(dp(18), dp(10), dp(18), dp(10));
        LinearLayout.LayoutParams hdrLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        hdrLp.bottomMargin = dp(10);
        outerRoot.addView(header, hdrLp);

        LinearLayout titleBox = new LinearLayout(this);
        titleBox.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams tbLp = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f);
        header.addView(titleBox, tbLp);

        TextView tvTitle = new TextView(this);
        tvTitle.setText("Shaker DSP Pro  \u00b7  TV Remote v1.2");
        tvTitle.setTextSize(TypedValue.COMPLEX_UNIT_SP, 19);
        tvTitle.setTypeface(null, Typeface.BOLD);
        tvTitle.setTextColor(Color.WHITE);
        titleBox.addView(tvTitle);

        tvStatus = new TextView(this);
        tvStatus.setText("Suche gekoppelten Shaker-DSP...");
        tvStatus.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        tvStatus.setTextColor(Color.parseColor("#80DEEA"));
        titleBox.addView(tvStatus);

        tvSubStatus = new TextView(this);
        tvSubStatus.setText("Steuerkreuz Hoch/Runter = Regler w\u00e4hlen  \u00b7  Links/Rechts = Wert \u00e4ndern");
        tvSubStatus.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        tvSubStatus.setTextColor(Color.parseColor("#9AA3B2"));
        titleBox.addView(tvSubStatus);

        btnConnect = makeTvButton("Ger\u00e4t w\u00e4hlen", R.drawable.btn_tv_bg, Color.WHITE);
        btnConnect.setId(View.generateViewId());
        btnConnect.setOnClickListener(v -> showDevicePicker());
        LinearLayout.LayoutParams btnConnLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        btnConnLp.rightMargin = dp(10);
        header.addView(btnConnect, btnConnLp);

        btnWifiMode = makeTvButton("WLAN aktivieren (Web-UI)", R.drawable.wifi_btn_bg, Color.parseColor("#80DEEA"));
        btnWifiMode.setId(View.generateViewId());
        btnWifiMode.setOnClickListener(v -> confirmSwitchToWifi());
        header.addView(btnWifiMode);

        // 2. Preset Row (non-scrolling)
        LinearLayout presetRow = new LinearLayout(this);
        presetRow.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams prLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        prLp.bottomMargin = dp(10);
        outerRoot.addView(presetRow, prLp);

        String[] pNames = {"1: Kino", "2: Nacht", "3: Musik", "4: Gaming"};
        for (int i = 0; i < 4; i++) {
            final int presetId = i + 1;
            Button b = makeTvButton(pNames[i], R.drawable.btn_tv_bg, Color.WHITE);
            b.setId(View.generateViewId());
            b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
            b.setOnClickListener(v -> {
                hasUnsavedChanges = false;
                updateApplyButtonUi();
                sendJson("{\"cmd\":\"preset\",\"id\":" + presetId + "}");
            });
            LinearLayout.LayoutParams pItemLp = new LinearLayout.LayoutParams(
                    0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f);
            if (i < 3) pItemLp.rightMargin = dp(8);
            presetRow.addView(b, pItemLp);
            presetBtns[i] = b;
        }

        // 3. Action & Apply Bar (always visible right above the slider list!)
        LinearLayout actionRow = new LinearLayout(this);
        actionRow.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams arLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        arLp.bottomMargin = dp(10);
        outerRoot.addView(actionRow, arLp);

        btnFilterToggle = makeTvButton("48-dB-Filter & EQ: AKTIV", R.drawable.btn_tv_bg, Color.parseColor("#80DEEA"));
        btnFilterToggle.setId(View.generateViewId());
        btnFilterToggle.setOnClickListener(v -> {
            filterEnabled = !filterEnabled;
            updateFilterToggleUi();
            markDirty();
        });
        LinearLayout.LayoutParams ftLp = new LinearLayout.LayoutParams(
                0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.15f);
        ftLp.rightMargin = dp(8);
        actionRow.addView(btnFilterToggle, ftLp);

        btnApply = makeTvButton("\u2713 Einstellungen \u00fcbernehmen", R.drawable.btn_tv_bg, Color.WHITE);
        btnApply.setId(View.generateViewId());
        btnApply.setOnClickListener(v -> applyAllSettings());
        LinearLayout.LayoutParams apLp = new LinearLayout.LayoutParams(
                0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.35f);
        apLp.rightMargin = dp(8);
        actionRow.addView(btnApply, apLp);

        btnReload = makeTvButton("\u21ba Zur\u00fccksetzen", R.drawable.btn_tv_bg, Color.parseColor("#B0BEC5"));
        btnReload.setId(View.generateViewId());
        btnReload.setOnClickListener(v -> {
            hasUnsavedChanges = false;
            updateApplyButtonUi();
            sendJson("{\"cmd\":\"status\"}");
            Toast.makeText(this, "Aktive Werte vom ESP32 geladen", Toast.LENGTH_SHORT).show();
        });
        LinearLayout.LayoutParams rlLp = new LinearLayout.LayoutParams(
                0, LinearLayout.LayoutParams.WRAP_CONTENT, 0.8f);
        actionRow.addView(btnReload, rlLp);

        // 4. Single-Column Vertical Slider List (D-Pad Up/Down = switch slider, Left/Right = adjust)
        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        LinearLayout.LayoutParams scLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f);
        outerRoot.addView(scroll, scLp);

        LinearLayout sliderStack = new LinearLayout(this);
        sliderStack.setOrientation(LinearLayout.VERTICAL);
        sliderStack.setPadding(0, 0, 0, dp(12));
        scroll.addView(sliderStack);

        valGain = new TextView(this);
        sbGain = addSliderCard(sliderStack, "1. Bass-Boost / Gain", valGain, 24, 12, p -> {
            int db = p - 6;
            valGain.setText((db > 0 ? "+" : "") + db + " dB");
            markDirty();
        });
        valGain.setText("+6 dB");

        valCutoff = new TextView(this);
        sbCutoff = addSliderCard(sliderStack, "2. Tiefpass-Frequenz (48 dB)", valCutoff, 40, 20, p -> {
            int hz = p + 25;
            valCutoff.setText(hz + " Hz");
            markDirty();
        });
        valCutoff.setText("45 Hz");

        valSubsonic = new TextView(this);
        sbSubsonic = addSliderCard(sliderStack, "3. Subsonic-Schutzfilter", valSubsonic, 16, 6, p -> {
            int hz = p + 12;
            valSubsonic.setText(hz + " Hz");
            markDirty();
        });
        valSubsonic.setText("18 Hz");

        valSubHarm = new TextView(this);
        sbSubHarm = addSliderCard(sliderStack, "4. Sub-Harmonic Synth (Oktave)", valSubHarm, 20, 0, p -> {
            int pct = p * 5;
            valSubHarm.setText(pct == 0 ? "Aus (0 %)" : (pct + " %"));
            markDirty();
        });
        valSubHarm.setText("Aus (0 %)");

        valGate = new TextView(this);
        sbGate = addSliderCard(sliderStack, "5. Smart-Noise-Gate (Ruhe-Fade)", valGate, 40, 13, p -> {
            int db = p - 65;
            valGate.setText(db <= -65 ? "Aus (-65 dB)" : (db + " dB"));
            markDirty();
        });
        valGate.setText("-52 dB");

        valLimiter = new TextView(this);
        sbLimiter = addSliderCard(sliderStack, "6. Soft-Limiter Schwelle", valLimiter, 14, 11, p -> {
            int pct = 30 + (p * 5);
            valLimiter.setText(pct + " %");
            markDirty();
        });
        valLimiter.setText("85 %");

        // Pressing Down past the last slider jumps straight onto "Einstellungen \u00fcbernehmen"
        sbLimiter.setNextFocusDownId(btnApply.getId());

        updatePresetButtonsUi();
        updateApplyButtonUi();
        setContentView(outerRoot);
        presetBtns[0].requestFocus();
    }

    private Button makeTvButton(String text, int bgRes, int textColor) {
        Button b = new Button(this);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextColor(textColor);
        b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        b.setTypeface(null, Typeface.BOLD);
        b.setBackgroundResource(bgRes);
        b.setPadding(dp(14), dp(10), dp(14), dp(10));
        b.setFocusable(true);
        b.setFocusableInTouchMode(false);
        return b;
    }

    private interface ProgressListener {
        void onChanged(int progress);
    }

    private SeekBar addSliderCard(LinearLayout parent, String title, TextView valView, int max, int initial, ProgressListener listener) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackgroundColor(Color.parseColor("#171B22"));
        card.setPadding(dp(18), dp(10), dp(18), dp(10));
        LinearLayout.LayoutParams cLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        cLp.bottomMargin = dp(8);
        parent.addView(card, cLp);

        LinearLayout top = new LinearLayout(this);
        top.setOrientation(LinearLayout.HORIZONTAL);
        card.addView(top);

        TextView lbl = new TextView(this);
        lbl.setText(title);
        lbl.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        lbl.setTypeface(null, Typeface.BOLD);
        lbl.setTextColor(Color.parseColor("#E5E9F0"));
        top.addView(lbl, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f));

        valView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16);
        valView.setTypeface(null, Typeface.BOLD);
        valView.setTextColor(Color.parseColor("#00E5FF"));
        top.addView(valView);

        SeekBar sb = new SeekBar(this);
        sb.setId(View.generateViewId());
        sb.setMax(max);
        sb.setProgress(initial);
        sb.setKeyProgressIncrement(1);
        sb.setFocusable(true);
        sb.setPadding(dp(4), dp(8), dp(4), dp(4));
        sb.setOnFocusChangeListener((v, hasFocus) -> {
            card.setBackgroundColor(Color.parseColor(hasFocus ? "#1E313D" : "#171B22"));
            lbl.setTextColor(hasFocus ? Color.WHITE : Color.parseColor("#E5E9F0"));
        });
        sb.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(SeekBar seekBar, int progress, boolean fromUser) {
                if (isSyncingUi) return;
                listener.onChanged(progress);
            }
            @Override public void onStartTrackingTouch(SeekBar seekBar) {}
            @Override public void onStopTrackingTouch(SeekBar seekBar) {}
        });
        card.addView(sb);
        return sb;
    }

    private void markDirty() {
        if (!hasUnsavedChanges) {
            hasUnsavedChanges = true;
            updateApplyButtonUi();
        }
    }

    private void updateApplyButtonUi() {
        if (hasUnsavedChanges) {
            btnApply.setText("\u25cf Einstellungen \u00fcbernehmen");
            btnApply.setBackgroundResource(R.drawable.apply_pending_bg);
            btnApply.setTextColor(Color.BLACK);
        } else {
            btnApply.setText("\u2713 Einstellungen \u00fcbernehmen");
            btnApply.setBackgroundResource(R.drawable.btn_tv_bg);
            btnApply.setTextColor(Color.parseColor("#A5D6A7"));
        }
    }

    private void applyAllSettings() {
        if (!connected) {
            Toast.makeText(this, "Nicht mit dem ESP32 verbunden.", Toast.LENGTH_SHORT).show();
            return;
        }
        int gain = sbGain.getProgress() - 6;
        int cutoff = sbCutoff.getProgress() + 25;
        int subsonic = sbSubsonic.getProgress() + 12;
        int subharm = sbSubHarm.getProgress() * 5;
        int gatedb = sbGate.getProgress() - 65;
        int limiter = 30 + (sbLimiter.getProgress() * 5);

        String cmd = String.format(Locale.US,
                "{\"cmd\":\"set\",\"gain\":%d,\"cutoff\":%d,\"subsonic\":%d,\"subharm\":%d,\"gatedb\":%d,\"limiter\":%d,\"en\":%d}",
                gain, cutoff, subsonic, subharm, gatedb, limiter, filterEnabled ? 1 : 0);

        hasUnsavedChanges = false;
        updateApplyButtonUi();
        sendJson(cmd);
        Toast.makeText(this, "Einstellungen \u00fcbernommen!", Toast.LENGTH_SHORT).show();
    }

    private void updatePresetButtonsUi() {
        for (int i = 0; i < 4; i++) {
            boolean act = (i == activePreset);
            presetBtns[i].setBackgroundResource(act ? R.drawable.preset_active_bg : R.drawable.btn_tv_bg);
            presetBtns[i].setTextColor(act ? Color.BLACK : Color.WHITE);
        }
    }

    private void updateFilterToggleUi() {
        btnFilterToggle.setText(filterEnabled ? "48-dB-Filter: AKTIV" : "48-dB-Filter: BYPASS (AUS)");
        btnFilterToggle.setTextColor(filterEnabled ? Color.parseColor("#80DEEA") : Color.parseColor("#FF8A80"));
    }

    private boolean hasBtPermission() {
        if (Build.VERSION.SDK_INT >= 31) {
            return checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED;
        }
        return true;
    }

    private void checkPermissionsAndAutoConnect() {
        if (btAdapter == null) {
            tvStatus.setText("Kein Bluetooth-Adapter gefunden");
            return;
        }
        if (!hasBtPermission()) {
            requestPermissions(new String[]{
                    Manifest.permission.BLUETOOTH_CONNECT,
                    Manifest.permission.BLUETOOTH_SCAN
            }, REQ_BT_PERM);
            return;
        }
        autoConnectShaker();
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        if (requestCode == REQ_BT_PERM && hasBtPermission()) {
            autoConnectShaker();
        } else {
            tvStatus.setText("Bluetooth-Berechtigung fehlt");
        }
    }

    private void autoConnectShaker() {
        if (!hasBtPermission() || btAdapter == null) return;
        Set<BluetoothDevice> bonded = btAdapter.getBondedDevices();
        if (bonded == null || bonded.isEmpty()) {
            tvStatus.setText("Kein gekoppeltes Bluetooth-Ger\u00e4t gefunden");
            return;
        }
        BluetoothDevice target = null;
        for (BluetoothDevice d : bonded) {
            String n = d.getName();
            if (n != null && n.toLowerCase(Locale.ROOT).contains("shaker")) {
                target = d;
                break;
            }
        }
        if (target != null) {
            connectToDevice(target);
        } else {
            tvStatus.setText("Nicht verbunden \u2013 bitte Shaker-DSP ausw\u00e4hlen");
        }
    }

    private void showDevicePicker() {
        if (!hasBtPermission() || btAdapter == null) {
            checkPermissionsAndAutoConnect();
            return;
        }
        Set<BluetoothDevice> bonded = btAdapter.getBondedDevices();
        if (bonded == null || bonded.isEmpty()) {
            Toast.makeText(this, "Bitte Shaker-DSP zuerst in den Android TV Bluetooth-Einstellungen koppeln.", Toast.LENGTH_LONG).show();
            return;
        }
        final List<BluetoothDevice> list = new ArrayList<>(bonded);
        String[] names = new String[list.size()];
        for (int i = 0; i < list.size(); i++) {
            String n = list.get(i).getName();
            names[i] = (n != null && !n.isEmpty() ? n : "Unbekannt") + " (" + list.get(i).getAddress() + ")";
        }
        new AlertDialog.Builder(this)
                .setTitle("Shaker-DSP Bluetooth-Ger\u00e4t w\u00e4hlen")
                .setItems(names, (dialog, which) -> connectToDevice(list.get(which)))
                .show();
    }

    private void connectToDevice(BluetoothDevice device) {
        closeSocket();
        final String devName = device.getName() != null ? device.getName() : device.getAddress();
        tvStatus.setText("Verbinde mit " + devName + "...");
        tvStatus.setTextColor(Color.parseColor("#FFD54F"));

        new Thread(() -> {
            try {
                if (btAdapter.isDiscovering()) {
                    btAdapter.cancelDiscovery();
                }
                BluetoothSocket sock;
                try {
                    sock = device.createRfcommSocketToServiceRecord(SPP_UUID);
                    sock.connect();
                } catch (Exception firstEx) {
                    Method m = device.getClass().getMethod("createRfcommSocket", int.class);
                    sock = (BluetoothSocket) m.invoke(device, 1);
                    sock.connect();
                }
                btSocket = sock;
                btOut = sock.getOutputStream();
                connected = true;

                mainHandler.post(() -> {
                    tvStatus.setText("Verbunden: " + devName);
                    tvStatus.setTextColor(Color.parseColor("#69F0AE"));
                });

                sendJson("{\"cmd\":\"status\"}");

                BufferedReader reader = new BufferedReader(
                        new InputStreamReader(sock.getInputStream(), StandardCharsets.UTF_8));
                String line;
                while (connected && (line = reader.readLine()) != null) {
                    final String jsonLine = line.trim();
                    if (!jsonLine.isEmpty()) {
                        mainHandler.post(() -> handleEspResponse(jsonLine));
                    }
                }
            } catch (Exception e) {
                connected = false;
                mainHandler.post(() -> {
                    tvStatus.setText("Getrennt (" + e.getMessage() + ")");
                    tvStatus.setTextColor(Color.parseColor("#FF8A80"));
                });
            }
        }).start();
    }

    private void closeSocket() {
        connected = false;
        try { if (btOut != null) btOut.close(); } catch (Exception ignored) {}
        try { if (btSocket != null) btSocket.close(); } catch (Exception ignored) {}
        btOut = null;
        btSocket = null;
    }

    private void sendJson(String json) {
        if (!connected || btOut == null) return;
        new Thread(() -> {
            try {
                byte[] data = (json + "\n").getBytes(StandardCharsets.UTF_8);
                synchronized (this) {
                    if (btOut != null) {
                        btOut.write(data);
                        btOut.flush();
                    }
                }
            } catch (Exception e) {
                connected = false;
                mainHandler.post(() -> {
                    tvStatus.setText("Verbindung verloren \u2013 bitte neu verbinden");
                    tvStatus.setTextColor(Color.parseColor("#FF8A80"));
                });
            }
        }).start();
    }

    private void confirmSwitchToWifi() {
        if (!connected) {
            Toast.makeText(this, "Nicht mit dem ESP32 verbunden.", Toast.LENGTH_SHORT).show();
            return;
        }
        new AlertDialog.Builder(this)
                .setTitle("In den WLAN-Modus wechseln?")
                .setMessage("Der ESP32 aktiviert das WLAN (blaue LED geht aus) und startet neu.\nDanach kannst du die komplette Web-UI wieder im Browser \u00f6ffnen.")
                .setPositiveButton("WLAN aktivieren", (d, w) -> {
                    sendJson("{\"cmd\":\"wifi\"}");
                    tvStatus.setText("Wechsle zu WLAN-Modus (ESP32 startet neu)...");
                    tvStatus.setTextColor(Color.parseColor("#80DEEA"));
                })
                .setNegativeButton("Abbrechen", null)
                .show();
    }

    private void handleEspResponse(String json) {
        if (json.contains("\"mode\":\"wifi\"")) {
            Toast.makeText(this, "ESP32 wechselt jetzt in den WLAN-Modus!", Toast.LENGTH_LONG).show();
            return;
        }
        if (!json.contains("\"preset\"")) return;

        String ver = extractJsonString(json, "ver", "2.0.1");
        int heapKb = extractJsonInt(json, "heap_kb", 0);
        boolean btOnly = extractJsonBool(json, "bt_only", true);
        String ip = extractJsonString(json, "ip", "");
        boolean btConn = extractJsonBool(json, "bt_conn", false);
        String btSrc = extractJsonString(json, "bt_name", "");

        String modeStr = btOnly ? "BT-Only (WLAN aus)" : ("WLAN + BT" + (!ip.isEmpty() ? " \u00b7 " + ip : ""));
        String audioStr = btConn ? ("Audio: " + (btSrc.isEmpty() ? "Aktiv" : btSrc)) : "Kein Audio-Stream";
        tvSubStatus.setText("FW v" + ver + "  |  " + modeStr + "  |  RAM: " + heapKb + " KB  |  " + audioStr);

        if (hasUnsavedChanges) {
            return;
        }

        isSyncingUi = true;
        try {
            int preset = extractJsonInt(json, "preset", activePreset);
            if (preset >= 0 && preset <= 3) {
                activePreset = preset;
                updatePresetButtonsUi();
            }

            filterEnabled = extractJsonBool(json, "en", filterEnabled);
            updateFilterToggleUi();

            int gain = (int) Math.round(extractJsonDouble(json, "gain", 6.0));
            gain = Math.max(-6, Math.min(18, gain));
            sbGain.setProgress(gain + 6);
            valGain.setText((gain > 0 ? "+" : "") + gain + " dB");

            int cutoff = (int) Math.round(extractJsonDouble(json, "cutoff", 45.0));
            cutoff = Math.max(25, Math.min(65, cutoff));
            sbCutoff.setProgress(cutoff - 25);
            valCutoff.setText(cutoff + " Hz");

            int subsonic = (int) Math.round(extractJsonDouble(json, "subsonic", 18.0));
            subsonic = Math.max(12, Math.min(28, subsonic));
            sbSubsonic.setProgress(subsonic - 12);
            valSubsonic.setText(subsonic + " Hz");

            int subharm = extractJsonInt(json, "subharm", 0);
            subharm = Math.max(0, Math.min(100, subharm));
            sbSubHarm.setProgress(Math.round(subharm / 5f));
            valSubHarm.setText(subharm == 0 ? "Aus (0 %)" : (subharm + " %"));

            int gatedb = (int) Math.round(extractJsonDouble(json, "gatedb", -52.0));
            gatedb = Math.max(-65, Math.min(-25, gatedb));
            sbGate.setProgress(gatedb + 65);
            valGate.setText(gatedb <= -65 ? "Aus (-65 dB)" : (gatedb + " dB"));

            int limiter = extractJsonInt(json, "limiter", 85);
            limiter = Math.max(30, Math.min(100, limiter));
            sbLimiter.setProgress(Math.round((limiter - 30) / 5f));
            valLimiter.setText(limiter + " %");
        } finally {
            isSyncingUi = false;
        }
    }

    private int extractJsonInt(String json, String key, int def) {
        return (int) Math.round(extractJsonDouble(json, key, def));
    }

    private double extractJsonDouble(String json, String key, double def) {
        String pat = "\"" + key + "\":";
        int idx = json.indexOf(pat);
        if (idx < 0) return def;
        idx += pat.length();
        while (idx < json.length() && (json.charAt(idx) == ' ' || json.charAt(idx) == '\t')) idx++;
        int end = idx;
        while (end < json.length()) {
            char c = json.charAt(end);
            if ((c >= '0' && c <= '9') || c == '-' || c == '+' || c == '.') end++;
            else break;
        }
        if (end == idx) return def;
        try {
            return Double.parseDouble(json.substring(idx, end));
        } catch (Exception e) {
            return def;
        }
    }

    private boolean extractJsonBool(String json, String key, boolean def) {
        String pat = "\"" + key + "\":";
        int idx = json.indexOf(pat);
        if (idx < 0) return def;
        idx += pat.length();
        while (idx < json.length() && json.charAt(idx) == ' ') idx++;
        if (json.startsWith("true", idx)) return true;
        if (json.startsWith("false", idx)) return false;
        return def;
    }

    private String extractJsonString(String json, String key, String def) {
        String pat = "\"" + key + "\":\"";
        int idx = json.indexOf(pat);
        if (idx < 0) return def;
        idx += pat.length();
        int end = json.indexOf('"', idx);
        if (end < 0) return def;
        return json.substring(idx, end);
    }
}
'@
    [System.IO.File]::WriteAllText("$AppDir\app\src\main\java\de\shakerdsp\tv\MainActivity.java", $MainActivityJava, $Utf8NoBom)

    Push-Location $AppDir
    try {
        & $GradleBat assembleDebug --no-daemon
        if ($LASTEXITCODE -ne 0) {
            throw "Gradle APK-Build fehlgeschlagen (Exit-Code $LASTEXITCODE)."
        }
    } finally {
        Pop-Location
    }

    $BuiltApk = "$AppDir\app\build\outputs\apk\debug\app-debug.apk"
    if (-not (Test-Path $BuiltApk)) {
        throw "Die erzeugte APK-Datei wurde nicht gefunden unter: $BuiltApk"
    }

    $FinalApk = Join-Path $OutDir "ShakerDSP-TV.apk"
    Copy-Item -Path $BuiltApk -Destination $FinalApk -Force

    Write-Host "`n==========================================================" -ForegroundColor Green
    Write-Host "  FERTIG! ShakerDSP-TV.apk (v1.2) wurde erstellt:" -ForegroundColor Green
    Write-Host "  $FinalApk" -ForegroundColor White
    Write-Host "==========================================================" -ForegroundColor Green
}
catch {
    Write-Host "`nFEHLER: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
finally {
    Read-Host "`nDrücke ENTER zum Schließen des Fensters"
}
