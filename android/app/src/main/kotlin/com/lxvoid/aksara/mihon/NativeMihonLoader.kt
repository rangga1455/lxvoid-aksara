package com.lxvoid.aksara.mihon

import android.app.Application
import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import dalvik.system.PathClassLoader
import eu.kanade.tachiyomi.network.JavaScriptEngine
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.source.ConfigurableSource
import eu.kanade.tachiyomi.source.Source
import eu.kanade.tachiyomi.source.SourceFactory
import eu.kanade.tachiyomi.source.online.HttpSource
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.json.Json
import kotlinx.serialization.protobuf.ProtoBuf
import org.json.JSONObject
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.InjektScope
import uy.kohesive.injekt.api.SimpleInjektRegistrar
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

data class LoadedSourceRecord(
    val sourceId: String,
    val pkgName: String,
    val source: Source,
    val isNsfw: Boolean,
    val versionName: String,
)

/**
 * Private on-device Mihon/Tachiyomi `.apk` extension loader for Android.
 *
 * - Stores extension APKs privately inside `filesDir/mihon_extensions/` (no
 *   system "Install Unknown Apps" permission or popup required).
 * - Strictly complies with Android 14+ (API 34+) Dynamic Code Loading rules by
 *   writing versioned APK files and marking them `setReadOnly()` before passing
 *   them to `PathClassLoader`.
 * - Auto-reloads all persisted extensions on cold start.
 */
object NativeMihonLoader {
    private const val TAG = "NativeMihonLoader"
    private const val EXT_DIR_NAME = "mihon_extensions"
    private const val INDEX_FILE_NAME = "extensions_index.json"
    private const val MAX_APK_BYTES = 50 * 1024 * 1024

    private val initialized = AtomicBoolean(false)
    private val indexLock = Any()
    private val preloadDone = CompletableDeferred<Unit>()
    private val loaderScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private lateinit var appContext: Application
    lateinit var networkHelper: NetworkHelper
        private set

    private val sourcesById = ConcurrentHashMap<String, LoadedSourceRecord>()
    private val pkgToSourceIds = ConcurrentHashMap<String, List<String>>()

    @OptIn(ExperimentalSerializationApi::class)
    fun ensureInitialized(application: Application) {
        if (!initialized.compareAndSet(false, true)) return
        appContext = application
        networkHelper = NetworkHelper(application)

        val registrar = SimpleInjektRegistrar().apply {
            addSingleton<Application>(application)
            addSingleton<Context>(application)
            addSingleton(networkHelper)
            addSingletonFactory { JavaScriptEngine(application) }
            addSingleton(
                Json {
                    ignoreUnknownKeys = true
                    explicitNulls = false
                    isLenient = true
                },
            )
            addSingleton(ProtoBuf)
        }
        Injekt = InjektScope(registrar)

        loaderScope.launch {
            try {
                reloadAllPersistedExtensions()
            } finally {
                preloadDone.complete(Unit)
            }
        }
    }

    suspend fun awaitReady() {
        preloadDone.await()
    }

    fun getApplication(): Application = appContext

    fun getSource(sourceId: String): Source? = sourcesById[sourceId]?.source

    fun getSourceRecord(sourceId: String): LoadedSourceRecord? = sourcesById[sourceId]

    fun listLoadedSources(): List<Map<String, Any?>> =
        sourcesById.values.map { recordToMap(it) }

    fun updateNetworkConfig(dohProvider: String?, userAgent: String?) {
        if (!initialized.get()) return
        if (!dohProvider.isNullOrBlank()) {
            networkHelper.updateDohProvider(dohProvider)
        }
        networkHelper.updateUserAgent(userAgent)
    }

