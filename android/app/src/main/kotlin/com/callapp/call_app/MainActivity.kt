package com.callapp.call_app

import android.Manifest
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var ringtone: Ringtone? = null
    private val handler = Handler(Looper.getMainLooper())
    private val hideAgain = Runnable { showOverLockScreen(false) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        onCallNotification(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        onCallNotification(intent)
    }

    override fun onDestroy() {
        stopRinging()
        handler.removeCallbacks(hideAgain)
        super.onDestroy()
    }

    // Opened by the ringing notification: show over the lock screen at once, before Dart has loaded the
    // call. If no call appears, hide again so the contacts are not left readable on a locked phone.
    private fun onCallNotification(intent: Intent?) {
        if (intent == null || intent.action != "SELECT_NOTIFICATION") return
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        if (intent.getStringExtra("payload")?.startsWith("ring:") != true) return
        showOverLockScreen(true)
        handler.removeCallbacks(hideAgain)
        handler.postDelayed(hideAgain, CALL_MUST_APPEAR_WITHIN_MS)
    }

    @Suppress("DEPRECATION")
    private fun showOverLockScreen(on: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(on)
            setTurnScreenOn(on)
            return
        }
        val flags = WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
        if (on) window.addFlags(flags) else window.clearFlags(flags)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.callapp.call_app/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startRinging" -> {
                        startRinging()
                        result.success(null)
                    }
                    "stopRinging" -> {
                        stopRinging()
                        result.success(null)
                    }
                    "setCallOnLockScreen" -> {
                        handler.removeCallbacks(hideAgain)
                        showOverLockScreen(call.arguments == true)
                        result.success(null)
                    }
                    "startCallService" -> result.success(
                        startCallService(call.argument<String>("title"), call.argument<String>("text")),
                    )
                    "stopCallService" -> {
                        stopService(Intent(this, CallService::class.java))
                        result.success(null)
                    }
                    "canShowFullScreen" -> result.success(canShowFullScreen())
                    "openFullScreenSettings" -> {
                        openFullScreenSettings()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startRinging() {
        stopRinging()
        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (audio.ringerMode == AudioManager.RINGER_MODE_SILENT) return
        vibrate()
        if (audio.ringerMode != AudioManager.RINGER_MODE_NORMAL) return
        val uri = RingtoneManager.getActualDefaultRingtoneUri(this, RingtoneManager.TYPE_RINGTONE) ?: return
        ringtone = RingtoneManager.getRingtone(this, uri)?.apply {
            audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) isLooping = true
            play()
        }
    }

    @Suppress("DEPRECATION")
    private fun vibrate() {
        val vibrator = getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        val pattern = longArrayOf(0, 1000, 1000)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator.vibrate(VibrationEffect.createWaveform(pattern, 0))
        } else {
            vibrator.vibrate(pattern, 0)
        }
    }

    private fun stopRinging() {
        ringtone?.stop()
        ringtone = null
        (getSystemService(Context.VIBRATOR_SERVICE) as Vibrator).cancel()
    }

    // False when it cannot start yet: the first call asks for the permissions only when the camera opens.
    private fun startCallService(title: String?, text: String?): Boolean {
        val needed = arrayOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
            needed.any { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        ) {
            return false
        }
        val intent = Intent(this, CallService::class.java)
            .putExtra(CallService.EXTRA_TITLE, title)
            .putExtra(CallService.EXTRA_TEXT, text)
        return try {
            startService(intent) != null
        } catch (e: IllegalStateException) {
            false // the app is no longer on screen
        }
    }

    private fun canShowFullScreen(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return true
        return (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).canUseFullScreenIntent()
    }

    private fun openFullScreenSettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return
        startActivity(Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, Uri.parse("package:$packageName")))
    }

    private companion object {
        const val CALL_MUST_APPEAR_WITHIN_MS = 20_000L
    }
}
