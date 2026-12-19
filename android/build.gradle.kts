allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// Some Flutter plugins (e.g. flutter_avif_android) pin Java to 11 but leave the
// Kotlin JVM target unset, so Kotlin follows the build JDK and Gradle fails its
// JVM-target consistency check. Align each Kotlin compile task with the Java
// target of the same variant. Must be registered before evaluationDependsOn.
subprojects {
    afterEvaluate {
        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinJvmCompile>().configureEach {
            val javaTask = project.tasks.findByName(
                name.replace("Kotlin", "JavaWithJavac"),
            ) as? JavaCompile
            val javaTarget = javaTask?.targetCompatibility ?: return@configureEach
            compilerOptions.jvmTarget.set(
                org.jetbrains.kotlin.gradle.dsl.JvmTarget.fromTarget(javaTarget),
            )
        }
    }
}

// flutter_avif_android ships the same FlutterAvifPlugin class twice (a .java
// and a .kt copy). Older builds only compiled the Java one; now that Kotlin is
// applied to every plugin module both compile and clash ("Redeclaration").
// Keep the Java implementation, as before. It also still pins compileSdk 31,
// below the API 34 its AndroidX dependencies require, so raise it (compileSdk
// only affects which APIs it compiles against, not runtime behaviour).
subprojects {
    if (name == "flutter_avif_android") {
        afterEvaluate {
            extensions.configure<com.android.build.gradle.LibraryExtension>("android") {
                compileSdk = 36
            }
            tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinJvmCompile>().configureEach {
                (this as PatternFilterable).exclude("**/flutter_avif/FlutterAvifPlugin.kt")
            }
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