    /**
     * Installs (or updates) a Mihon `.apk` extension privately inside app
     * storage and returns metadata for every `Source` provided by the package.
     */
    fun installExtensionApk(
        requestedPkgName: String,
        apkBytes: ByteArray,
    ): List<Map<String, Any?>> {
        if (apkBytes.size < 4 ||
            apkBytes[0] != 0x50.toByte() ||
            apkBytes[1] != 0x4B.toByte()
        ) {
            throw IllegalArgumentException("File ekstensi bukan arsip APK yang valid.")
        }
        if (apkBytes.size > MAX_APK_BYTES) {
            throw IllegalArgumentException("Ukuran APK ekstensi melebihi batas 50 MB.")
        }

        val extDir = extensionDir()
        val safePkg = sanitizePackageName(requestedPkgName)
        val digestHex = sha256Short(apkBytes)
        val apkFile = File(extDir, "${safePkg}_$digestHex.apk")

        // Android 14+ DCL rule: write to a fresh file, flush, close, then mark
        // strictly read-only BEFORE ever opening with PathClassLoader.
        if (apkFile.exists()) {
            apkFile.setWritable(true)
            apkFile.delete()
        }
        apkFile.outputStream().use { out ->
            out.write(apkBytes)
            out.flush()
        }
        val readOnlyOk = apkFile.setReadOnly()
        if (!readOnlyOk) {
            Log.w(TAG, "setReadOnly() returned false for ${apkFile.name}")
        }

        val loaded = try {
            loadApkFile(apkFile, fallbackPkgName = requestedPkgName)
        } catch (t: Throwable) {
            apkFile.setWritable(true)
            apkFile.delete()
            throw t
        }

        val resolvedPkg = loaded.firstOrNull()?.pkgName ?: requestedPkgName
        registerLoadedPackage(resolvedPkg, loaded)

        // Update index & clean up older APK files for the same package
        synchronized(indexLock) {
            val idx = readIndexLocked()
            val previousFileName = idx.optString(resolvedPkg, "")
            idx.put(resolvedPkg, apkFile.name)
            if (requestedPkgName != resolvedPkg) {
                idx.remove(requestedPkgName)
            }
            writeIndexLocked(idx)

            if (previousFileName.isNotEmpty() && previousFileName != apkFile.name) {
                val oldFile = File(extDir, previousFileName)
                if (oldFile.exists()) {
                    oldFile.setWritable(true)
                    oldFile.delete()
                }
            }
        }

        return loaded.map { recordToMap(it) }
    }

    fun uninstallExtension(pkgName: String) {
        val oldIds = pkgToSourceIds.remove(pkgName).orEmpty()
        for (id in oldIds) {
            sourcesById.remove(id)
        }
        // Also remove any lingering records matching pkgName
        val matching = sourcesById.values.filter { it.pkgName == pkgName }.map { it.sourceId }
        for (id in matching) {
            sourcesById.remove(id)
        }

        synchronized(indexLock) {
            val idx = readIndexLocked()
            val fileName = idx.optString(pkgName, "")
            idx.remove(pkgName)
            writeIndexLocked(idx)
            if (fileName.isNotEmpty()) {
                val file = File(extensionDir(), fileName)
                if (file.exists()) {
                    file.setWritable(true)
                    file.delete()
                }
            }
        }
    }

    private fun reloadAllPersistedExtensions() {
        val entries = synchronized(indexLock) {
            val idx = readIndexLocked()
            val list = mutableListOf<Pair<String, String>>()
            val keys = idx.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                val fileName = idx.optString(k, "")
                if (fileName.isNotEmpty()) {
                    list.add(k to fileName)
                }
            }
            list
        }

