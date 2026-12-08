#!/usr/bin/env bash
# =============================================================================
# FPS Monitor - one-shot script: writes the whole Android project, then builds
# the debug APK with ./gradlew assembleDebug.
#
#   bash build_fpsmonitor.sh [target-dir] [--write-only]
#
# Needs: JDK 17+, Android SDK (ANDROID_HOME), internet for the first Gradle sync.
# Output: <target-dir>/app/build/outputs/apk/debug/app-debug.apk
# =============================================================================
set -euo pipefail

DIR="${1:-FpsMonitor}"
WRITE_ONLY="${2:-}"
die() { echo "ERROR: $*" >&2; exit 1; }

mkdir -p "$DIR"
cd "$DIR"
echo "==> Writing project files into $(pwd)"
mkdir -p '.github/workflows'
cat > '.github/workflows/build.yml' <<'__FPSMON_EOF__'
name: Build APK
on:
  push:
    branches: [main]
  workflow_dispatch:
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with: { distribution: temurin, java-version: 17 }
      - uses: android-actions/setup-android@v3
      - uses: gradle/actions/setup-gradle@v4
        with: { gradle-version: "8.7" }
      - run: gradle :app:assembleDebug --no-daemon
      - uses: actions/upload-artifact@v4
        with:
          name: FpsMonitor-debug-apk
          path: app/build/outputs/apk/debug/*.apk
__FPSMON_EOF__
cat > 'README.md' <<'__FPSMON_EOF__'
# FPS Monitor

Floating FPS / CPU / GPU / temperature / RAM overlay for Android 13+ (built for Tecno Camon 20).

## Modes
| Mode | FPS source | How |
|------|-----------|-----|
| Auto | best available | Shizuku -> Root -> ADB (DUMP) -> Normal |
| Shizuku | SurfaceFlinger (real game FPS) | start Shizuku, tap "Shizuku access" |
| Root | SurfaceFlinger | `su` |
| ADB | SurfaceFlinger (inside Auto) | `adb shell pm grant com.fpsmonitor.app android.permission.DUMP` |
| Normal | Choreographer / VSYNC | none (display pacing, not game FPS) |

Overlay tag: `SF` = SurfaceFlinger game FPS, `VS` = VSYNC pacing.

## Build
    ./build_fpsmonitor.sh          # or: gradle :app:assembleDebug
APK: app/build/outputs/apk/debug/app-debug.apk

## Smart Panel / Game Mode
Pin **FPS Toggle** (invisible one-tap entry) and add the Quick Settings tile.
Set Battery -> Unrestricted so HiOS does not kill the service.

## If something shows n/a
Open the app -> Diagnostics. It lists the SurfaceFlinger layer, last error and which GPU sysfs
nodes were found. GPU nodes differ per kernel; edit `Sysfs.GPU_FREQ / GPU_LOAD` in Telemetry.kt.
__FPSMON_EOF__
mkdir -p 'app'
cat > 'app/build.gradle.kts' <<'__FPSMON_EOF__'
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.fpsmonitor.app"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.fpsmonitor.app"
        minSdk = 33
        targetSdk = 34
        versionCode = 1
        versionName = "1.0.0"
    }

    buildTypes {
        release {
            // R8 off: Shizuku instantiates ShellService by class name.
            isMinifyEnabled = false
            // Debug-signed so `assembleRelease` is installable. Replace with your own keystore to distribute.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures {
        viewBinding = true
        aidl = true
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.appcompat:appcompat:1.7.0")
    implementation("dev.rikka.shizuku:api:13.1.5")
    implementation("dev.rikka.shizuku:provider:13.1.5")
}
__FPSMON_EOF__
mkdir -p 'app/src/main'
cat > 'app/src/main/AndroidManifest.xml' <<'__FPSMON_EOF__'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:tools="http://schemas.android.com/tools">

    <uses-permission android:name="android.permission.SYSTEM_ALERT_WINDOW" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE" />
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
    <!-- Grantable over ADB: adb shell pm grant com.fpsmonitor.app android.permission.DUMP -->
    <uses-permission
        android:name="android.permission.DUMP"
        tools:ignore="ProtectedPermissions" />
    <uses-permission android:name="moe.shizuku.manager.permission.API_V23" />

    <queries>
        <package android:name="moe.shizuku.privileged.api" />
    </queries>

    <application
        android:allowBackup="false"
        android:icon="@mipmap/ic_launcher"
        android:label="@string/app_name"
        android:supportsRtl="true"
        android:theme="@style/Theme.FpsMonitor">

        <!-- Settings screen -->
        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:launchMode="singleTop">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>

        <!-- One-tap show/hide entry. Pin THIS one in the HiOS Smart Panel. -->
        <activity
            android:name=".ToggleActivity"
            android:exported="true"
            android:excludeFromRecents="true"
            android:label="@string/toggle_label"
            android:noHistory="true"
            android:theme="@android:style/Theme.NoDisplay">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>

        <service
            android:name=".OverlayService"
            android:exported="false"
            android:foregroundServiceType="specialUse">
            <property
                android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"
                android:value="floating_system_monitor_overlay" />
        </service>

        <service
            android:name=".MonitorTileService"
            android:exported="true"
            android:icon="@drawable/ic_monitor"
            android:label="@string/tile_label"
            android:permission="android.permission.BIND_QUICK_SETTINGS_TILE">
            <intent-filter>
                <action android:name="android.service.quicksettings.action.QS_TILE" />
            </intent-filter>
            <meta-data
                android:name="android.service.quicksettings.TOGGLEABLE_TILE"
                android:value="true" />
        </service>

        <provider
            android:name="rikka.shizuku.ShizukuProvider"
            android:authorities="${applicationId}.shizuku"
            android:enabled="true"
            android:exported="true"
            android:multiprocess="false"
            android:permission="android.permission.INTERACT_ACROSS_USERS_FULL" />
    </application>
</manifest>
__FPSMON_EOF__
mkdir -p 'app/src/main/aidl/com/fpsmonitor/app'
cat > 'app/src/main/aidl/com/fpsmonitor/app/IShellService.aidl' <<'__FPSMON_EOF__'
package com.fpsmonitor.app;

interface IShellService {
    // Reserved destroy() transaction required by Shizuku UserService.
    void destroy() = 16777114;
    String exec(String command) = 1;
}
__FPSMON_EOF__
mkdir -p 'app/src/main/java/com/fpsmonitor/app'
cat > 'app/src/main/java/com/fpsmonitor/app/Backends.kt' <<'__FPSMON_EOF__'
package com.fpsmonitor.app

import android.content.Context

/**
 * Picks a privileged shell backend according to [Mode].
 * AUTO order: Shizuku -> Root -> ADB (DUMP granted) -> Normal (no backend).
 */
class BackendResolver(private val ctx: Context) {

    class Result(val backend: ShellBackend?, val label: String, val status: String)

    private class Attempt(val backend: ShellBackend?, val label: String)

    fun resolve(mode: Mode): Result {
        val errors = ArrayList<String>()

        fun tryBackend(name: String, attempt: () -> Attempt): Result? {
            val a = attempt()
            return if (a.backend != null) {
                Result(
                    a.backend, a.label,
                    "Active: ${a.label} - real game FPS via SurfaceFlinger"
                )
            } else {
                errors += "$name: ${a.label}"
                null
            }
        }

        val chosen: Result? = when (mode) {
            Mode.NORMAL -> null
            Mode.SHIZUKU -> tryBackend("Shizuku") { tryShizuku() }
            Mode.ROOT -> tryBackend("Root") { tryRoot() }
            Mode.AUTO -> tryBackend("Shizuku") { tryShizuku() }
                ?: tryBackend("Root") { tryRoot() }
                ?: tryBackend("ADB") { tryAdb() }
        }
        if (chosen != null) return chosen

        val why = if (errors.isEmpty()) "" else " (${errors.joinToString("; ")})"
        return Result(null, "Normal", "Normal mode - UI/VSYNC FPS only$why")
    }

    private fun tryShizuku(): Attempt {
        val b = ShizukuShell(ctx)
        val err = b.connect()
        return if (err == null) Attempt(b, "Shizuku") else {
            b.close()
            Attempt(null, err)
        }
    }

    private fun tryRoot(): Attempt {
        val b = PersistentShell("su")
        val id = b.exec("id")
        return if (id?.contains("uid=0") == true) Attempt(b, "Root") else {
            b.close()
            Attempt(null, "su unavailable or denied")
        }
    }

    private fun tryAdb(): Attempt {
        val b = PersistentShell("sh")
        val t = b.exec("dumpsys SurfaceFlinger --list 2>&1 | head -n 3").orEmpty()
        val bad = t.isBlank() || BAD_MARKERS.any { t.contains(it, ignoreCase = true) }
        return if (!bad) Attempt(b, "ADB (DUMP granted)") else {
            b.close()
            Attempt(null, "DUMP permission not granted")
        }
    }

    private companion object {
        val BAD_MARKERS = listOf("denial", "denied", "permission", "not found", "inaccessible")
    }
}
__FPSMON_EOF__
mkdir -p 'app/src/main/java/com/fpsmonitor/app'
cat > 'app/src/main/java/com/fpsmonitor/app/MainActivity.kt' <<'__FPSMON_EOF__'
package com.fpsmonitor.app

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.view.View
import android.widget.SeekBar
import android.widget.Toast
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.StringRes
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.app.AppCompatActivity
import com.fpsmonitor.app.databinding.ActivityMainBinding
import rikka.shizuku.Shizuku

class MainActivity : AppCompatActivity() {

    private lateinit var b: ActivityMainBinding
    private lateinit var prefs: Prefs
    private var syncing = false

    private val notifPermission =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { }

    private val prefListener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
        if (key == Prefs.KEY_STATUS) runOnUiThread { refreshStatus() }
    }

    private val shizukuResult = Shizuku.OnRequestPermissionResultListener { _, grant ->
        runOnUiThread {
            if (grant == PackageManager.PERMISSION_GRANTED) {
                toast(R.string.shizuku_granted)
                OverlayService.recheck(this)
            } else {
                toast(R.string.shizuku_denied)
            }
            refreshShizuku()
        }
    }
    private val shizukuBinder = Shizuku.OnBinderReceivedListener {
        runOnUiThread { refreshShizuku() }
    }
    private val shizukuDead = Shizuku.OnBinderDeadListener {
        runOnUiThread { refreshShizuku() }
    }

    // ------------------------------------------------------------------ lifecycle

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        b = ActivityMainBinding.inflate(layoutInflater)
        setContentView(b.root)
        prefs = Prefs(this)

        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            notifPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
        }

        try {
            Shizuku.addBinderReceivedListenerSticky(shizukuBinder)
            Shizuku.addBinderDeadListener(shizukuDead)
            Shizuku.addRequestPermissionResultListener(shizukuResult)
        } catch (_: Throwable) {
        }

        bindControls()
    }

    override fun onStart() {
        super.onStart()
        prefs.sp.registerOnSharedPreferenceChangeListener(prefListener)
        OverlayService.onStateChanged = { runOnUiThread { syncUi() } }
    }

    override fun onResume() {
        super.onResume()
        syncUi()
    }

    override fun onStop() {
        OverlayService.onStateChanged = null
        prefs.sp.unregisterOnSharedPreferenceChangeListener(prefListener)
        super.onStop()
    }

    override fun onDestroy() {
        try {
            Shizuku.removeBinderReceivedListener(shizukuBinder)
            Shizuku.removeBinderDeadListener(shizukuDead)
            Shizuku.removeRequestPermissionResultListener(shizukuResult)
        } catch (_: Throwable) {
        }
        super.onDestroy()
    }

    // ------------------------------------------------------------------ controls

    private fun bindControls() {
        b.btnGrantOverlay.setOnClickListener {
            startActivity(
                Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName"))
            )
        }

        b.swOverlay.setOnCheckedChangeListener { _, on ->
            if (syncing) return@setOnCheckedChangeListener
            if (on) {
                if (Settings.canDrawOverlays(this)) {
                    OverlayService.start(this)
                } else {
                    syncing = true
                    b.swOverlay.isChecked = false
                    syncing = false
                    toast(R.string.overlay_needed_toast)
                    b.btnGrantOverlay.performClick()
                }
            } else {
                OverlayService.stop(this)
            }
        }

        b.rgMode.setOnCheckedChangeListener { _, id ->
            if (syncing) return@setOnCheckedChangeListener
            val m = when (id) {
                R.id.rbShizuku -> Mode.SHIZUKU
                R.id.rbRoot -> Mode.ROOT
                R.id.rbNormal -> Mode.NORMAL
                else -> Mode.AUTO
            }
            prefs.mode = m // the running service re-resolves its backend on change
            refreshHint()
            if (m == Mode.SHIZUKU) requestShizuku()
        }

        b.btnShizuku.setOnClickListener { requestShizuku() }
        b.btnRecheck.setOnClickListener {
            if (OverlayService.isRunning) {
                OverlayService.recheck(this)
                toast(R.string.rechecking)
            } else {
                toast(R.string.start_overlay_first)
            }
        }
        b.btnDiag.setOnClickListener { showDiagnostics() }

        b.sbInterval.onProgress { p ->
            prefs.intervalMs = 250 + p * 50
            refreshLabels()
        }
        b.sbOpacity.onProgress { p ->
            prefs.opacity = 30 + p
            refreshLabels()
        }
        b.btnResetPos.setOnClickListener { prefs.resetPosition() }
    }

    private fun syncUi() {
        syncing = true
        b.cardPermission.visibility =
            if (Settings.canDrawOverlays(this)) View.GONE else View.VISIBLE
        b.swOverlay.isChecked = OverlayService.isRunning
        b.rgMode.check(
            when (prefs.mode) {
                Mode.AUTO -> R.id.rbAuto
                Mode.SHIZUKU -> R.id.rbShizuku
                Mode.ROOT -> R.id.rbRoot
                Mode.NORMAL -> R.id.rbNormal
            }
        )
        b.sbInterval.progress = (prefs.intervalMs - 250) / 50
        b.sbOpacity.progress = prefs.opacity - 30
        syncing = false
        refreshLabels()
        refreshHint()
        refreshStatus()
        refreshShizuku()
    }

    private fun refreshLabels() {
        b.tvIntervalLabel.text = getString(R.string.interval_label, prefs.intervalMs)
        b.tvOpacityLabel.text = getString(R.string.opacity_label, prefs.opacity)
    }

    private fun refreshHint() {
        b.tvModeHint.setText(
            when (prefs.mode) {
                Mode.AUTO -> R.string.hint_auto
                Mode.SHIZUKU -> R.string.hint_shizuku
                Mode.ROOT -> R.string.hint_root
                Mode.NORMAL -> R.string.hint_normal
            }
        )
    }

    private fun refreshStatus() {
        b.tvStatus.text = when {
            !OverlayService.isRunning -> getString(R.string.status_off)
            prefs.status.isBlank() -> getString(R.string.status_starting)
            else -> prefs.status
        }
    }

    private fun refreshShizuku() {
        b.tvShizuku.text = try {
            when {
                !Shizuku.pingBinder() -> getString(R.string.shizuku_state_off)
                Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED ->
                    getString(R.string.shizuku_state_ready)
                else -> getString(R.string.shizuku_state_perm)
            }
        } catch (t: Throwable) {
            getString(R.string.shizuku_state_off)
        }
    }

    private fun requestShizuku() {
        try {
            when {
                !Shizuku.pingBinder() -> {
                    toast(R.string.shizuku_not_running)
                    packageManager.getLaunchIntentForPackage("moe.shizuku.privileged.api")
                        ?.let { startActivity(it) }
                }
                Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED ->
                    toast(R.string.shizuku_granted)
                Shizuku.shouldShowRequestPermissionRationale() -> toast(R.string.shizuku_denied)
                else -> Shizuku.requestPermission(REQ_SHIZUKU)
            }
        } catch (t: Throwable) {
            toast(R.string.shizuku_not_running)
        }
    }

    private fun showDiagnostics() {
        val text = OverlayService.diagnostics()
        AlertDialog.Builder(this)
            .setTitle(R.string.diag_title)
            .setMessage(text)
            .setPositiveButton(R.string.close, null)
            .setNeutralButton(R.string.copy) { _, _ ->
                val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                cm.setPrimaryClip(ClipData.newPlainText("FPS Monitor diagnostics", text))
                toast(R.string.copied)
            }
            .show()
    }

    private fun toast(@StringRes id: Int) = Toast.makeText(this, id, Toast.LENGTH_SHORT).show()

    private companion object {
        const val REQ_SHIZUKU = 4711
    }
}

private fun SeekBar.onProgress(block: (Int) -> Unit) {
    setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
        override fun onProgressChanged(seekBar: SeekBar?, progress: Int, fromUser: Boolean) {
            if (fromUser) block(progress)
        }

        override fun onStartTrackingTouch(seekBar: SeekBar?) {}
        override fun onStopTrackingTouch(seekBar: SeekBar?) {}
    })
}
__FPSMON_EOF__
mkdir -p 'app/src/main/java/com/fpsmonitor/app'
cat > 'app/src/main/java/com/fpsmonitor/app/MonitorTileService.kt' <<'__FPSMON_EOF__'
package com.fpsmonitor.app

import android.app.PendingIntent
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.provider.Settings
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/** Quick Settings tile that toggles the floating monitor. */
class MonitorTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        render(OverlayService.isRunning)
    }

    override fun onClick() {
        super.onClick()
        when {
            OverlayService.isRunning -> {
                OverlayService.stop(this)
                render(false)
            }
            !Settings.canDrawOverlays(this) -> openApp()
            else -> try {
                OverlayService.start(this)
                render(true)
            } catch (e: Exception) {
                openApp()
            }
        }
    }

    private fun render(on: Boolean) {
        val tile = qsTile ?: return
        tile.state = if (on) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.label = getString(R.string.tile_label)
        tile.subtitle = getString(if (on) R.string.tile_on else R.string.tile_off)
        tile.icon = Icon.createWithResource(this, R.drawable.ic_monitor)
        tile.updateTile()
    }

    /** Opens the settings screen (used when the overlay permission is missing). */
    private fun openApp() {
        val intent = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(
                PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE)
            )
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(intent)
        }
    }
}
__FPSMON_EOF__
mkdir -p 'app/src/main/java/com/fpsmonitor/app'
cat > 'app/src/main/java/com/fpsmonitor/app/OverlayService.kt' <<'__FPSMON_EOF__'
package com.fpsmonitor.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.ServiceInfo
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.service.quicksettings.TileService
import android.view.Gravity
import android.view.LayoutInflater
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.TextView
import androidx.core.content.ContextCompat
import rikka.shizuku.Shizuku
import java.util.Locale
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Foreground service that owns the floating pill, the sampler thread and the privileged backend.
 */
class OverlayService : Service() {

    companion object {
        const val ACTION_STOP = "com.fpsmonitor.app.action.STOP"
        const val ACTION_RECHECK = "com.fpsmonitor.app.action.RECHECK"
        private const val CHANNEL_ID = "monitor"
        private const val NOTIF_ID = 1001

        @Volatile
        var isRunning = false
            private set

        @Volatile
        private var diagnosticsProvider: (() -> String)? = null

        /** Invoked on the main thread when the overlay starts or stops. */
        var onStateChanged: ((Boolean) -> Unit)? = null

        fun start(ctx: Context) {
            ContextCompat.startForegroundService(ctx, Intent(ctx, OverlayService::class.java))
        }

        fun stop(ctx: Context) {
            ctx.stopService(Intent(ctx, OverlayService::class.java))
        }

        /** Re-resolve the privileged backend (after granting Shizuku, changing mode, ...). */
        fun recheck(ctx: Context) {
            if (isRunning) {
                ctx.startService(
                    Intent(ctx, OverlayService::class.java).setAction(ACTION_RECHECK)
                )
            }
        }

        fun diagnostics(): String = diagnosticsProvider?.invoke()
            ?: "Overlay is not running. Start it, open a game, then run diagnostics again."
    }

