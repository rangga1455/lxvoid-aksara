package com.lxvoid.aksara.updates

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import com.lxvoid.aksara.MainActivity
import com.lxvoid.aksara.R
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.TimeUnit

class AppUpdatePlatformBridge(
    private val application: Application,
    private val activityProvider: () -> Activity?,
    private val onBackgroundDone: ((Boolean) -> Unit)? = null,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "com.lxvoid.aksara/app_updates"
        const val EXTRA_NOTIFICATION_ROUTE = "lxvoid_notification_route"
        const val ROUTE_UPDATES = "updates"
        const val ROUTE_APP_UPDATE = "app_update"

        const val CHANNEL_CHAPTER_UPDATES = "lxvoid_chapter_updates"
        const val CHANNEL_APP_UPDATES = "lxvoid_app_updates"

        const val NOTIF_ID_CHAPTER_UPDATES = 2001
        const val NOTIF_ID_APP_UPDATE = 2002

        const val REQUEST_CODE_POST_NOTIFICATIONS = 4109
        const val UNIQUE_LIBRARY_UPDATE_WORK = "lxvoid_periodic_library_update"

        @Volatile
        private var pendingRoute: String? = null

        fun setPendingRoute(route: String?) {
            if (!route.isNullOrBlank()) {
                pendingRoute = route
            }
        }

        fun consumePendingRoute(): String? {
            val value = pendingRoute
            pendingRoute = null
            return value
        }
    }

    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getAppInfo" -> {
                try {
                    val pm = application.packageManager
                    val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        pm.getPackageInfo(
                            application.packageName,
                            PackageManager.PackageInfoFlags.of(0),
                        )
                    } else {
                        @Suppress("DEPRECATION")
                        pm.getPackageInfo(application.packageName, 0)
                    }
                    result.success(
                        mapOf(
                            "versionName" to (pkgInfo.versionName ?: "1.0.0"),
                            "versionCode" to PackageInfoCompat.getLongVersionCode(pkgInfo),
                            "packageName" to application.packageName,
                            "supportedAbis" to Build.SUPPORTED_ABIS.toList(),
                        ),
                    )
                } catch (e: Exception) {
                    result.error("APP_INFO_ERROR", e.message, null)
                }
            }

            "hasNotificationPermission" -> {
                result.success(hasNotificationPermission())
            }

            "requestNotificationPermission" -> {
                if (hasNotificationPermission()) {
                    result.success(true)
                    return
                }
                val activity = activityProvider()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && activity != null) {
                    pendingPermissionResult?.success(false)
                    pendingPermissionResult = result
                    ActivityCompat.requestPermissions(
                        activity,
                        arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                        REQUEST_CODE_POST_NOTIFICATIONS,
                    )
                } else {
                    result.success(hasNotificationPermission())
                }
            }

            "showChapterUpdateNotification" -> {
                val newChapters = (call.argument<Number>("newChapters") ?: 0).toInt()
                val titles = (call.argument<List<*>>("titles") ?: emptyList<Any>())
                    .mapNotNull { it?.toString()?.trim() }
                    .filter { it.isNotEmpty() }
                val summary = call.argument<String>("summary")?.trim().orEmpty()
                val isEnglish = call.argument<Boolean>("isEnglish") ?: false
                val shown = showChapterUpdateNotification(newChapters, titles, summary, isEnglish)
                result.success(shown)
            }

            "showAppUpdateNotification" -> {
                val version = call.argument<String>("version")?.trim().orEmpty()
                val summary = call.argument<String>("summary")?.trim().orEmpty()
                val isEnglish = call.argument<Boolean>("isEnglish") ?: false
                val shown = showAppUpdateNotification(version, summary, isEnglish)
                result.success(shown)
            }

            "installApk" -> {
                val filePath = call.argument<String>("filePath")?.trim().orEmpty()
                if (filePath.isEmpty()) {
                    result.error("INVALID_ARGS", "filePath wajib diisi", null)
                    return
                }
                result.success(installApk(filePath))
            }

            "scheduleBackgroundLibraryUpdate" -> {
                val intervalHours = (call.argument<Number>("intervalHours") ?: 0).toInt()
                val wifiOnly = call.argument<Boolean>("wifiOnly") ?: true
                val onlyCharging = call.argument<Boolean>("onlyCharging") ?: false
                try {
                    scheduleBackgroundLibraryUpdate(intervalHours, wifiOnly, onlyCharging)
                    result.success(true)
                } catch (e: Exception) {
                    result.error("SCHEDULE_ERROR", e.message, null)
                }
            }

            "consumePendingRoute" -> {
                result.success(consumePendingRoute())
            }

            "completeBackgroundUpdate" -> {
                val ok = call.argument<Boolean>("success") ?: true
                onBackgroundDone?.invoke(ok)
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_CODE_POST_NOTIFICATIONS) return false
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        pendingPermissionResult?.success(granted)
        pendingPermissionResult = null
        return true
    }

    private fun hasNotificationPermission(): Boolean {
        val managerEnabled = NotificationManagerCompat.from(application).areNotificationsEnabled()
        if (!managerEnabled) return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(
                application,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
    }

    private fun ensureNotificationChannels(isEnglish: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = application.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val chapterChannel = NotificationChannel(
            CHANNEL_CHAPTER_UPDATES,
            if (isEnglish) "Chapter Updates" else "Pembaruan Chapter Komik",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = if (isEnglish) {
                "Notifications when new chapters arrive in your library"
            } else {
                "Notifikasi saat ada chapter baru di komik Koleksi kamu"
            }
        }

        val appChannel = NotificationChannel(
            CHANNEL_APP_UPDATES,
            if (isEnglish) "App Updates" else "Pembaruan Aplikasi",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = if (isEnglish) {
                "Notifications when a new version of Lxvoid Aksara is available"
            } else {
                "Notifikasi saat versi baru Lxvoid Aksara tersedia"
            }
        }

        nm.createNotificationChannel(chapterChannel)
        nm.createNotificationChannel(appChannel)
    }

    private fun buildLaunchIntent(route: String, requestCode: Int): PendingIntent {
        val intent = Intent(application, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_NOTIFICATION_ROUTE, route)
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        return PendingIntent.getActivity(application, requestCode, intent, flags)
    }

    @SuppressLint("MissingPermission")
    private fun showChapterUpdateNotification(
        newChapters: Int,
        titles: List<String>,
        summary: String,
        isEnglish: Boolean,
    ): Boolean {
        if (!hasNotificationPermission()) return false
        ensureNotificationChannels(isEnglish)

        val titleText = if (newChapters > 0) {
            if (isEnglish) {
                if (newChapters == 1) "1 new chapter available" else "$newChapters new chapters available"
            } else {
                "$newChapters chapter baru tersedia"
            }
        } else {
            if (isEnglish) "Lxvoid Aksara Library Update" else "Pembaruan Koleksi Lxvoid Aksara"
        }
        val bodyText = when {
            summary.isNotBlank() -> summary
            titles.isNotEmpty() -> titles.take(4).joinToString(", ") +
                if (titles.size > 4) {
                    if (isEnglish) " and ${titles.size - 4} more" else " dan ${titles.size - 4} lainnya"
                } else {
                    ""
                }
            else -> if (isEnglish) {
                "Open the Updates tab to start reading."
            } else {
                "Buka tab Update untuk mulai membaca."
            }
        }

        val builder = NotificationCompat.Builder(application, CHANNEL_CHAPTER_UPDATES)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(titleText)
            .setContentText(bodyText)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setAutoCancel(true)
            .setContentIntent(buildLaunchIntent(ROUTE_UPDATES, 3001))

        if (titles.size > 1) {
            val inbox = NotificationCompat.InboxStyle().setBigContentTitle(titleText)
            titles.take(5).forEach { inbox.addLine(it) }
            if (titles.size > 5) {
                inbox.setSummaryText(
                    if (isEnglish) "+${titles.size - 5} more comics" else "+${titles.size - 5} komik lainnya",
                )
            }
            builder.setStyle(inbox)
        } else {
            builder.setStyle(NotificationCompat.BigTextStyle().bigText(bodyText))
        }

        NotificationManagerCompat.from(application).notify(NOTIF_ID_CHAPTER_UPDATES, builder.build())
        return true
    }

    @SuppressLint("MissingPermission")
    private fun showAppUpdateNotification(
        version: String,
        summary: String,
        isEnglish: Boolean,
    ): Boolean {
        if (!hasNotificationPermission()) return false
        ensureNotificationChannels(isEnglish)

        val titleText = if (version.isNotBlank()) {
            if (isEnglish) "Lxvoid Aksara $version available" else "Lxvoid Aksara $version tersedia"
        } else {
            if (isEnglish) "Lxvoid Aksara update available" else "Pembaruan Lxvoid Aksara tersedia"
        }
        val bodyText = summary.ifBlank {
            if (isEnglish) {
                "Tap to view release notes and download the update."
            } else {
                "Ketuk untuk melihat detail rilis dan mengunduh pembaruan."
            }
        }

        val notification = NotificationCompat.Builder(application, CHANNEL_APP_UPDATES)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(titleText)
            .setContentText(bodyText)
            .setStyle(NotificationCompat.BigTextStyle().bigText(bodyText))
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setAutoCancel(true)
            .setContentIntent(buildLaunchIntent(ROUTE_APP_UPDATE, 3002))
            .build()

        NotificationManagerCompat.from(application).notify(NOTIF_ID_APP_UPDATE, notification)
        return true
    }

    private fun installApk(filePath: String): Map<String, Any> {
        val apkFile = File(filePath)
        if (!apkFile.exists() || apkFile.length() <= 0L) {
            return mapOf("status" to "error", "message" to "File APK tidak ditemukan")
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !application.packageManager.canRequestPackageInstalls()
        ) {
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${application.packageName}"),
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            application.startActivity(settingsIntent)
            return mapOf("status" to "needs_permission")
        }

        val apkUri = FileProvider.getUriForFile(
            application,
            "${application.packageName}.fileprovider",
            apkFile,
        )
        val installIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(apkUri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        application.startActivity(installIntent)
        return mapOf("status" to "launched")
    }

    private fun scheduleBackgroundLibraryUpdate(
        intervalHours: Int,
        wifiOnly: Boolean,
        onlyCharging: Boolean,
    ) {
        val wm = WorkManager.getInstance(application)
        if (intervalHours <= 0) {
            wm.cancelUniqueWork(UNIQUE_LIBRARY_UPDATE_WORK)
            return
        }

        val safeHours = intervalHours.coerceAtLeast(1).toLong()
        val constraints = Constraints.Builder()
            .setRequiredNetworkType(
                if (wifiOnly) NetworkType.UNMETERED else NetworkType.CONNECTED,
            )
            .setRequiresCharging(onlyCharging)
            .build()

        val request = PeriodicWorkRequestBuilder<LibraryUpdateWorker>(
            safeHours,
            TimeUnit.HOURS,
        )
            .setConstraints(constraints)
            .build()

        wm.enqueueUniquePeriodicWork(
            UNIQUE_LIBRARY_UPDATE_WORK,
            ExistingPeriodicWorkPolicy.UPDATE,
            request,
        )
    }
}
