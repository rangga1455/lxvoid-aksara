package com.lxvoid.aksara.updates

import android.app.Application
import android.content.Context
import android.util.Log
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters
import com.lxvoid.aksara.mihon.NativeMihonBridge
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.GeneratedPluginRegistrant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Periodic Android WorkManager job that starts a temporary headless Flutter
 * engine with [NativeMihonBridge] + [AppUpdatePlatformBridge] attached, runs
 * Dart's `backgroundLibraryUpdateMain`, posts a notification if new chapters
 * were found, and immediately destroys the engine to leave 0 MB RAM resident.
 */
class LibraryUpdateWorker(
    appContext: Context,
    params: WorkerParameters,
) : CoroutineWorker(appContext, params) {

    companion object {
        private const val TAG = "LxvoidLibraryWorker"
        private const val TIMEOUT_MS = 180_000L
    }

    override suspend fun doWork(): Result {
        val app = applicationContext as? Application ?: return Result.failure()
        val completion = CompletableDeferred<Boolean>()
        var engine: FlutterEngine? = null
        var mihonChannel: MethodChannel? = null
        var updateChannel: MethodChannel? = null

        return try {
            withContext(Dispatchers.Main) {
                val loader = FlutterInjector.instance().flutterLoader()
                loader.startInitialization(applicationContext)
                loader.ensureInitializationComplete(applicationContext, null)
                val appBundlePath = loader.findAppBundlePath()

                val created = FlutterEngine(applicationContext)
                engine = created
                GeneratedPluginRegistrant.registerWith(created)

                mihonChannel = MethodChannel(
                    created.dartExecutor.binaryMessenger,
                    NativeMihonBridge.CHANNEL_NAME,
                ).also { ch ->
                    ch.setMethodCallHandler(NativeMihonBridge(app))
                }

                updateChannel = MethodChannel(
                    created.dartExecutor.binaryMessenger,
                    AppUpdatePlatformBridge.CHANNEL_NAME,
                ).also { ch ->
                    ch.setMethodCallHandler(
                        AppUpdatePlatformBridge(
                            application = app,
                            activityProvider = { null },
                            onBackgroundDone = { ok ->
                                if (!completion.isCompleted) {
                                    completion.complete(ok)
                                }
                            },
                        ),
                    )
                }

                val entrypoint = DartExecutor.DartEntrypoint(
                    appBundlePath,
                    "backgroundLibraryUpdateMain",
                )
                created.dartExecutor.executeDartEntrypoint(entrypoint)
            }

            val ok = withTimeoutOrNull(TIMEOUT_MS) { completion.await() } ?: false
            if (ok) Result.success() else Result.retry()
        } catch (e: Exception) {
            Log.e(TAG, "Background library update failed", e)
            Result.retry()
        } finally {
            withContext(Dispatchers.Main) {
                mihonChannel?.setMethodCallHandler(null)
                updateChannel?.setMethodCallHandler(null)
                engine?.destroy()
            }
        }
    }
}