    private lateinit var prefs: Prefs
    private lateinit var wm: WindowManager
    private lateinit var lp: WindowManager.LayoutParams
    private lateinit var root: View
    private lateinit var details: View
    private lateinit var tvFps: TextView
    private lateinit var tvCpu: TextView
    private lateinit var tvGpu: TextView
    private lateinit var tvSys: TextView
    private lateinit var btnCollapse: TextView
    private lateinit var btnClose: TextView

    private lateinit var frames: FrameMeter
    private lateinit var sampler: TelemetrySampler
    private lateinit var resolver: BackendResolver
    private lateinit var worker: HandlerThread
    private lateinit var bg: Handler
    private val main = Handler(Looper.getMainLooper())

    @Volatile private var shell: ShellBackend? = null
    @Volatile private var activeBackend = "none"
    @Volatile private var initialised = false
    @Volatile private var destroyed = false
    private var attached = false

    private val prefListener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
        if (initialised) onPrefChanged(key)
    }

    private val binderListener = Shizuku.OnBinderReceivedListener {
        // Shizuku started after us: upgrade to it if the user wants Shizuku/Auto.
        if (initialised && !destroyed && activeBackend != "Shizuku" &&
            (prefs.mode == Mode.AUTO || prefs.mode == Mode.SHIZUKU)
        ) {
            bg.post { initBackend() }
        }
    }

    private val tick = object : Runnable {
        override fun run() {
            if (destroyed) return
            try {
                val snap = sampler.sample()
                main.post { if (!destroyed) render(snap) }
            } catch (t: Throwable) {
                // keep the loop alive
            }
            bg.postDelayed(this, prefs.intervalMs.toLong())
        }
    }

    // ------------------------------------------------------------------ lifecycle

    override fun onCreate() {
        super.onCreate()
        prefs = Prefs(this)
        createChannel()
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                NOTIF_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            )
        } else {
            startForeground(NOTIF_ID, notification)
        }
        if (!Settings.canDrawOverlays(this)) {
            stopSelf()
            return
        }

        wm = getSystemService(WindowManager::class.java)
        buildOverlay()
        frames = FrameMeter().also { it.start() }
        sampler = TelemetrySampler(this, frames)
        resolver = BackendResolver(this)
        worker = HandlerThread("fpsmon-sampler").also { it.start() }
        bg = Handler(worker.looper)

        prefs.sp.registerOnSharedPreferenceChangeListener(prefListener)
        try {
            Shizuku.addBinderReceivedListener(binderListener)
        } catch (_: Throwable) {
        }
        diagnosticsProvider = { sampler.diagnostics() }
        initialised = true
        isRunning = true
        notifyState(true)

        bg.post { initBackend() }
        bg.post(tick)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> stopSelf()
            ACTION_RECHECK -> if (initialised && !destroyed) bg.post { initBackend() }
        }
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (initialised) root.post { clampAndApply() }
    }

    override fun onDestroy() {
        destroyed = true
        isRunning = false
        if (initialised) {
            diagnosticsProvider = null
            prefs.sp.unregisterOnSharedPreferenceChangeListener(prefListener)
            try {
                Shizuku.removeBinderReceivedListener(binderListener)
            } catch (_: Throwable) {
            }
            bg.removeCallbacksAndMessages(null)
            frames.stop()
            shell?.close()
            shell = null
            worker.quitSafely()
            if (attached) {
                try {
                    wm.removeView(root)
                } catch (_: Exception) {
                }
                attached = false
            }
        }
        notifyState(false)
        super.onDestroy()
    }

    private fun notifyState(on: Boolean) {
        onStateChanged?.invoke(on)
        try {
            TileService.requestListeningState(
                this, ComponentName(this, MonitorTileService::class.java)
            )
        } catch (_: Exception) {
        }
    }

    // ------------------------------------------------------------------ backend

    /** Runs on the sampler thread. */
    private fun initBackend() {
        if (destroyed) return
        shell?.close()
        shell = null
        activeBackend = "none"
        sampler.setBackend(null, "none")

        val r = resolver.resolve(prefs.mode)
        if (destroyed) {
            r.backend?.close()
            return
        }
        shell = r.backend
        activeBackend = if (r.backend != null) r.label else "none"
        sampler.setBackend(r.backend, r.label)
        prefs.status = r.status
    }

    // ------------------------------------------------------------------ overlay window

    private fun buildOverlay() {
        root = LayoutInflater.from(this).inflate(R.layout.overlay_pill, null)
        details = root.findViewById(R.id.details)
        tvFps = root.findViewById(R.id.tvFps)
        tvCpu = root.findViewById(R.id.tvCpu)
        tvGpu = root.findViewById(R.id.tvGpu)
        tvSys = root.findViewById(R.id.tvSys)
        btnCollapse = root.findViewById(R.id.btnCollapse)
        btnClose = root.findViewById(R.id.btnClose)

        lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = prefs.posX
            y = prefs.posY
            layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        }

        btnClose.setOnClickListener { stopSelf() }
        btnCollapse.setOnClickListener { prefs.collapsed = !prefs.collapsed }
        attachDrag(root)
        applyCollapsed()
        applyOpacity()

        wm.addView(root, lp)
        attached = true
        root.post { clampAndApply() }
    }

    /** Dragging only moves our own small window; everything outside it still reaches the game. */
    private fun attachDrag(v: View) {
        var downX = 0f
        var downY = 0f
        var startX = 0
        var startY = 0
        v.setOnTouchListener { _, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = e.rawX
                    downY = e.rawY
                    startX = lp.x
                    startY = lp.y
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    lp.x = startX + (e.rawX - downX).roundToInt()
                    lp.y = startY + (e.rawY - downY).roundToInt()
                    clampAndApply()
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    prefs.setPosition(lp.x, lp.y)
                    true
                }
                else -> false
            }
        }
    }

    private fun clampAndApply() {
        val dm = resources.displayMetrics
        lp.x = lp.x.coerceIn(0, max(0, dm.widthPixels - root.width))
        lp.y = lp.y.coerceIn(0, max(0, dm.heightPixels - root.height))
        if (attached) {
            try {
                wm.updateViewLayout(root, lp)
            } catch (_: Exception) {
            }
        }
    }

    private fun onPrefChanged(key: String?) {
        when (key) {
            Prefs.KEY_OPACITY -> applyOpacity()
            Prefs.KEY_COLLAPSED -> applyCollapsed()
            Prefs.KEY_INTERVAL -> {
                bg.removeCallbacks(tick)
                bg.post(tick)
            }
            Prefs.KEY_MODE -> bg.post { initBackend() }
            Prefs.KEY_X, Prefs.KEY_Y -> {
                if (lp.x != prefs.posX || lp.y != prefs.posY) {
                    lp.x = prefs.posX
                    lp.y = prefs.posY
                    clampAndApply()
                }
            }
        }
    }

    private fun applyOpacity() {
        root.alpha = prefs.opacity / 100f
    }

    private fun applyCollapsed() {
        val c = prefs.collapsed
        details.visibility = if (c) View.GONE else View.VISIBLE
        btnCollapse.text = if (c) "+" else "\u2013"
        root.post { clampAndApply() }
    }

    // ------------------------------------------------------------------ rendering

    private fun render(s: Snapshot) {
        tvFps.text = String.format(
            Locale.US, "FPS %d \u00B7 %dHz \u00B7 %s",
            s.fps.roundToInt(), s.refreshHz.roundToInt(), s.fpsSource
        )
        tvFps.setTextColor(
            when {
                s.fps >= 50f -> COLOR_OK
                s.fps >= 25f -> COLOR_WARN
                else -> COLOR_BAD
            }
        )

        tvCpu.text = if (!s.cpuOk) {
            "CPU n/a (restricted)"
        } else {
            val ghz = if (s.cpuMaxMHz > 0) String.format(Locale.US, "%.1fGHz ", s.cpuMaxMHz / 1000f) else ""
            val bars = s.cpuBars.joinToString("") { BARS[(it * 7 / 100).coerceIn(0, 7)].toString() }
            String.format(
                Locale.US, "CPU %s%d%%%s %s",
                ghz, s.cpuAvgPct, if (s.cpuTrueLoad) "" else "clk", bars
            )
        }

        tvGpu.text = when {
            s.gpuMHz != null && s.gpuPct != null -> "GPU ${s.gpuMHz}MHz ${s.gpuPct}%"
            s.gpuMHz != null -> "GPU ${s.gpuMHz}MHz"
            s.gpuPct != null -> "GPU ${s.gpuPct}%"
            else -> "GPU n/a"
        }

        val parts = ArrayList<String>(3)
        s.tempC?.let { parts += String.format(Locale.US, "%.1f\u00B0C", it) }
        parts += String.format(Locale.US, "RAM %.1fG free", s.ramFreeMb / 1024f)
        if (s.jankPct > 0 && s.fpsSource == "VS") parts += "jank ${s.jankPct}%"
        tvSys.text = parts.joinToString(" \u00B7 ")
    }

    // ------------------------------------------------------------------ notification

    private fun createChannel() {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID, getString(R.string.notif_channel), NotificationManager.IMPORTANCE_LOW
            )
        )
    }

    private fun buildNotification(): Notification {
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE
        )
        val stop = PendingIntent.getService(
            this, 1,
            Intent(this, OverlayService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE
        )
        val icon = Icon.createWithResource(this, R.drawable.ic_monitor)
        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_monitor)
            .setContentTitle(getString(R.string.notif_title))
            .setContentText(getString(R.string.notif_text))
            .setContentIntent(open)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(icon, getString(R.string.stop), stop).build())
            .build()
    }

    private val COLOR_OK = Color.parseColor("#4ADE80")
    private val COLOR_WARN = Color.parseColor("#FBBF24")
    private val COLOR_BAD = Color.parseColor("#F87171")
    private val BARS = "\u2581\u2582\u2583\u2584\u2585\u2586\u2587\u2588"
}
__FPSMON_EOF__
mkdir -p 'app/src/main/java/com/fpsmonitor/app'
cat > 'app/src/main/java/com/fpsmonitor/app/Prefs.kt' <<'__FPSMON_EOF__'
package com.fpsmonitor.app

