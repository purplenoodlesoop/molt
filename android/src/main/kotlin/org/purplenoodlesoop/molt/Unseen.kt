package org.purplenoodlesoop.molt

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.PersistableBundle
import android.util.Log
import android.view.inspector.WindowInspector
import androidx.annotation.RequiresApi
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor.DartEntrypoint
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

/**
 * Another app on the phone brings a document. It may be anybody, so no more
 * comes of it than a look, one at a time, unless the owner signed that document
 * as a newer release of this app, which can go in with nobody asked.
 */
class Told : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || !context.mayInstallSilently()) return
        if (context.listensAt(context.packageName) == null) return
        val document = runCatching { intent.getStringExtra(DOCUMENT) }.getOrNull() ?: return
        if (!looking.compareAndSet(false, true)) return
        val looked = goAsync()
        thread {
            try {
                val build = context.read(document.toByteArray(Charsets.ISO_8859_1)).build
                if (build > context.installed() && build !in context.leftUnseen()) {
                    Unseen.begin(context, build, document)
                }
            } catch (refused: Refused) {
                Log.w(TAG, "refused: ${refused.message}")
            } catch (error: RuntimeException) {
                Log.w(TAG, "$error")
            } finally {
                looking.set(false)
                looked.finish()
            }
        }
    }

    internal companion object {
        const val ACTION = "org.purplenoodlesoop.molt.TOLD"
        const val DOCUMENT = "document"
        private val looking = AtomicBoolean()
    }
}

/**
 * Where a release goes in while nobody has the app open. The Dart that runs in
 * the app already takes the document, since it knows what must not be cut off.
 * Where none does, `updateUnseen` of the app's main.dart runs without a window.
 */
@RequiresApi(Build.VERSION_CODES.S)
class Unseen : JobService() {
    private var engine: FlutterEngine? = null
    private var run: MoltPlugin? = null

    override fun onStartJob(parameters: JobParameters): Boolean {
        val build = parameters.extras.getLong(BUILD)
        if (build <= installed()) return false
        val document = parameters.extras.getString(Told.DOCUMENT).orEmpty().toByteArray(Charsets.ISO_8859_1)
        val run = Runs.whoHears ?: if (isUsed) null else begin()
        this.run = run
        if (run == null) {
            // Something of the app goes on that nobody here can be asked about.
            jobFinished(parameters, true)
            return true
        }
        run.bring(document) { isDecided ->
            if (isDecided) leftUnseen().keep(build)
            end()
            jobFinished(parameters, !isDecided)
        }
        return true
    }

    /** The network went, or the time is up. */
    override fun onStopJob(parameters: JobParameters): Boolean {
        run?.forget()
        end()
        return true
    }

    private fun begin(): MoltPlugin {
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationComplete(applicationContext, null)
        val begun = FlutterEngine(applicationContext).also { engine = it }
        // An app that has Flutter as a part of it registers no plugins by itself.
        val run = begun.plugins.get(MoltPlugin::class.java) as MoltPlugin?
            ?: MoltPlugin().also(begun.plugins::add)
        run.isUnseen = true
        begun.dartExecutor.executeDartEntrypoint(DartEntrypoint(loader.findAppBundlePath(), "updateUnseen"))
        return run
    }

    private fun end() {
        run = null
        engine?.destroy()
        engine = null
    }

    internal companion object {
        private const val ID = 0x6d6f6c74
        private const val BUILD = "build"
        private const val PAUSE = 10 * 60 * 1000L

        /** One at a time. An older one that waits for its turn makes room, and the same one stays. */
        fun begin(context: Context, build: Long, document: String) {
            val jobs = context.getSystemService(JobScheduler::class.java)
            if ((jobs.getPendingJob(ID)?.extras?.getLong(BUILD) ?: 0) >= build) return
            val extras = PersistableBundle().apply {
                putLong(BUILD, build)
                putString(Told.DOCUMENT, document)
            }
            jobs.schedule(
                JobInfo.Builder(ID, ComponentName(context, Unseen::class.java))
                    .setExpedited(true)
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setBackoffCriteria(PAUSE, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
                    .setExtras(extras)
                    .build(),
            )
        }
    }
}

/** Whether the app has a window, looked at or not, or a service that it keeps running. */
@get:RequiresApi(Build.VERSION_CODES.Q)
internal val Context.isUsed: Boolean
    get() = WindowInspector.getGlobalWindowViews().isNotEmpty() || keepsRunning()

/** The build that was brought and decided on: nobody is woken with it again. */
internal fun Context.leftUnseen() = Remembered(this, "left.unseen")
