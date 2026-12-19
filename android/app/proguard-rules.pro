# Keep Mihon/Tachiyomi extension runtime API intact if R8/ProGuard minification
# is ever enabled, because dynamically loaded .apk extensions bind to these
# packages reflectively at runtime.
-keep class eu.kanade.tachiyomi.** { *; }
-keep interface eu.kanade.tachiyomi.** { *; }
-keep class uy.kohesive.injekt.** { *; }
-keep interface uy.kohesive.injekt.** { *; }
-keep class okhttp3.** { *; }
-keep interface okhttp3.** { *; }
-keep class okio.** { *; }
-keep interface okio.** { *; }
-keep class org.jsoup.** { *; }
-keep class rx.** { *; }
-keep interface rx.** { *; }
-keep class kotlinx.serialization.** { *; }
-keep interface kotlinx.serialization.** { *; }
-keep class kotlinx.coroutines.** { *; }
-keep interface kotlinx.coroutines.** { *; }
-keep class androidx.preference.** { *; }
-keep class com.lxvoid.aksara.mihon.** { *; }

-dontwarn org.conscrypt.**
-dontwarn org.bouncycastle.**
-dontwarn org.openjsse.**
-dontwarn okhttp3.internal.platform.**
-dontwarn rx.internal.util.unsafe.**