import android.content.Context
import android.content.SharedPreferences

/** Privilege mode. AUTO tries Shizuku -> Root -> ADB(DUMP) -> Normal. */
enum class Mode { AUTO, SHIZUKU, ROOT, NORMAL }

class Prefs(ctx: Context) {
    val sp: SharedPreferences =
        ctx.applicationContext.getSharedPreferences("fpsmon", Context.MODE_PRIVATE)

    /** Sampling interval in ms (250..1000). */
    var intervalMs: Int
        get() = sp.getInt(KEY_INTERVAL, 500).coerceIn(250, 1000)
        set(v) = sp.edit().putInt(KEY_INTERVAL, v.coerceIn(250, 1000)).apply()

    /** Pill opacity in percent (30..100). */
    var opacity: Int
        get() = sp.getInt(KEY_OPACITY, 85).coerceIn(30, 100)
        set(v) = sp.edit().putInt(KEY_OPACITY, v.coerceIn(30, 100)).apply()

    var mode: Mode
        get() = runCatching { Mode.valueOf(sp.getString(KEY_MODE, null) ?: "AUTO") }
            .getOrDefault(Mode.AUTO)
        set(v) = sp.edit().putString(KEY_MODE, v.name).apply()

    var collapsed: Boolean
        get() = sp.getBoolean(KEY_COLLAPSED, false)
        set(v) = sp.edit().putBoolean(KEY_COLLAPSED, v).apply()

    var status: String
        get() = sp.getString(KEY_STATUS, "") ?: ""
        set(v) = sp.edit().putString(KEY_STATUS, v).apply()

    val posX: Int get() = sp.getInt(KEY_X, DEF_X)
    val posY: Int get() = sp.getInt(KEY_Y, DEF_Y)

    fun setPosition(x: Int, y: Int) = sp.edit().putInt(KEY_X, x).putInt(KEY_Y, y).apply()
    fun resetPosition() = setPosition(DEF_X, DEF_Y)

    companion object {
        const val KEY_INTERVAL = "interval"
        const val KEY_OPACITY = "opacity"
        const val KEY_MODE = "mode"
        const val KEY_COLLAPSED = "collapsed"
        const val KEY_STATUS = "status"
        const val KEY_X = "x"
        const val KEY_Y = "y"
        const val DEF_X = 24
        const val DEF_Y = 120
    }
}
__FPSMON_EOF__
mkdir -p 'app/src/main/java/com/fpsmonitor/app'
cat > 'app/src/main/java/com/fpsmonitor/app/Shell.kt' <<'__FPSMON_EOF__'
package com.fpsmonitor.app

import android.content.ComponentName
import android.content.Context
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.IBinder
import rikka.shizuku.Shizuku
import java.io.BufferedReader
import java.io.BufferedWriter
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** A way of running shell commands with more privilege than a normal app. */
interface ShellBackend {
    val ready: Boolean

    /** Blocking. Returns combined output, or null on failure. Never call on the main thread. */
    fun exec(cmd: String): String?

    fun close()
}

/**
 * Long-lived interactive shell.
 *  - bin = "su": Root.
 *  - bin = "sh": commands run as this app's uid; works for dumpsys only if
 *    `adb shell pm grant com.fpsmonitor.app android.permission.DUMP` was run.
 */
class PersistentShell(private val bin: String) : ShellBackend {
    @Volatile private var proc: Process? = null
    @Volatile private var closed = false
    private var writer: BufferedWriter? = null
    private var reader: BufferedReader? = null

    override val ready: Boolean get() = !closed

    @Synchronized
    override fun exec(cmd: String): String? {
        if (closed) return null
        return try {
            if (proc?.isAlive != true) {
                val p = ProcessBuilder(bin).redirectErrorStream(true).start()
                proc = p
                writer = p.outputStream.bufferedWriter()
                reader = p.inputStream.bufferedReader()
            }
            val w = writer!!
            val r = reader!!
            w.write(cmd)
            w.write("\necho $END\n")
            w.flush()
            val sb = StringBuilder()
            while (true) {
                val line = r.readLine() ?: throw IOException("shell closed")
                if (line == END) break
                sb.append(line).append('\n')
            }
            sb.toString()
        } catch (e: Exception) {
            proc?.destroy()
            proc = null
            null
        }
    }

    override fun close() {
        closed = true
        proc?.destroy() // unblocks a pending readLine()
        proc = null
    }

    private companion object {
        const val END = "__FPSMON_END__"
    }
}

/** shell-uid access through a Shizuku UserService (needs Shizuku running + permission granted). */
class ShizukuShell(ctx: Context) : ShellBackend {

    @Volatile private var svc: IShellService? = null
    @Volatile private var latch = CountDownLatch(1)

    private val args = Shizuku.UserServiceArgs(
        ComponentName(ctx.packageName, ShellService::class.java.name)
    ).daemon(false).processNameSuffix("shell").version(1)

    private val conn = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
            if (binder != null && binder.pingBinder()) {
                svc = IShellService.Stub.asInterface(binder)
                latch.countDown()
            }
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            svc = null
        }
    }

    override val ready: Boolean get() = svc?.asBinder()?.pingBinder() == true

    /** Binds the user service and waits for it. Returns null on success, else an error message. */
    fun connect(timeoutMs: Long = 4000): String? = try {
        when {
            !Shizuku.pingBinder() -> "Shizuku not running"
            Shizuku.checkSelfPermission() != PackageManager.PERMISSION_GRANTED ->
                "Shizuku permission not granted"
            else -> {
                latch = CountDownLatch(1)
                Shizuku.bindUserService(args, conn)
                if (latch.await(timeoutMs, TimeUnit.MILLISECONDS)) null
                else "Shizuku service did not start"
            }
        }
    } catch (t: Throwable) {
        "Shizuku unavailable (${t.javaClass.simpleName})"
    }

    override fun exec(cmd: String): String? = try {
        svc?.exec(cmd)
    } catch (e: Exception) {
        null
    }

    override fun close() {
        try {
            Shizuku.unbindUserService(args, conn, true)
        } catch (_: Throwable) {
        }
        svc = null
    }
}
__FPSMON_EOF__
mkdir -p 'app/src/main/java/com/fpsmonitor/app'
cat > 'app/src/main/java/com/fpsmonitor/app/ShellService.kt' <<'__FPSMON_EOF__'
package com.fpsmonitor.app

import kotlin.system.exitProcess

/**
 * Runs inside the Shizuku server process (shell uid 2000) via Shizuku UserService.
 * Executes a shell command and returns combined stdout/stderr.
 */
class ShellService : IShellService.Stub() {

    override fun destroy() {
        exitProcess(0)
    }

    override fun exec(command: String?): String {
        if (command.isNullOrBlank()) return ""
        return try {
            val p = ProcessBuilder("sh", "-c", command).redirectErrorStream(true).start()
            val out = p.inputStream.bufferedReader().readText()
            p.waitFor()
            out
        } catch (t: Throwable) {
            ""
        }
    }
}
__FPSMON_EOF__
mkdir -p 'app/src/main/java/com/fpsmonitor/app'
cat > 'app/src/main/java/com/fpsmonitor/app/Telemetry.kt' <<'__FPSMON_EOF__'
package com.fpsmonitor.app

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.display.DisplayManager
import android.os.BatteryManager
import android.os.SystemClock
import android.view.Choreographer
import android.view.Display
import java.io.File
import java.util.concurrent.atomic.AtomicLong

/** One telemetry reading, ready to render. */
data class Snapshot(
    val fps: Float,
    /** "SF" = SurfaceFlinger (real game FPS), "VS" = Choreographer / VSYNC pacing. */
    val fpsSource: String,
    val refreshHz: Float,
    val jankPct: Int,
    val cpuOk: Boolean,
    val cpuMaxMHz: Int,
    val cpuAvgPct: Int,
    /** true = /proc/stat load, false = clock % of cpuinfo_max_freq. */
    val cpuTrueLoad: Boolean,
    val cpuBars: List<Int>,
    val gpuMHz: Int?,
    val gpuPct: Int?,
    val tempC: Float?,
    val ramFreeMb: Long,
    val ramTotalMb: Long
)

object Sysfs {
    const val CORES = 8
    const val PROC_STAT = "/proc/stat"

    fun cpuCur(i: Int) = "/sys/devices/system/cpu/cpu$i/cpufreq/scaling_cur_freq"
    fun cpuMax(i: Int) = "/sys/devices/system/cpu/cpu$i/cpufreq/cpuinfo_max_freq"

    /** Static GPU clock candidates (Adreno/kgsl and a few vendor nodes). Value: Hz, kHz or MHz. */
    val GPU_FREQ = listOf(
        "/sys/class/kgsl/kgsl-3d0/gpuclk",
        "/sys/class/kgsl/kgsl-3d0/devfreq/cur_freq",
        "/sys/kernel/gpu/gpu_clock"
    )

    /** GPU load candidates (percent), Adreno / Mali / MediaTek GED. Best effort, varies by kernel. */
    val GPU_LOAD = listOf(
        "/sys/class/kgsl/kgsl-3d0/gpu_busy_percentage",
        "/sys/class/kgsl/kgsl-3d0/gpubusy",
        "/sys/kernel/gpu/gpu_busy",
        "/sys/class/misc/mali0/device/utilization",
        "/proc/mali/utilization",
        "/sys/kernel/ged/hal/gpu_utilization",
        "/sys/module/ged/parameters/gpu_loading"
    )

