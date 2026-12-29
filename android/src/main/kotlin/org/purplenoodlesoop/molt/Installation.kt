package org.purplenoodlesoop.molt

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.os.Build
import java.io.File

/**
 * One go at Android's package installer. The answer is true once the release is
 * in place, which the app rarely lives to hear, and false when the owner said no.
 */
class Installation(
    private val context: Context,
    private val activity: () -> Activity?,
    private val done: (Result<Boolean>) -> Unit,
) : BroadcastReceiver() {
    fun start(release: Release, apk: File) {
        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(release.app)
        params.setSize(release.size)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = installer.createSession(params)
        installer.openSession(id).use { session ->
            try {
                session.openWrite("release", 0, release.size).use { out ->
                    apk.inputStream().use { copyChecked(release, it, out) }
                    session.fsync(out)
                }
            } catch (error: Exception) {
                session.abandon()
                throw error
            }
            val action = "${context.packageName}.molt.$id"
            listen(action)
            val mutable =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
            val answer = Intent(action).setPackage(context.packageName)
            session.commit(PendingIntent.getBroadcast(context, id, answer, mutable).intentSender)
        }
    }

    private fun listen(action: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(this, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            context.registerReceiver(this, IntentFilter(action))
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        when (val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, UNKNOWN)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> ask(intent)
            PackageInstaller.STATUS_SUCCESS -> end(Result.success(true))
            PackageInstaller.STATUS_FAILURE_ABORTED -> end(Result.success(false))
            else -> {
                val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
                end(Result.failure(Exception(message ?: "the installer answered $status")))
            }
        }
    }

    private fun ask(intent: Intent) {
        @Suppress("DEPRECATION")
        val question = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
        val shown = activity()
        if (question == null || shown == null) {
            end(Result.failure(Exception("open the app to install the update")))
        } else {
            shown.startActivity(question)
        }
    }

    private fun end(outcome: Result<Boolean>) {
        context.unregisterReceiver(this)
        done(outcome)
    }

    private companion object {
        const val UNKNOWN = Int.MIN_VALUE
    }
}
