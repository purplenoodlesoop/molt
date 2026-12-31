package org.purplenoodlesoop.molt

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build

/**
 * The other apps on this phone that hear of their releases at the same push
 * service, each of which says so in its manifest. An app that is awake listens
 * for them too and brings them what it hears. Whether it is true is theirs to
 * find out.
 */
internal class Sisters(private val context: Context, private val changed: () -> Unit) {
    private var service: String? = null
    private var names = emptySet<String>()
    private val brought = mutableMapOf<String, String>()

    private val packages = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (service?.let(::find) != names) changed()
        }
    }

    /** From here on [changed] tells when they are others. */
    fun at(service: String): List<String> {
        if (this.service == null) {
            val news = IntentFilter().apply {
                addAction(Intent.ACTION_PACKAGE_ADDED)
                addAction(Intent.ACTION_PACKAGE_REMOVED)
                addDataScheme("package")
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(packages, news, Context.RECEIVER_NOT_EXPORTED)
            } else {
                context.registerReceiver(packages, news)
            }
        }
        this.service = service
        names = find(service)
        return names.toList()
    }

    /** Wakes the app that the document names, once for each, unless it has that build. */
    fun bring(document: ByteArray) {
        val text = String(document, Charsets.ISO_8859_1)
        val (app, build) = head.find(text)?.destructured ?: return
        if (app !in names || brought[app] == text) return
        val installed = runCatching { context.installed(app) }.getOrNull() ?: return
        if (build.toLong() <= installed) return
        // Explicit broadcasts can start even a force-stopped package. Read the flag
        // on each delivery, as force-stop does not change the installed packages.
        val flags = runCatching { context.packageManager.getApplicationInfo(app, 0).flags }
            .getOrNull() ?: return
        if (flags and ApplicationInfo.FLAG_STOPPED != 0) return
        brought[app] = text
        context.sendBroadcast(
            Intent(Told.ACTION)
                .addFlags(Intent.FLAG_EXCLUDE_STOPPED_PACKAGES)
                .setComponent(ComponentName(app, Told::class.java.name))
                .putExtra(Told.DOCUMENT, text),
        )
    }

    fun close() {
        if (service != null) context.unregisterReceiver(packages)
        service = null
    }

    @Suppress("DEPRECATION")
    private fun find(service: String): Set<String> =
        context.packageManager.queryBroadcastReceivers(Intent(Told.ACTION), 0)
            .map { it.activityInfo.packageName }
            .filter { it != context.packageName && context.listensAt(it) == service }
            .sorted()
            .take(MOST)
            .toSet()

    private companion object {
        /** They stand in the address that is asked. */
        const val MOST = 32
        val head = Regex(
            """\Amolt/v1 release\napp ([A-Za-z0-9._-]+)\nplatform android\nbuild ([1-9][0-9]{0,17})\n""",
        )
    }
}

/** The push service that an app says it listens at, and that it may be woken with. */
internal fun Context.listensAt(app: String): String? = runCatching {
    packageManager.getApplicationInfo(app, PackageManager.GET_META_DATA)
        .metaData?.getString("molt.listen")
}.getOrNull()?.takeIf(String::isNotEmpty)