    /** Directories scanned for devfreq GPU nodes (Mali on MediaTek/Exynos, kgsl devfreq). */
    val DEVFREQ_ROOTS = listOf("/sys/class/devfreq", "/sys/class/misc/mali0/device/devfreq")
}

/** Counts Choreographer frames on the main thread; jank = frame gap > 1.5 x refresh period. */
class FrameMeter : Choreographer.FrameCallback {
    private val choreographer = Choreographer.getInstance() // construct on a Looper thread
    val frames = AtomicLong()
    val janks = AtomicLong()

    @Volatile var refreshNs: Long = 16_666_667L
    private var last = 0L
    private var running = false

    fun start() {
        running = true
        last = 0L
        choreographer.postFrameCallback(this)
    }

    fun stop() {
        running = false
        choreographer.removeFrameCallback(this)
    }

    override fun doFrame(frameTimeNanos: Long) {
        if (last != 0L) {
            frames.incrementAndGet()
            if (frameTimeNanos - last > refreshNs * 3 / 2) janks.incrementAndGet()
        }
        last = frameTimeNanos
        if (running) choreographer.postFrameCallback(this)
    }
}

/**
 * Reads files directly (works for whatever SELinux allows an app to read) and falls back
 * to the privileged shell for anything that is denied or missing.
 */
class SysfsReader(private val backend: () -> ShellBackend?) {

    fun read(paths: List<String>): Map<String, String> {
        val res = HashMap<String, String>()
        val missing = ArrayList<String>()
        for (p in paths) {
            val v = try {
                File(p).readText().trim()
            } catch (e: Exception) { // SecurityException, FileNotFound, EACCES ...
                null
            }
            if (!v.isNullOrEmpty()) res[p] = v else missing += p
        }
        val b = backend()
        if (missing.isNotEmpty() && b != null && b.ready) {
            val script = missing.joinToString("\n") { "echo '@@$it'; cat '$it' 2>/dev/null" }
            val out = b.exec(script)
            if (out != null) parseBatch(out, res)
        }
        return res
    }

    private fun parseBatch(out: String, into: MutableMap<String, String>) {
        var key: String? = null
        val buf = StringBuilder()
        fun flush() {
            val k = key
            if (k != null) {
                val v = buf.toString().trim()
                if (v.isNotEmpty()) into[k] = v
            }
            buf.setLength(0)
        }
        for (line in out.lineSequence()) {
            if (line.startsWith("@@")) {
                flush()
                key = line.substring(2)
            } else {
                buf.append(line).append('\n')
            }
        }
        flush()
    }
}

/**
 * Real rendered FPS of the foreground app/game from SurfaceFlinger:
 *   dumpsys window                       -> foreground package
 *   dumpsys SurfaceFlinger --list        -> its layer
 *   dumpsys SurfaceFlinger --latency L   -> per-frame present timestamps
 * Needs a privileged backend (Shizuku, Root, or ADB-granted DUMP).
 */
class SfFpsProvider(private val backend: () -> ShellBackend?) {

    @Volatile var foregroundPkg: String? = null
        private set
    @Volatile var lastError: String? = null
        private set
    @Volatile private var candidates: List<String> = emptyList()
    private var idx = 0
    private var lastResolveAt = 0L
    private var lastPresentNs = 0L

    val currentLayer: String? get() = candidates.getOrNull(idx)
    val candidateCount: Int get() = candidates.size

    fun reset() {
        candidates = emptyList()
        idx = 0
        lastResolveAt = 0L
        lastPresentNs = 0L
        lastError = null
        foregroundPkg = null
    }

    /** Returns the current game FPS, or null when SurfaceFlinger data is unavailable. */
    fun sample(selfPkg: String): Float? {
        val b = backend()?.takeIf { it.ready } ?: return null
        val now = SystemClock.elapsedRealtime()
        if (now - lastResolveAt > RESOLVE_EVERY_MS) resolve(b, selfPkg, now)

        val layer = candidates.getOrNull(idx) ?: return null
        val out = b.exec("dumpsys SurfaceFlinger --latency '${layer.replace("'", "'\\''")}'")
        if (out == null) {
            lastError = "shell exec failed"
            return null
        }
        val ts = parseLatency(out)
        if (ts.isEmpty()) {
            lastError = "empty --latency output"
            if (candidates.size > 1) idx = (idx + 1) % candidates.size
            lastPresentNs = 0L
            return null
        }
        lastError = null

        val tMax = ts.last()
        val fps: Float
        if (lastPresentNs == 0L || tMax < lastPresentNs) {
            val win = ts.filter { it >= tMax - 1_000_000_000L }
            fps = if (win.size > 1) (win.size - 1) * 1e9f / (tMax - win.first()).toFloat() else 0f
        } else {
            val newCount = ts.count { it > lastPresentNs }
            fps = if (newCount == 0) 0f else newCount * 1e9f / (tMax - lastPresentNs).toFloat()
        }
        lastPresentNs = tMax

        // Nothing presented for >1.5 s means the surface is static / paused.
        return if (System.nanoTime() - tMax > 1_500_000_000L) 0f else fps
    }

    private fun resolve(b: ShellBackend, selfPkg: String, now: Long) {
        lastResolveAt = now
        val out = b.exec(
            "dumpsys window 2>/dev/null | grep -E -m2 'mCurrentFocus|mFocusedApp'; " +
                "echo '@@LAYERS'; dumpsys SurfaceFlinger --list 2>/dev/null"
        )
        if (out == null) {
            lastError = "shell exec failed"
            return
        }
        val focus = out.substringBefore("@@LAYERS")
        val layers = out.substringAfter("@@LAYERS", "").lines().map { it.trim() }
            .filter { it.isNotEmpty() }

        FOCUS_RE.find(focus)?.let { foregroundPkg = it.groupValues[1] }
        val pkg = foregroundPkg
        if (pkg == null) {
            lastError = "foreground package unknown"
            return
        }
        if (pkg == selfPkg) {
            candidates = emptyList()
            lastError = "foreground is this app"
            return
        }

        val prev = candidates.getOrNull(idx)
        val found = layers
            .filter { l -> l.contains(pkg) && SKIP_PREFIXES.none { l.startsWith(it) } }
            .sortedBy { rank(it) }
        candidates = found
        if (found.isEmpty()) {
            lastError = "no SurfaceFlinger layer for $pkg"
            return
        }
        val keep = found.indexOf(prev)
        idx = if (keep >= 0) keep else 0
        if (found[idx] != prev) lastPresentNs = 0L
    }

    private fun rank(l: String): Int = when {
        l.startsWith("SurfaceView") && l.contains("BLAST") -> 0
        l.startsWith("SurfaceView") -> 1
        l.contains("/") -> 2
        else -> 3
    }

    /** Column 2 of each row is the actual present time (ns). Row 1 is the refresh period. */
    private fun parseLatency(out: String): List<Long> {
        val res = ArrayList<Long>(128)
        for (line in out.lineSequence().drop(1)) {
            val p = line.trim().split(WS)
            if (p.size < 3) continue
            val t = p[1].toLongOrNull() ?: continue
            if (t <= 0L || t == Long.MAX_VALUE) continue
            res += t
        }
        res.sort()
        return res
    }

    private companion object {
        const val RESOLVE_EVERY_MS = 2000L
        val WS = Regex("\\s+")
        val FOCUS_RE = Regex("""\s([A-Za-z][\w.]*)/[\w.${'$'}]+""")
        val SKIP_PREFIXES = listOf(
            "Background for", "Bounds for", "ActivityRecord", "WindowToken", "Task=", "Stack"
        )
    }
}

/** Collects every metric into a [Snapshot]. Call from a single background thread. */
class TelemetrySampler(private val ctx: Context, private val frames: FrameMeter) {

    @Volatile private var backend: ShellBackend? = null
    @Volatile private var backendLabel = "none"
    private val reader = SysfsReader { backend }
    private val sf = SfFpsProvider { backend }

    private val maxKHz = IntArray(Sysfs.CORES)
    private val prevTotal = LongArray(Sysfs.CORES)
    private val prevIdle = LongArray(Sysfs.CORES)

    private var gpuResolved = false
    private var gpuFreqPaths: List<String> = emptyList()
    @Volatile private var gpuFreqLocked: String? = null
    @Volatile private var gpuLoadLocked: String? = null
    @Volatile private var readableCpu = 0
    @Volatile private var statOk = false

    private var lastNs = 0L
    private var lastFrames = 0L
    private var lastJanks = 0L

    private val activityManager = ctx.getSystemService(ActivityManager::class.java)
    private val displayManager = ctx.getSystemService(DisplayManager::class.java)

    fun setBackend(b: ShellBackend?, label: String) {
        backend = b
        backendLabel = label
        sf.reset()
        gpuResolved = false
        gpuFreqLocked = null
        gpuLoadLocked = null
        prevTotal.fill(0L)
        prevIdle.fill(0L)
    }