        val dir = extensionDir()
        for ((pkgName, fileName) in entries) {
            val apkFile = File(dir, fileName)
            if (!apkFile.exists()) continue
            try {
                // Ensure read-only before loading on Android 14+
                if (apkFile.canWrite()) {
                    apkFile.setReadOnly()
                }
                val loaded = loadApkFile(apkFile, fallbackPkgName = pkgName)
                registerLoadedPackage(pkgName, loaded)
            } catch (t: Throwable) {
                Log.e(TAG, "Failed to reload persisted extension $pkgName (${apkFile.name})", t)
            }
        }
    }

    private fun registerLoadedPackage(pkgName: String, records: List<LoadedSourceRecord>) {
        val previous = pkgToSourceIds.remove(pkgName).orEmpty()
        for (id in previous) {
            sourcesById.remove(id)
        }
        val newIds = mutableListOf<String>()
        for (rec in records) {
            sourcesById[rec.sourceId] = rec
            newIds.add(rec.sourceId)
        }
        pkgToSourceIds[pkgName] = newIds
    }

    private fun loadApkFile(
        apkFile: File,
        fallbackPkgName: String,
    ): List<LoadedSourceRecord> {
        val pkgInfo = getPackageArchiveInfoCompat(apkFile.absolutePath)
            ?: throw IllegalStateException(
                "Gagal membaca AndroidManifest.xml dari APK ${apkFile.name}.",
            )

        val pkgName = pkgInfo.packageName.takeIf { it.isNotBlank() } ?: fallbackPkgName
        val versionName = pkgInfo.versionName?.takeIf { it.isNotBlank() } ?: "1.0"
        val metaData = pkgInfo.applicationInfo?.metaData

        val rawClassNames = metaData?.getString("tachiyomi.extension.class")?.trim().orEmpty()
        val isNsfw = run {
            val nsfwInt = metaData?.getInt("tachiyomi.extension.nsfw", -1) ?: -1
            val nsfwStr = metaData?.getString("tachiyomi.extension.nsfw")?.trim()
            val cwInt = metaData?.getInt("tachiyomix.contentWarning", 0) ?: 0
            nsfwInt == 1 || nsfwStr == "1" || cwInt >= 1
        }

        val classNames = if (rawClassNames.isNotEmpty()) {
            rawClassNames.split(";").map { raw ->
                val trimmed = raw.trim()
                if (trimmed.startsWith(".")) pkgName + trimmed else trimmed
            }.filter { it.isNotEmpty() }
        } else {
            listOf("keiyoushi.source.Generated")
        }

        val classLoader = PathClassLoader(apkFile.absolutePath, null, appContext.classLoader)
        val instantiatedSources = mutableListOf<Source>()

        for (className in classNames) {
            val loadedObj = try {
                val clazz = Class.forName(className, false, classLoader)
                val ctor = clazz.getDeclaredConstructor()
                ctor.isAccessible = true
                ctor.newInstance()
            } catch (t: Throwable) {
                throw IllegalStateException(
                    "Gagal memuat kelas ekstensi $className: ${t.javaClass.simpleName}: ${t.message}",
                    t,
                )
            }

            when (loadedObj) {
                is Source -> instantiatedSources.add(loadedObj)
                is SourceFactory -> instantiatedSources.addAll(loadedObj.createSources())
                else -> throw IllegalStateException(
                    "Kelas $className bukan Source atau SourceFactory Mihon yang valid.",
                )
            }
        }

        if (instantiatedSources.isEmpty()) {
            throw IllegalStateException("Ekstensi $pkgName tidak menghasilkan source aktif.")
        }

        return instantiatedSources.map { src ->
            LoadedSourceRecord(
                sourceId = src.id.toString(),
                pkgName = pkgName,
                source = src,
                isNsfw = isNsfw,
                versionName = versionName,
            )
        }
    }

    @Suppress("DEPRECATION")
    private fun getPackageArchiveInfoCompat(apkPath: String): PackageInfo? {
        val pm = appContext.packageManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getPackageArchiveInfo(
                apkPath,
                PackageManager.PackageInfoFlags.of(PackageManager.GET_META_DATA.toLong()),
            )
        } else {
            pm.getPackageArchiveInfo(apkPath, PackageManager.GET_META_DATA)
        }
    }

    private fun recordToMap(rec: LoadedSourceRecord): Map<String, Any?> {
        val src = rec.source
        val http = src as? HttpSource
        return mapOf(
            "id" to rec.sourceId,
            "name" to src.name,
            "displayName" to "${src.name} (${src.lang.uppercase()})",
            "lang" to src.lang,
            "baseUrl" to (http?.baseUrl ?: ""),
            "supportsLatest" to src.supportsLatest,
            "isNsfw" to rec.isNsfw,
            "isConfigurable" to (src is ConfigurableSource),
            "pkgName" to rec.pkgName,
            "version" to rec.versionName,
        )
    }

    private fun extensionDir(): File {
        val dir = File(appContext.filesDir, EXT_DIR_NAME)
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    private fun indexFile(): File = File(extensionDir(), INDEX_FILE_NAME)

    private fun readIndexLocked(): JSONObject {
        val f = indexFile()
        if (!f.exists()) return JSONObject()
        return runCatching { JSONObject(f.readText()) }.getOrElse { JSONObject() }
    }

    private fun writeIndexLocked(obj: JSONObject) {
        val f = indexFile()
        f.writeText(obj.toString())
    }

    private fun sanitizePackageName(pkg: String): String {
        val cleaned = pkg.replace(Regex("[^A-Za-z0-9._-]"), "_")
        return cleaned.ifEmpty { "ext" }.take(96)
    }

    private fun sha256Short(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        return digest.take(6).joinToString("") { "%02x".format(it) }
    }
}
