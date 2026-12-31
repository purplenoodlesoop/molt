package org.purplenoodlesoop.molt

import android.app.Activity
import android.content.Context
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
    private val insisted by lazy { context.insisted() }
    private val sisters by lazy { Sisters(context) { channel.invokeMethod("sisters", null) } }

    /** Begun with no window, for a document that somebody brought. */
    internal var isUnseen = false
    private var hears = false
    private var brought: Pair<ByteArray, (Boolean) -> Unit>? = null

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
        sisters.close()
        answer(false)
        connectivity().unregisterNetworkCallback(network)
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }

    private fun connectivity() = context.getSystemService(ConnectivityManager::class.java)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "read" -> answer(result) {
                try {
                    describe(context.read(call.arguments as ByteArray))
                } catch (refused: Refused) {
                    Log.w(TAG, "refused: ${refused.message}")
                    null
                }
            }
            "install" -> worker.execute {
                try {
                    val apk = File(requireNotNull(call.argument<String>("path")))
                    val release = context.read(requireNotNull(call.argument<ByteArray>("document")))
                    val silently = call.argument<Boolean>("silently") == true
                    check(release, apk)
                    Installation(context, if (silently) ::mayGoIn else null, { activity }) { outcome ->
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
            "livesOn" -> result.success(context.keepsRunning())
            "hears" -> {
                hears = true
                Runs.hears(this)
                result.success(null)
                pass()
            }
            "sisters" -> result.success(sisters.at(call.arguments as String))
            "bring" -> {
                sisters.bring(call.arguments as ByteArray)
                result.success(null)
            }
            "restart", "idle" -> result.success(null)
            else -> result.notImplemented()
        }
    }

    /** The app left the front, or this run is the first one now. */
    internal fun silenceChanged() = channel.invokeMethod("silence", null)

    private fun silence(build: Long) = when {
        !context.mayInstallSilently() || build in insisted || !Runs.isFirst(this) -> "never"
        mayGoIn() -> "now"
        else -> "later"
    }

    /** Nobody looks at the app, nor is anything open that a run without a window cannot know of. */
    private fun mayGoIn() = !Runs.inFront && Runs.isFirst(this) &&
        !(isUnseen && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && context.isUsed)

    /** Hands the document to the Dart of this run. The answer is whether it is decided, for now or for good. */
    internal fun bring(document: ByteArray, decided: (Boolean) -> Unit) {
        brought = document to decided
        if (hears) pass()
    }

    /** Nobody waits for that answer any more. */
    internal fun forget() {
        brought = null
    }

    private fun pass() {
        val (document) = brought ?: return
        channel.invokeMethod("told", document, object : MethodChannel.Result {
            override fun success(result: Any?) = answer(result == true)
            override fun error(code: String, message: String?, details: Any?) = answer(false)
            override fun notImplemented() = answer(false)
        })
    }

    /** What waits may end the engine that this is called from, so it hears of it afterwards. */
    private fun answer(isDecided: Boolean) {
        val decided = brought?.second ?: return
        brought = null
        main.post { decided(isDecided) }
    }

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

    private fun describe(release: Release) = mapOf(
        "build" to release.build,
        "version" to release.version,
        "file" to release.file,
        "size" to release.size,
        "newer" to (release.build > context.installed()),
    )

    /** The bytes are checked again as they are handed to the installer. */
    private fun check(release: Release, apk: File) {
        if (release.build <= context.installed()) throw Refused("not newer than what is installed")
        val inside = context.packageManager.getPackageArchiveInfo(apk.path, 0)
        if (inside?.packageName != release.app || inside.code != release.build) {
            throw Refused("the app inside is not the one described")
        }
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
