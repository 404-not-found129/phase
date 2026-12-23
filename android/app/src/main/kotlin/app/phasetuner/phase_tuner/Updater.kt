package app.phasetuner.phase_tuner

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.lang.ref.WeakReference
import kotlin.concurrent.thread

/**
 * Hands a downloaded update to Android's package installer.
 *
 * Android itself refuses a file signed with a different key, for a different
 * app, or older than what is installed, so none of that is re-checked here.
 */
object Updater {
    private var activity = WeakReference<Activity>(null)
    private var pending: MethodChannel.Result? = null
    private var sessionId = -1

    fun install(from: Activity, path: String, result: MethodChannel.Result) {
        if (!from.packageManager.canRequestPackageInstalls()) {
            from.startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${from.packageName}")),
            )
            result.success(mapOf("outcome" to "needsPermission"))
            return
        }
        // A prompt that was swiped away without an answer leaves the last
        // request open. Close it before starting over.
        finish("cancelled")
        activity = WeakReference(from)
        pending = result
        val app = from.applicationContext
        thread {
            var opened = -1
            try {
                val installer = app.packageManager.packageInstaller
                val file = File(path)
                val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
                params.setAppPackageName(app.packageName)
                params.setSize(file.length())
                // Android 12 and later may skip the question once Phase has
                // installed itself this way before.
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
                }
                opened = installer.createSession(params)
                sessionId = opened
                installer.openSession(opened).use { session ->
                    session.openWrite("phase.apk", 0, file.length()).use { out ->
                        file.inputStream().use { it.copyTo(out) }
                        session.fsync(out)
                    }
                    val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                        (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
                    val reply = PendingIntent.getBroadcast(app, opened, Intent(app, InstallReceiver::class.java), flags)
                    session.commit(reply.intentSender)
                }
            } catch (e: Exception) {
                if (opened >= 0) {
                    try {
                        app.packageManager.packageInstaller.abandonSession(opened)
                    } catch (_: Exception) {
                    }
                }
                Handler(Looper.getMainLooper()).post { finish("failed", e.message) }
            }
        }
    }

    fun onStatus(context: Context, intent: Intent) {
        val id = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        if (id != sessionId) return
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val ask = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                val on = activity.get()
                if (ask == null || on == null) {
                    finish("failed", "Android did not show its install question.")
                } else {
                    on.startActivity(ask)
                }
            }
            PackageInstaller.STATUS_SUCCESS -> finish("installed")
            PackageInstaller.STATUS_FAILURE_ABORTED -> finish("cancelled")
            PackageInstaller.STATUS_FAILURE_CONFLICT, PackageInstaller.STATUS_FAILURE_INCOMPATIBLE ->
                finish("failed", "Android refused this update: it does not match the Phase installed on this phone.")
            PackageInstaller.STATUS_FAILURE_STORAGE -> finish("failed", "There is not enough free space on the phone.")
            else -> finish("failed", intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE))
        }
    }

    private fun finish(outcome: String, message: String? = null) {
        val r = pending ?: return
        pending = null
        val reply = mutableMapOf("outcome" to outcome)
        if (message != null) reply["message"] = message
        r.success(reply)
    }
}

/** Receives the installer's answer. Not exported: only this app's own PendingIntent reaches it. */
class InstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Updater.onStatus(context, intent)
}
