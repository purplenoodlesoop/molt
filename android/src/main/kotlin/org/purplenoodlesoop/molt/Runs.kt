package org.purplenoodlesoop.molt

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import java.util.concurrent.CopyOnWriteArrayList

/**
 * The runs of the app's Dart in this process: one in its activity, another one
 * in a service, perhaps. The first that asks is the one that installs silently,
 * and the next follows when it ends. One that was begun unseen stands behind all
 * others: it cannot know what they are doing. It changes on the main thread alone.
 */
internal object Runs : DefaultLifecycleObserver {
    private val asking = CopyOnWriteArrayList<MoltPlugin>()
    private val hearing = CopyOnWriteArrayList<MoltPlugin>()

    /** The run that a document is brought to, if any has bound `update`. */
    val whoHears: MoltPlugin?
        get() = asking.firstOrNull() ?: hearing.firstOrNull()

    fun hears(run: MoltPlugin) {
        if (run !in hearing) hearing += run
    }

    /** Whether the owner may be looking at the app: an activity of it is started. */
    val inFront: Boolean
        get() = ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)

    fun isFirst(run: MoltPlugin): Boolean {
        if (run.isUnseen && hearing.any { !it.isUnseen }) return false
        if (asking.isEmpty()) ProcessLifecycleOwner.get().lifecycle.addObserver(this)
        if (run !in asking) asking += run
        return asking.first() === run
    }

    fun end(run: MoltPlugin) {
        hearing.remove(run)
        val wasFirst = asking.firstOrNull() === run
        if (!asking.remove(run)) return
        if (asking.isEmpty()) ProcessLifecycleOwner.get().lifecycle.removeObserver(this)
        if (wasFirst) tell()
    }

    override fun onStop(owner: LifecycleOwner) = tell()

    private fun tell() {
        asking.firstOrNull()?.silenceChanged()
    }
}

/** A build that is not to be tried again by itself, but only the next one. */
internal class Remembered(context: Context, private val key: String) {
    private val kept = context.getSharedPreferences("molt", Context.MODE_PRIVATE)

    operator fun contains(build: Long) = kept.getLong(key, 0) == build

    fun keep(build: Long) = kept.edit().putLong(key, build).apply()
}

/**
 * The build that this device does not install without the owner's yes, as was
 * found out by trying, so that it is not downloaded again only to find out once
 * more.
 */
internal fun Context.insisted() = Remembered(this, "needs.yes")

/** From Android 12 on an app may replace itself without a question, if it may install at all. */
internal fun Context.mayInstallSilently(): Boolean =
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && packageManager.canRequestPackageInstalls()

/** Whether a foreground service of the app runs. Android tells an app of its own services alone. */
@Suppress("DEPRECATION")
internal fun Context.keepsRunning(): Boolean =
    getSystemService(ActivityManager::class.java)
        .getRunningServices(Int.MAX_VALUE)
        .any { it.foreground && it.service.packageName == packageName }