    fun sample(): Snapshot {
        // ---- Display / VSYNC (Normal-mode FPS) ----
        val hz = displayManager.getDisplay(Display.DEFAULT_DISPLAY)?.refreshRate ?: 60f
        frames.refreshNs = (1_000_000_000.0 / hz).toLong()
        val nowNs = System.nanoTime()
        val f = frames.frames.get()
        val j = frames.janks.get()
        var vsyncFps = 0f
        var jankPct = 0
        if (lastNs != 0L) {
            val dt = (nowNs - lastNs) / 1e9f
            val df = f - lastFrames
            if (dt > 0f) vsyncFps = df / dt
            if (df > 0) jankPct = ((j - lastJanks) * 100 / df).toInt().coerceIn(0, 100)
        }
        lastNs = nowNs
        lastFrames = f
        lastJanks = j

        // ---- Real game FPS (privileged backends only) ----
        val sfFps = try {
            sf.sample(ctx.packageName)
        } catch (t: Throwable) {
            null
        }

        // ---- sysfs: CPU + GPU + /proc/stat in one pass ----
        if (!gpuResolved) {
            gpuFreqPaths = resolveGpuFreqPaths()
            gpuResolved = true
        }
        val paths = ArrayList<String>()
        for (i in 0 until Sysfs.CORES) {
            paths += Sysfs.cpuCur(i)
            if (maxKHz[i] == 0) paths += Sysfs.cpuMax(i)
        }
        paths += gpuFreqLocked?.let { listOf(it) } ?: gpuFreqPaths
        paths += gpuLoadLocked?.let { listOf(it) } ?: Sysfs.GPU_LOAD
        paths += Sysfs.PROC_STAT
        val m = reader.read(paths)

        // ---- CPU ----
        val freqs = IntArray(Sysfs.CORES) { i -> m[Sysfs.cpuCur(i)]?.toIntOrNull() ?: 0 }
        for (i in 0 until Sysfs.CORES) {
            m[Sysfs.cpuMax(i)]?.toIntOrNull()?.let { if (it > 0) maxKHz[i] = it }
        }
        readableCpu = freqs.count { it > 0 }
        val clockPct = IntArray(Sysfs.CORES) { i ->
            if (maxKHz[i] > 0 && freqs[i] > 0) (freqs[i] * 100L / maxKHz[i]).toInt().coerceIn(0, 100)
            else 0
        }
        val load = IntArray(Sysfs.CORES)
        var loadCores = 0
        m[Sysfs.PROC_STAT]?.let { stat ->
            for (line in stat.lineSequence()) {
                if (line.length < 4 || !line.startsWith("cpu") || !line[3].isDigit()) continue
                val parts = line.trim().split(Regex("\\s+"))
                val idx = parts[0].substring(3).toIntOrNull() ?: continue
                if (idx !in 0 until Sysfs.CORES) continue
                val n = parts.drop(1).mapNotNull { it.toLongOrNull() }
                if (n.size < 5) continue
                val idle = n[3] + n[4]
                val total = n.take(8).sum()
                val dTotal = total - prevTotal[idx]
                val dIdle = idle - prevIdle[idx]
                if (prevTotal[idx] != 0L && dTotal > 0) {
                    load[idx] = ((dTotal - dIdle) * 100 / dTotal).toInt().coerceIn(0, 100)
                    loadCores++
                }
                prevTotal[idx] = total
                prevIdle[idx] = idle
            }
        }
        statOk = loadCores > 0
        val perCore = if (statOk) load else clockPct
        val active = if (statOk) loadCores else freqs.count { it > 0 }
        val avgPct = if (active > 0) perCore.sum() / active else 0
        val maxMHz = (freqs.maxOrNull() ?: 0) / 1000

        // ---- GPU ----
        var gpuMHz: Int? = null
        for (p in gpuFreqLocked?.let { listOf(it) } ?: gpuFreqPaths) {
            val v = m[p]?.let { parseFreqMhz(it) }
            if (v != null) {
                gpuMHz = v
                gpuFreqLocked = p
                break
            }
        }
        var gpuPct: Int? = null
        for (p in gpuLoadLocked?.let { listOf(it) } ?: Sysfs.GPU_LOAD) {
            val v = m[p]?.let { parseLoad(p, it) }
            if (v != null) {
                gpuPct = v
                gpuLoadLocked = p
                break
            }
        }

        // ---- Temperature (battery sensor) ----
        val bat = ctx.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val rawT = bat?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE) ?: Int.MIN_VALUE
        val tempC = if (rawT == Int.MIN_VALUE) null else rawT / 10f

        // ---- RAM ----
        val mi = ActivityManager.MemoryInfo()
        activityManager.getMemoryInfo(mi)

        return Snapshot(
            fps = sfFps ?: vsyncFps,
            fpsSource = if (sfFps != null) "SF" else "VS",
            refreshHz = hz,
            jankPct = jankPct,
            cpuOk = readableCpu > 0 || statOk,
            cpuMaxMHz = maxMHz,
            cpuAvgPct = avgPct,
            cpuTrueLoad = statOk,
            cpuBars = perCore.toList(),
            gpuMHz = gpuMHz,
            gpuPct = gpuPct,
            tempC = tempC,
            ramFreeMb = mi.availMem / (1024 * 1024),
            ramTotalMb = mi.totalMem / (1024 * 1024)
        )
    }

    /** Human-readable state for the Diagnostics dialog. */
    fun diagnostics(): String = buildString {
        appendLine("Backend: $backendLabel")
        appendLine("Foreground: ${sf.foregroundPkg ?: "unknown"}")
        appendLine("SF layer: ${sf.currentLayer ?: "none"} (${sf.candidateCount} candidates)")
        appendLine("SF last error: ${sf.lastError ?: "none"}")
        appendLine("CPU freq nodes readable: $readableCpu/${Sysfs.CORES}")
        appendLine("/proc/stat load: ${if (statOk) "yes" else "no (using clock %)"}")
        appendLine("GPU freq node: ${gpuFreqLocked ?: "not found"}")
        appendLine("GPU load node: ${gpuLoadLocked ?: "not found"}")
        append("GPU devfreq nodes tried: ${gpuFreqPaths.size}")
    }

    private fun resolveGpuFreqPaths(): List<String> {
        val found = ArrayList<String>()
        val needShell = ArrayList<String>()
        for (root in Sysfs.DEVFREQ_ROOTS) {
            val names = try {
                File(root).list()?.toList()
            } catch (e: Exception) {
                null
            }
            if (names == null) needShell += root
            else names.filter { acceptDevfreq(root, it) }.forEach { found += "$root/$it/cur_freq" }
        }
        val b = backend
        if (needShell.isNotEmpty() && b != null && b.ready) {
            val out = b.exec(needShell.joinToString("\n") { "echo '@@$it'; ls -1 '$it' 2>/dev/null" })
            if (out != null) {
                var cur: String? = null
                for (l in out.lineSequence()) {
                    val name = l.trim()
                    if (l.startsWith("@@")) {
                        cur = l.substring(2)
                    } else if (name.isNotEmpty() && cur != null && acceptDevfreq(cur, name)) {
                        found += "$cur/$name/cur_freq"
                    }
                }
            }
        }
        return found + Sysfs.GPU_FREQ
    }

    private fun acceptDevfreq(root: String, name: String): Boolean =
        if (root == "/sys/class/devfreq") {
            name.contains("mali", true) || name.contains("gpu", true) || name.contains("kgsl", true)
        } else true

    /** Accepts Hz, kHz or MHz. */
    private fun parseFreqMhz(raw: String): Int? {
        val n = raw.trim().split(Regex("\\s+")).firstOrNull()?.toLongOrNull() ?: return null
        return when {
            n >= 1_000_000L -> (n / 1_000_000L).toInt()
            n >= 1_000L -> (n / 1_000L).toInt()
            else -> n.toInt()
        }
    }

    private fun parseLoad(path: String, raw: String): Int? {
        if (path.endsWith("gpubusy")) {
            val n = NUM.findAll(raw).map { it.value.toLong() }.toList()
            return if (n.size >= 2 && n[1] > 0) (n[0] * 100 / n[1]).toInt().coerceIn(0, 100) else null
        }
        val v = NUM.find(raw)?.value?.toIntOrNull() ?: return null
        return if (v in 0..100) v else null
    }

    private companion object {
        /** Numbers that are not part of an identifier such as "cljs0". */
        val NUM = Regex("(?<![\\w/.])\\d+")
    }
}
__FPSMON_EOF__
mkdir -p 'app/src/main/java/com/fpsmonitor/app'
cat > 'app/src/main/java/com/fpsmonitor/app/ToggleActivity.kt' <<'__FPSMON_EOF__'
package com.fpsmonitor.app

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.provider.Settings

/**
 * Invisible one-tap entry point. Pin "FPS Toggle" in the HiOS Smart Panel: tapping it shows or
 * hides the floating monitor without bringing any UI over the game.
 */
class ToggleActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            when {
                OverlayService.isRunning -> OverlayService.stop(this)
                !Settings.canDrawOverlays(this) -> openSettings()
                else -> OverlayService.start(this)
            }
        } catch (e: Exception) {
            openSettings()
        }
        finish() // Theme.NoDisplay requires finishing before onResume
    }

    private fun openSettings() {
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
__FPSMON_EOF__
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/card_bg.xml' <<'__FPSMON_EOF__'
<?xml version="1.0" encoding="utf-8"?>
<shape xmlns:android="http://schemas.android.com/apk/res/android"
    android:shape="rectangle">
    <solid android:color="@color/surface" />
    <corners android:radius="16dp" />
</shape>
__FPSMON_EOF__
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_launcher_foreground.xml' <<'__FPSMON_EOF__'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path
        android:fillColor="#FF4ADE80"
        android:pathData="M34,72h10V50H34V72zM49,72h10V36H49V72zM64,72h10V56H64V72z" />
</vector>
__FPSMON_EOF__
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/ic_monitor.xml' <<'__FPSMON_EOF__'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#FFFFFFFF"
        android:pathData="M4,20h3v-8H4V20zM10.5,20h3V4h-3V20zM17,20h3v-12h-3V20z" />
</vector>
__FPSMON_EOF__
mkdir -p 'app/src/main/res/drawable'
cat > 'app/src/main/res/drawable/pill_bg.xml' <<'__FPSMON_EOF__'
<?xml version="1.0" encoding="utf-8"?>
<shape xmlns:android="http://schemas.android.com/apk/res/android"
    android:shape="rectangle">
    <solid android:color="@color/pill_bg" />
    <corners android:radius="18dp" />
    <stroke
        android:width="1dp"
        android:color="@color/pill_stroke" />
</shape>
__FPSMON_EOF__
mkdir -p 'app/src/main/res/layout'
cat > 'app/src/main/res/layout/activity_main.xml' <<'__FPSMON_EOF__'
<?xml version="1.0" encoding="utf-8"?>
<ScrollView xmlns:android="http://schemas.android.com/apk/res/android"
    android:layout_width="match_parent"
    android:layout_height="match_parent"
    android:background="@color/bg"
    android:fillViewport="true">

    <LinearLayout
        android:layout_width="match_parent"
        android:layout_height="wrap_content"
        android:orientation="vertical"
        android:padding="20dp">

        <TextView
            android:layout_width="wrap_content"
            android:layout_height="wrap_content"
            android:text="@string/app_name"
            android:textColor="@color/text"
            android:textSize="26sp"
            android:textStyle="bold" />

        <TextView
            android:layout_width="wrap_content"
            android:layout_height="wrap_content"
            android:text="@string/subtitle"
            android:textColor="@color/text_dim"
            android:textSize="14sp" />

        <!-- Overlay permission -->
        <LinearLayout
            android:id="@+id/cardPermission"
            style="@style/CardBox"
            android:visibility="gone">

            <TextView
                style="@style/CardText"
                android:layout_marginTop="0dp"
                android:text="@string/permission_text" />

            <Button
                android:id="@+id/btnGrantOverlay"
                style="@style/TextButton"
                android:layout_width="wrap_content"
                android:layout_height="wrap_content"
                android:text="@string/grant_overlay" />
        </LinearLayout>

        <!-- Start / stop -->
        <LinearLayout style="@style/CardBox">

            <androidx.appcompat.widget.SwitchCompat
                android:id="@+id/swOverlay"
                android:layout_width="match_parent"
                android:layout_height="wrap_content"
                android:minHeight="48dp"
                android:text="@string/overlay_switch"
                android:textColor="@color/text"
                android:textSize="17sp" />

            <TextView
                android:id="@+id/tvStatus"
                style="@style/CardText"
                android:text="@string/status_off" />
        </LinearLayout>

        <!-- Privilege mode -->
        <LinearLayout style="@style/CardBox">

            <TextView
                style="@style/CardTitle"
                android:text="@string/mode_title" />

            <RadioGroup
                android:id="@+id/rgMode"
                android:layout_width="match_parent"
                android:layout_height="wrap_content"
                android:layout_marginTop="4dp"
                android:orientation="vertical">

                <RadioButton
                    android:id="@+id/rbAuto"
                    android:layout_width="match_parent"
                    android:layout_height="wrap_content"
                    android:minHeight="44dp"
                    android:text="@string/mode_auto"
                    android:textColor="@color/text" />

                <RadioButton
                    android:id="@+id/rbShizuku"
                    android:layout_width="match_parent"
                    android:layout_height="wrap_content"
                    android:minHeight="44dp"
                    android:text="@string/mode_shizuku"
                    android:textColor="@color/text" />

                <RadioButton
                    android:id="@+id/rbRoot"
                    android:layout_width="match_parent"
                    android:layout_height="wrap_content"
                    android:minHeight="44dp"
                    android:text="@string/mode_root"
                    android:textColor="@color/text" />

                <RadioButton
                    android:id="@+id/rbNormal"
                    android:layout_width="match_parent"
                    android:layout_height="wrap_content"
                    android:minHeight="44dp"
                    android:text="@string/mode_normal"
                    android:textColor="@color/text" />
            </RadioGroup>

            <TextView
                android:id="@+id/tvModeHint"
                style="@style/CardText"
                android:textIsSelectable="true" />

            <TextView
                android:id="@+id/tvShizuku"
                style="@style/CardText"
                android:textColor="@color/accent" />

            <LinearLayout
                android:layout_width="match_parent"
                android:layout_height="wrap_content"
                android:layout_marginTop="4dp"
                android:orientation="horizontal">

                <Button
                    android:id="@+id/btnShizuku"
                    style="@style/TextButton"
                    android:layout_width="0dp"
                    android:layout_height="wrap_content"
                    android:layout_weight="1"
                    android:text="@string/btn_shizuku" />

                <Button
                    android:id="@+id/btnRecheck"
                    style="@style/TextButton"
                    android:layout_width="0dp"
                    android:layout_height="wrap_content"
                    android:layout_weight="1"
                    android:text="@string/btn_recheck" />

                <Button
                    android:id="@+id/btnDiag"
                    style="@style/TextButton"
                    android:layout_width="0dp"
                    android:layout_height="wrap_content"
                    android:layout_weight="1"
                    android:text="@string/btn_diag" />
            </LinearLayout>
        </LinearLayout>

        <!-- Appearance -->
        <LinearLayout style="@style/CardBox">

            <TextView
                android:id="@+id/tvIntervalLabel"
                style="@style/CardTitle" />

            <SeekBar
                android:id="@+id/sbInterval"
                android:layout_width="match_parent"
                android:layout_height="wrap_content"
                android:layout_marginTop="8dp"
                android:max="15" />

            <TextView
                android:id="@+id/tvOpacityLabel"
                style="@style/CardTitle"
                android:layout_marginTop="16dp" />

            <SeekBar
                android:id="@+id/sbOpacity"
                android:layout_width="match_parent"
                android:layout_height="wrap_content"
                android:layout_marginTop="8dp"
                android:max="70" />

            <Button
                android:id="@+id/btnResetPos"
                style="@style/TextButton"
                android:layout_width="wrap_content"
                android:layout_height="wrap_content"
                android:layout_marginTop="8dp"
                android:text="@string/reset_pos" />
        </LinearLayout>

        <!-- Smart Panel tip -->
        <LinearLayout style="@style/CardBox">

            <TextView
                style="@style/CardTitle"
                android:text="@string/tip_title" />

            <TextView
                style="@style/CardText"
                android:text="@string/tip_body" />
        </LinearLayout>
    </LinearLayout>
</ScrollView>
__FPSMON_EOF__
mkdir -p 'app/src/main/res/layout'
cat > 'app/src/main/res/layout/overlay_pill.xml' <<'__FPSMON_EOF__'
<?xml version="1.0" encoding="utf-8"?>
<LinearLayout xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:tools="http://schemas.android.com/tools"
    android:id="@+id/pill"
    android:layout_width="wrap_content"
    android:layout_height="wrap_content"
    android:background="@drawable/pill_bg"
    android:gravity="center_vertical"
    android:orientation="horizontal"
    android:paddingStart="12dp"
    android:paddingTop="6dp"
    android:paddingEnd="4dp"
    android:paddingBottom="6dp"
    tools:ignore="HardcodedText">

    <LinearLayout
        android:layout_width="wrap_content"
        android:layout_height="wrap_content"
        android:orientation="vertical">

        <TextView
            android:id="@+id/tvFps"
            android:layout_width="wrap_content"
            android:layout_height="wrap_content"
            android:fontFamily="monospace"
            android:includeFontPadding="false"
            android:singleLine="true"
            android:text="FPS --"
            android:textColor="@color/ok"
            android:textSize="13sp"
            android:textStyle="bold" />

        <LinearLayout
            android:id="@+id/details"
            android:layout_width="wrap_content"
            android:layout_height="wrap_content"
            android:orientation="vertical">

            <TextView
                android:id="@+id/tvCpu"
                style="@style/PillLine"
                android:text="CPU --" />

            <TextView
                android:id="@+id/tvGpu"
                style="@style/PillLine"
                android:text="GPU --" />

            <TextView
                android:id="@+id/tvSys"
                style="@style/PillLine"
                android:text="--" />
        </LinearLayout>
    </LinearLayout>

    <LinearLayout
        android:layout_width="wrap_content"
        android:layout_height="wrap_content"
        android:layout_marginStart="6dp"
        android:orientation="vertical">

        <TextView
            android:id="@+id/btnCollapse"
            style="@style/PillButton"
            android:contentDescription="Collapse"
            android:text="&#8211;" />

        <TextView
            android:id="@+id/btnClose"
            style="@style/PillButton"
            android:contentDescription="Close"
            android:text="&#215;" />
    </LinearLayout>
</LinearLayout>
__FPSMON_EOF__
mkdir -p 'app/src/main/res/mipmap-anydpi'
cat > 'app/src/main/res/mipmap-anydpi/ic_launcher.xml' <<'__FPSMON_EOF__'
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_foreground" />
    <monochrome android:drawable="@drawable/ic_launcher_foreground" />
</adaptive-icon>
__FPSMON_EOF__
mkdir -p 'app/src/main/res/values'
cat > 'app/src/main/res/values/colors.xml' <<'__FPSMON_EOF__'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="bg">#FF0B0F14</color>
    <color name="surface">#FF151B23</color>
    <color name="accent">#FF4ADE80</color>
    <color name="text">#FFE6EAF0</color>
    <color name="text_dim">#FF8B96A5</color>
    <color name="ok">#FF4ADE80</color>
    <color name="pill_bg">#B3101418</color>
    <color name="pill_stroke">#33FFFFFF</color>
    <color name="ic_launcher_background">#FF0F172A</color>
</resources>
__FPSMON_EOF__
mkdir -p 'app/src/main/res/values'
cat > 'app/src/main/res/values/strings.xml' <<'__FPSMON_EOF__'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="app_name">FPS Monitor</string>
    <string name="toggle_label">FPS Toggle</string>
    <string name="tile_label">FPS Monitor</string>
    <string name="tile_on">On</string>
    <string name="tile_off">Off</string>

    <string name="notif_channel">Floating monitor</string>
    <string name="notif_title">FPS Monitor is running</string>
    <string name="notif_text">Tap to open settings.</string>
    <string name="stop">Stop</string>

    <string name="subtitle">Floating FPS \u00B7 CPU \u00B7 GPU monitor</string>
    <string name="permission_text">Allow \u201CDisplay over other apps\u201D so the monitor can float above games.</string>
    <string name="grant_overlay">Grant overlay permission</string>
    <string name="overlay_needed_toast">Overlay permission is required first.</string>
    <string name="overlay_switch">Floating monitor</string>
    <string name="status_off">Off</string>
    <string name="status_starting">Starting\u2026</string>

    <string name="mode_title">Privilege mode</string>
    <string name="mode_auto">Auto (Shizuku \u2192 Root \u2192 ADB \u2192 Normal)</string>
    <string name="mode_shizuku">Shizuku</string>
    <string name="mode_root">Root</string>
    <string name="mode_normal">Normal (no privileges)</string>
    <string name="hint_auto">Picks the best backend that works. For ADB without Shizuku, run once from a PC:\nadb shell pm grant com.fpsmonitor.app android.permission.DUMP</string>
    <string name="hint_shizuku">Start Shizuku (Wireless debugging or root), then tap \u201CShizuku access\u201D. Gives real game FPS from SurfaceFlinger.</string>
    <string name="hint_root">Needs su (Magisk / KernelSU). Allow the root prompt when it appears.</string>
    <string name="hint_normal">UI/VSYNC pacing and refresh rate only. Cannot see a game\u2019s real rendered FPS.</string>
    <string name="btn_shizuku">Shizuku access</string>
    <string name="btn_recheck">Re-check</string>
    <string name="btn_diag">Diagnostics</string>
    <string name="rechecking">Re-checking backend\u2026</string>
    <string name="start_overlay_first">Start the floating monitor first.</string>

    <string name="shizuku_state_off">Shizuku: not running</string>
    <string name="shizuku_state_perm">Shizuku: permission needed</string>
    <string name="shizuku_state_ready">Shizuku: ready</string>
    <string name="shizuku_not_running">Shizuku is not running. Start it from the Shizuku app.</string>
    <string name="shizuku_granted">Shizuku access granted.</string>
    <string name="shizuku_denied">Shizuku access denied. Enable it in the Shizuku app.</string>

    <string name="interval_label">Refresh interval: %1$d ms</string>
    <string name="opacity_label">Pill opacity: %1$d%%</string>
    <string name="reset_pos">Reset pill position</string>

    <string name="tip_title">Pin to Smart Panel</string>
    <string name="tip_body">Add \u201CFPS Toggle\u201D to the HiOS Smart Panel (or a Game Mode shortcut): one tap shows or hides the monitor without opening any screen over your game. Also add the Quick Settings tile from the notification shade. For reliability set Battery to Unrestricted for this app.</string>

    <string name="diag_title">Diagnostics</string>
    <string name="close">Close</string>
    <string name="copy">Copy</string>
    <string name="copied">Copied.</string>
</resources>
__FPSMON_EOF__
mkdir -p 'app/src/main/res/values'
cat > 'app/src/main/res/values/styles.xml' <<'__FPSMON_EOF__'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <style name="PillLine">
        <item name="android:layout_width">wrap_content</item>
        <item name="android:layout_height">wrap_content</item>
        <item name="android:fontFamily">monospace</item>
        <item name="android:includeFontPadding">false</item>
        <item name="android:singleLine">true</item>
        <item name="android:textColor">@color/text</item>
        <item name="android:textSize">11sp</item>
        <item name="android:layout_marginTop">2dp</item>
    </style>

    <style name="PillButton">
        <item name="android:layout_width">30dp</item>
        <item name="android:layout_height">30dp</item>
        <item name="android:gravity">center</item>
        <item name="android:clickable">true</item>
        <item name="android:focusable">false</item>
        <item name="android:textColor">@color/text</item>
        <item name="android:textSize">18sp</item>
    </style>

    <style name="CardTitle">
        <item name="android:layout_width">wrap_content</item>
        <item name="android:layout_height">wrap_content</item>
        <item name="android:textColor">@color/text</item>
        <item name="android:textSize">15sp</item>
        <item name="android:textStyle">bold</item>
    </style>

    <style name="CardText">
        <item name="android:layout_width">match_parent</item>
        <item name="android:layout_height">wrap_content</item>
        <item name="android:textColor">@color/text_dim</item>
        <item name="android:textSize">13sp</item>
        <item name="android:layout_marginTop">6dp</item>
    </style>

    <style name="CardBox">
        <item name="android:layout_width">match_parent</item>
        <item name="android:layout_height">wrap_content</item>
        <item name="android:background">@drawable/card_bg</item>
        <item name="android:orientation">vertical</item>
        <item name="android:padding">16dp</item>
        <item name="android:layout_marginTop">12dp</item>
    </style>

    <style name="TextButton" parent="Widget.AppCompat.Button.Borderless.Colored">
        <item name="android:textAllCaps">false</item>
        <item name="android:textSize">13sp</item>
    </style>
</resources>
__FPSMON_EOF__
mkdir -p 'app/src/main/res/values'
cat > 'app/src/main/res/values/themes.xml' <<'__FPSMON_EOF__'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <style name="Theme.FpsMonitor" parent="Theme.AppCompat.NoActionBar">
        <item name="colorPrimary">@color/surface</item>
        <item name="colorPrimaryDark">@color/bg</item>
        <item name="colorAccent">@color/accent</item>
        <item name="android:windowBackground">@color/bg</item>
        <item name="android:statusBarColor">@color/bg</item>
        <item name="android:navigationBarColor">@color/bg</item>
    </style>
</resources>
__FPSMON_EOF__
cat > 'build.gradle.kts' <<'__FPSMON_EOF__'
plugins {
    id("com.android.application") version "8.5.2" apply false
    id("org.jetbrains.kotlin.android") version "1.9.24" apply false
}
__FPSMON_EOF__
cat > 'gradle.properties' <<'__FPSMON_EOF__'
org.gradle.jvmargs=-Xmx2g -Dfile.encoding=UTF-8
android.useAndroidX=true
android.nonTransitiveRClass=true
kotlin.code.style=official
__FPSMON_EOF__
mkdir -p 'gradle/wrapper'
cat > 'gradle/wrapper/gradle-wrapper.properties' <<'__FPSMON_EOF__'
distributionBase=GRADLE_USER_HOME
distributionPath=wrapper/dists
distributionUrl=https\://services.gradle.org/distributions/gradle-8.7-bin.zip
zipStoreBase=GRADLE_USER_HOME
zipStorePath=wrapper/dists
__FPSMON_EOF__
cat > 'settings.gradle.kts' <<'__FPSMON_EOF__'
pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories { google(); mavenCentral() }
}
rootProject.name = "FpsMonitor"
include(":app")
__FPSMON_EOF__

