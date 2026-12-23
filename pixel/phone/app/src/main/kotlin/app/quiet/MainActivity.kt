package app.quiet

import android.annotation.SuppressLint
import android.app.KeyguardManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.hardware.biometrics.BiometricManager.Authenticators
import android.hardware.biometrics.BiometricPrompt
import android.os.Bundle
import android.os.CancellationSignal
import android.provider.Settings
import android.view.View
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.getValue
import androidx.core.net.toUri
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.quiet.data.Updates
import app.quiet.notify.Listener
import app.quiet.ui.Actions
import app.quiet.ui.QuietScreens

class MainActivity : ComponentActivity() {
    private val engine get() = (application as QuietApp).engine

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Messages and codes are on these screens: no screenshots, no preview in recent apps
        window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
        // Nor touches through something another app draws on top
        window.setHideOverlayWindows(true)
        // Nor reading by apps with accessibility access, unless they are real assistive tools
        window.decorView.setAccessibilityDataSensitive(View.ACCESSIBILITY_DATA_SENSITIVE_YES)
        enableEdgeToEdge()
        val actions = object : Actions {
            override fun allowListening() = open(
                Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                    .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, Listener.name(this@MainActivity).flattenToString())
            )
            override fun openAppInfo() = open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, "package:$packageName".toUri()))
            @SuppressLint("BatteryLife") // Without it Android may hold a message back for hours
            override fun allowBackground() = open(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, "package:$packageName".toUri()))
            override fun connectGoogle(address: String, code: String) = engine.connectGoogle(address, code)
            override fun startPairing() = engine.startPairing()
            override fun stopPairing(connected: Boolean) = engine.stopPairing(connected)
            override fun setClaude(key: String?, on: Boolean, model: String) = engine.setClaude(key, on, model)
            override fun choose(c: app.quiet.domain.Choices) = engine.choose(c)
            override fun sendNow() = engine.sendNow()
            override fun forget() = engine.forget()
            override fun openLog() = prove { engine.openLog() }
            override fun closeLog() = engine.closeLog()
            override fun markWrong(id: String, yes: Boolean) = engine.markWrong(id, yes)
            override fun keepLog(on: Boolean) = engine.keepLog(on)
            override fun copy(text: String) = getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Quiet", text))
            override fun lookForUpdate() = engine.updater.look(asked = true)
            override fun update() = engine.updater.install()
            override fun allowUpdates() = open(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, "package:$packageName".toUri()))
            override fun updateByHand(version: Int) = open(Intent(Intent.ACTION_VIEW, Updates.app(version).toUri()))
        }
        setContent {
            val state by engine.state.collectAsStateWithLifecycle()
            QuietScreens(state, actions)
        }
    }

    /** The log holds two weeks of messages, so a phone that's lying around unlocked isn't enough to read it. */
    private fun prove(then: () -> Unit) {
        if (!getSystemService(KeyguardManager::class.java).isDeviceSecure) return then() // no lock to ask for
        BiometricPrompt.Builder(this).setTitle("Open Quiet's log")
            .setAllowedAuthenticators(Authenticators.BIOMETRIC_STRONG or Authenticators.DEVICE_CREDENTIAL).build()
            .authenticate(CancellationSignal(), mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult) = then()
            })
    }

    private fun open(i: Intent) { runCatching { startActivity(i) } }

    override fun onResume() {
        super.onResume()
        if (Listener.instance == null) Listener.wakeUp(this)
        engine.publish()
        engine.updater.look(asked = false)
    }

    override fun onStop() {
        super.onStop()
        // Neither a code nor the log outlives the screen it's on
        if (!isChangingConfigurations) { engine.stopPairing(); engine.closeLog() }
    }
}
