package org.purplenoodlesoop.molt

import android.content.Context
import android.os.Build
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner

/**
 * The runs of the app's Dart in this process: one in its activity, another one
 * in a service, perhaps. The first that asks is the one that installs silently,
 * and the next follows when it ends. All of it is on the main thread.
 */
internal object Runs : DefaultLifecycleObserver {
    private val asking = mutableListOf<MoltPlugin>()

    /** Whether the owner may be looking at the app: an activity of it is started. */
    val inFront: Boolean
        get() = ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)

    fun isFirst(run: MoltPlugin): Boolean {
        if (asking.isEmpty()) ProcessLifecycleOwner.get().lifecycle.addObserver(this)
        if (run !in asking) asking += run
        return asking.first() === run
    }

    fun end(run: MoltPlugin) {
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

/**
 * The build that this device does not install without the owner's yes, as was
 * found out by trying, so that it is not downloaded again only to find out once
 * more. It is tried again with the next one.
 */
internal class Insisted(context: Context) {
    private val kept = context.getSharedPreferences("molt", Context.MODE_PRIVATE)

    operator fun contains(build: Long) = kept.getLong(KEY, 0) == build

    fun keep(build: Long) = kept.edit().putLong(KEY, build).apply()

    private companion object {
        const val KEY = "needs.yes"
    }
}

/** From Android 12 on an app may replace itself without a question, if it may install at all. */
internal fun Context.mayInstallSilently(): Boolean =
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && packageManager.canRequestPackageInstalls()