[ "$WRITE_ONLY" = "--write-only" ] && { echo "==> Files written (--write-only)."; exit 0; }

# ----------------------------------------------------------------- toolchain
echo "==> Checking toolchain"
command -v java >/dev/null 2>&1 || die "Java not found. Install JDK 17 (e.g. sudo apt install openjdk-17-jdk)."
JV="$(java -version 2>&1 | head -n1 | sed -E 's/[^"]*"([0-9]+)[.\"].*/\1/')"
[ "${JV:-0}" -ge 17 ] 2>/dev/null || die "JDK 17+ required (found: $(java -version 2>&1 | head -n1))."

SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [ -z "$SDK" ]; then
  for c in "$HOME/Android/Sdk" "$HOME/Library/Android/sdk" /usr/lib/android-sdk /opt/android-sdk; do
    [ -d "$c" ] && SDK="$c" && break
  done
fi
[ -n "$SDK" ] && [ -d "$SDK" ] || die "Android SDK not found. Install Android Studio or the cmdline-tools and set ANDROID_HOME."
echo "sdk.dir=$SDK" > local.properties
echo "    JDK $JV, SDK $SDK"

SM="$(command -v sdkmanager || true)"
if [ -z "$SM" ]; then
  for c in "$SDK/cmdline-tools/latest/bin/sdkmanager" "$SDK"/cmdline-tools/*/bin/sdkmanager; do
    [ -x "$c" ] && SM="$c" && break
  done
fi
if [ -n "$SM" ]; then
  echo "==> Installing SDK platform 34 / build-tools 34.0.0 (skipped if present)"
  yes | "$SM" --sdk_root="$SDK" --licenses >/dev/null 2>&1 || true
  "$SM" --sdk_root="$SDK" "platforms;android-34" "build-tools;34.0.0" "platform-tools" >/dev/null || true
else
  echo "    sdkmanager not found - assuming platform 34 + build-tools are already installed."
fi

# ----------------------------------------------------------------- gradle wrapper
if [ ! -f gradle/wrapper/gradle-wrapper.jar ]; then
  echo "==> Generating Gradle wrapper (8.7)"
  GBIN="$(command -v gradle || true)"
  if [ -n "$GBIN" ]; then
    GMAJ="$("$GBIN" --version 2>/dev/null | awk '/^Gradle /{split($2,a,"."); print a[1]; exit}')"
    [ "${GMAJ:-0}" -ge 7 ] 2>/dev/null || GBIN=""
  fi
  if [ -z "$GBIN" ]; then
    TMP="$(mktemp -d)"
    echo "    downloading Gradle 8.7 ..."
    curl -fsSL -o "$TMP/gradle.zip" https://services.gradle.org/distributions/gradle-8.7-bin.zip \
      || die "Could not download Gradle. Install Gradle 8.x or Android Studio and re-run."
    if command -v unzip >/dev/null 2>&1; then unzip -q "$TMP/gradle.zip" -d "$TMP"
    else python3 -m zipfile -e "$TMP/gradle.zip" "$TMP"; fi
    GBIN="$TMP/gradle-8.7/bin/gradle"
    chmod +x "$GBIN"
  fi
  W="$(mktemp -d)"
  ( cd "$W" && "$GBIN" wrapper --gradle-version 8.7 --no-daemon -q )
  cp "$W/gradlew" "$W/gradlew.bat" .
  cp "$W"/gradle/wrapper/* gradle/wrapper/
fi
chmod +x gradlew

# ----------------------------------------------------------------- build
echo "==> ./gradlew assembleDebug"
./gradlew assembleDebug --console=plain

APK="app/build/outputs/apk/debug/app-debug.apk"
[ -f "$APK" ] || die "Build finished but $APK was not produced."
cp "$APK" ./FpsMonitor-debug.apk
echo
echo "==> DONE"
echo "    APK: $(pwd)/FpsMonitor-debug.apk"
echo "    Install: adb install -r \"$(pwd)/FpsMonitor-debug.apk\""
