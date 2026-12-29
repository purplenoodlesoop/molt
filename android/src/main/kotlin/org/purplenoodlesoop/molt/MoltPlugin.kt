package org.purplenoodlesoop.molt

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MoltPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private var activity: Activity? = null
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val insisted by lazy { Insisted(context) }

    /** There is a way to the network again, or another one than before. */
    private val network = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            main.post { channel.invokeMethod("network", null) }
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "molt")
        channel.setMethodCallHandler(this)
        connectivity().registerDefaultNetworkCallback(network)
        clean(context)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        Runs.end(this)
        connectivity().unregisterNetworkCallback(network)
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }

    private fun connectivity() = context.getSystemService(ConnectivityManager::class.java)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "read" -> answer(result) {
                try {
                    describe(read(call.arguments as ByteArray))
                } catch (refused: Refused) {
                    Log.w(TAG, "refused: ${refused.message}")
                    null
                }
            }
            "install" -> worker.execute {
                try {
                    val apk = File(requireNotNull(call.argument<String>("path")))
                    val release = read(requireNotNull(call.argument<ByteArray>("document")))
                    val silently = call.argument<Boolean>("silently") == true
                    check(release, apk)
                    Installation(context, silently, { activity }) { outcome ->
                        main.post {
                            if (outcome.exceptionOrNull() is NeedsYes) insisted.keep(release.build)
                            outcome.fold(result::success) { fail(result, it) }
                        }
                    }.start(release, apk)
                } catch (error: Exception) {
                    main.post { fail(result, error) }
                }
            }
            "silence" -> result.success(silence((call.arguments as Number).toLong()))
            "livesOn" -> result.success(livesOn())
            "restart", "idle" -> result.success(null)
            else -> result.notImplemented()
        }
    }

    /** The app left the front, or this run is the first one now. */
    internal fun silenceChanged() = channel.invokeMethod("silence", null)

    private fun silence(build: Long) = when {
        !context.mayInstallSilently() || build in insisted || !Runs.isFirst(this) -> "never"
        Runs.inFront -> "later"
        else -> "now"
    }

    /** Android tells an app of its own services alone. */
    @Suppress("DEPRECATION")
    private fun livesOn(): Boolean =
        context.getSystemService(ActivityManager::class.java)
            .getRunningServices(Int.MAX_VALUE)
            .any { it.foreground && it.service.packageName == context.packageName }

    private fun answer(result: MethodChannel.Result, work: () -> Any?) = worker.execute {
        val outcome = runCatching(work)
        main.post { outcome.fold(result::success) { fail(result, it) } }
    }

    private fun fail(result: MethodChannel.Result, error: Throwable) {
        Log.w(TAG, "$error")
        when (error) {
            is Refused -> result.error("refused", "refused", null)
            is NeedsYes -> result.error("yes", error.message, null)
            else -> result.error("failed", error.message ?: "$error", null)
        }
    }

    private fun read(document: ByteArray): Release {
        val info = context.packageManager.getApplicationInfo(
            context.packageName,
            PackageManager.GET_META_DATA,
        )
        val pin = info.metaData?.getString("molt.key").orEmpty()
        if (!Regex("[0-9a-f]{64}").matches(pin)) throw Refused("no key is pinned")
        val release = Release.read(document, pin)
        if (release.platform != "android" || release.app != context.packageName) {
            throw Refused("a release of something else")
        }
        return release
    }

    private fun describe(release: Release) = mapOf(
        "build" to release.build,
        "version" to release.version,
        "file" to release.file,
        "size" to release.size,
        "newer" to (release.build > installed()),
    )

    private fun installed(): Long =
        code(context.packageManager.getPackageInfo(context.packageName, 0))

    /** The bytes are checked again as they are handed to the installer. */
    private fun check(release: Release, apk: File) {
        if (release.build <= installed()) throw Refused("not newer than what is installed")
        val inside = context.packageManager.getPackageArchiveInfo(apk.path, 0)
        if (inside?.packageName != release.app || code(inside) != release.build) {
            throw Refused("the app inside is not the one described")
        }
    }

    private fun code(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    private companion object {
        const val TAG = "molt"
        private var isCleaned = false

        /** What an earlier process downloaded and did not live to delete. */
        fun clean(context: Context) {
            if (isCleaned) return
            isCleaned = true
            context.codeCacheDir.listFiles { file -> file.name.startsWith("molt-") }
                ?.forEach { it.deleteRecursively() }
        }
    }
}
