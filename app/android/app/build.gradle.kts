import java.io.File
import java.security.KeyStore
import java.security.cert.X509Certificate
import java.util.Base64

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

// Private release-mode testing reuses only the disposable debug certificate.
// Never read inherited key.properties; signing data comes only from the file
// the store build below names.
val localReleaseTest =
    providers.environmentVariable("ALKION_LOCAL_RELEASE_TEST").orNull == "1" &&
        !providers.environmentVariable("ANDROID_USER_HOME").orNull.isNullOrBlank()
// Private profile-mode testing: the dev APK only, signed like debug builds.
val localProfileTest =
    providers.environmentVariable("ALKION_LOCAL_PROFILE_TEST").orNull == "1" &&
        !providers.environmentVariable("ANDROID_USER_HOME").orNull.isNullOrBlank()
require(!(localReleaseTest && localProfileTest)) {
    "Choose one of the local release and local profile test routes"
}

// A one-off synthetic device artifact, never a product flavor or release identity.
val isolatedBodyPreview =
    providers.environmentVariable("ALKION_ISOLATED_BODY_PREVIEW").orNull == "1"
if (isolatedBodyPreview) {
    val requestedTasks = gradle.startParameter.taskNames
    val onlyDebugApk = requestedTasks.size == 1 && requestedTasks.single() in
        setOf("assembleDevDebug", ":app:assembleDevDebug")
    val target = providers.gradleProperty("target").orNull
    val previewTarget = file("../../lib/character_body_preview.dart").canonicalFile
    val resolvedTarget = target?.let {
        val candidate = File(it)
        (if (candidate.isAbsolute) candidate else File(file("../.."), it)).canonicalFile
    }
    val signerHome = providers.environmentVariable("ANDROID_USER_HOME").orNull
    require(
        onlyDebugApk && resolvedTarget == previewTarget && !localReleaseTest &&
            providers.environmentVariable("ALKION_BODY_PREVIEW_OFFLINE").orNull == "1" &&
            !signerHome.isNullOrBlank() && File(signerHome, "debug.keystore").isFile
    ) {
        "Isolated body preview requires only assembleDevDebug, the synthetic preview target, " +
            "offline preview manifest and an existing explicit disposable debug signer"
    }
}

// The store build (README, "Store build"): the signed bundle for a store or the
// signed APK of the same version, supported flavor only. Its two Make targets
// set ALKION_STORE_BUILD to what they make; ALKION_SIGNING_PROPERTIES names the
// signing file. Any mistake stops here, before a task runs.
class SigningKey(val file: File, val storePassword: String, val alias: String, val keyPassword: String)

val storeBuild = providers.environmentVariable("ALKION_STORE_BUILD").orNull?.ifEmpty { null }
val storeTask = when (storeBuild) {
    null -> null
    "bundle" -> "bundleSupportedRelease"
    "apk" -> "assembleSupportedRelease"
    else -> throw GradleException("Store build: ALKION_STORE_BUILD must be bundle or apk")
}

fun refuseStoreBuild(reason: String): Nothing = throw GradleException("Store build: $reason")

/** An existing file named by its full path, outside this repository also behind links. */
fun fileOutsideRepository(path: String, what: String): File {
    val file = File(path)
    if (!file.isAbsolute) refuseStoreBuild("$what must be a full path")
    val repository = file("../../..").canonicalFile
    if (file.toPath().normalize().startsWith(repository.toPath()) ||
        file.canonicalFile.startsWith(repository)
    ) {
        refuseStoreBuild("$what must be outside the repository")
    }
    if (!file.isFile) refuseStoreBuild("$what does not exist: $file")
    return file
}

/**
 * The checked key of one entry group ("app" or "upload") of the signing file.
 * Each line is name=value; the value is taken as written, with no escapes.
 * A message names a line or an entry, never what a line holds.
 */
fun signingKey(group: String): SigningKey {
    val path = providers.environmentVariable("ALKION_SIGNING_PROPERTIES").orNull
    if (path.isNullOrBlank()) {
        refuseStoreBuild("set ALKION_SIGNING_PROPERTIES to the full path of the signing file")
    }
    val names = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
    val known = listOf("app", "upload").flatMap { entry -> names.map { "$entry.$it" } }
    val entries = mutableMapOf<String, String>()
    fileOutsideRepository(path, "the signing file").readLines().forEachIndexed { index, line ->
        if (line.isBlank() || line.startsWith("#")) return@forEachIndexed
        val name = line.substringBefore("=", "").trim()
        if (name !in known) refuseStoreBuild("line ${index + 1} of the signing file is not a known entry")
        if (entries.put(name, line.substringAfter("=").trim()) != null) {
            refuseStoreBuild("the signing file has $name twice")
        }
    }
    val (store, storePassword, alias, keyPassword) = names.map {
        entries["$group.$it"]?.ifEmpty { null }
            ?: refuseStoreBuild("the signing file has no $group.$it")
    }
    val file = fileOutsideRepository(store, "$group.storeFile")
    val keys = try {
        KeyStore.getInstance(file, storePassword.toCharArray())
    } catch (_: Exception) {
        refuseStoreBuild("$group.storePassword does not open $group.storeFile")
    }
    if (!keys.isKeyEntry(alias)) refuseStoreBuild("$group.storeFile has no key named by $group.keyAlias")
    try {
        keys.getKey(alias, keyPassword.toCharArray())
    } catch (_: Exception) {
        refuseStoreBuild("$group.keyPassword does not open the key")
    }
    val owner = (keys.getCertificate(alias) as X509Certificate).subjectX500Principal.name
    if (owner.contains("CN=Android Debug", ignoreCase = true)) {
        refuseStoreBuild("$group.storeFile holds the Android debug certificate")
    }
    return SigningKey(file, storePassword, alias, keyPassword)
}

val storeKey = storeTask?.let { task ->
    if (gradle.startParameter.taskNames.singleOrNull() !in setOf(task, ":app:$task")) {
        refuseStoreBuild("ALKION_STORE_BUILD=$storeBuild runs only $task")
    }
    for (route in listOf(
        "ALKION_LOCAL_RELEASE_TEST", "ALKION_LOCAL_PROFILE_TEST",
        "ALKION_ISOLATED_BODY_PREVIEW", "ALKION_BODY_PREVIEW_OFFLINE",
    )) {
        if (providers.environmentVariable(route).orNull == "1") {
            refuseStoreBuild("unset $route, a private test route")
        }
    }
    // The app of a store has no server address and no test switch of its own.
    if (!providers.environmentVariable("ALKION_SYNC_DEFAULT_SERVER").orNull.isNullOrEmpty()) {
        refuseStoreBuild("unset ALKION_SYNC_DEFAULT_SERVER, the server address stays empty")
    }
    providers.gradleProperty("dart-defines").orNull?.split(",")?.forEach {
        val name = String(Base64.getDecoder().decode(it)).substringBefore("=")
        if (!name.startsWith("FLUTTER_")) refuseStoreBuild("no Dart define is allowed, found $name")
    }
    val main = file("../../lib/main.dart").canonicalFile
    val target = providers.gradleProperty("target").orNull
    if (target != null && file("../..").resolve(target).canonicalFile != main) {
        refuseStoreBuild("the target must be lib/main.dart")
    }
    signingKey(if (storeBuild == "bundle") "upload" else "app")
}

// Built in the same folder after the APK, the bundle lacked the x86_64 compiled
// code: this task called itself up to date although Flutter had added files.
if (storeKey != null) {
    tasks.configureEach {
        if (name == "mergeSupportedReleaseJniLibFolders") outputs.upToDateWhen { false }
    }
}

gradle.taskGraph.whenReady {
    // AGP includes empty lifecycle helpers of the other flavor in a graph.
    val otherFlavor = if (storeTask != null) "Dev" else "Supported"
    if (allTasks.any { it.name.contains("Release", ignoreCase = true) }) {
        val requestedTasks = gradle.startParameter.taskNames
        val onlyDevApk = requestedTasks.size == 1 && requestedTasks.single() in
            setOf("assembleDevRelease", ":app:assembleDevRelease")
        val forbiddenAppTasks = allTasks.filter {
            val emptyVariantPreparation =
                it.name == "pre${otherFlavor}ReleaseBuild" && it.actions.isEmpty()
            it.project == project &&
                it.name.contains("${otherFlavor}Release", ignoreCase = true) &&
                !emptyVariantPreparation
        }
        val allowed = storeKey != null || (localReleaseTest && onlyDevApk)
        if (!allowed || forbiddenAppTasks.isNotEmpty()) {
            throw GradleException(
                "Release tasks require the opt-in local dev APK test route " +
                    "or the store build (build-store-bundle, build-store-apk). " +
                    "Guard: requestedTasks=$requestedTasks, localReleaseTest=$localReleaseTest, " +
                    "onlyDevApk=$onlyDevApk, forbiddenAppTasks=" +
                    forbiddenAppTasks.map { "${it.path} (${it.javaClass.simpleName})" } + "."
            )
        }
    }
    // Profile variant tasks are named after the flavor and build type; the
    // ART profile tasks of other variants contain neither name.
    val profileTasks = allTasks.filter {
        it.project == project &&
            (it.name.contains("DevProfile") || it.name.contains("SupportedProfile"))
    }
    if (profileTasks.isNotEmpty()) {
        val requestedTasks = gradle.startParameter.taskNames
        val onlyDevProfileApk = requestedTasks.size == 1 && requestedTasks.single() in
            setOf("assembleDevProfile", ":app:assembleDevProfile")
        val forbiddenProfileTasks = profileTasks.filter {
            it.name.contains("SupportedProfile") &&
                !(it.name == "preSupportedProfileBuild" && it.actions.isEmpty())
        }
        if (!localProfileTest || !onlyDevProfileApk || forbiddenProfileTasks.isNotEmpty()) {
            throw GradleException(
                "Profile tasks require the opt-in local dev APK profile route. " +
                    "Guard: requestedTasks=$requestedTasks, localProfileTest=$localProfileTest, " +
                    "onlyDevProfileApk=$onlyDevProfileApk, forbiddenProfileTasks=" +
                    forbiddenProfileTasks.map { it.path } + "."
            )
        }
    }
}

android {
    namespace = "dev.animusstudio.alkion"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion
    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    defaultConfig {
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Aggregate body timing log (stage times, frame and message counts
        // only) in release mode: honored only for the opt-in local release
        // test APK, off by default. Debug builds always log it.
        buildConfigField("boolean", "BODY_TIMING", (localReleaseTest &&
            providers.environmentVariable("ALKION_BODY_TIMING").orNull == "1").toString())
        if (localReleaseTest || localProfileTest || storeKey != null) {
            ndk.abiFilters.clear()
            ndk.abiFilters.add("arm64-v8a")
        }
        // A store sends each device its own ABI, so x86_64 (Chromebooks and
        // emulators) costs a phone nothing. No 32-bit ARM: it was never tested.
        if (storeBuild == "bundle") ndk.abiFilters.add("x86_64")
    }
    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }
    if (providers.environmentVariable("ALKION_BODY_PREVIEW_OFFLINE").orNull == "1") {
        sourceSets.getByName("debug").manifest.srcFile("src/bodyPreview/AndroidManifest.xml")
    }
    buildFeatures {
        buildConfig = true
    }
    storeKey?.let { key ->
        signingConfigs.create("store") {
            storeFile = key.file
            storePassword = key.storePassword
            keyAlias = key.alias
            keyPassword = key.keyPassword
        }
    }
    buildTypes {
        getByName("release") {
            if (localReleaseTest) {
                signingConfig = signingConfigs.getByName("debug")
            } else if (storeKey != null) {
                signingConfig = signingConfigs.getByName("store")
            }
        }
        // Created by the Flutter plugin from debug; profile tasks run only on
        // the local profile test route, signed with the disposable debug key.
        getByName("profile") {
            signingConfig = signingConfigs.getByName("debug")
        }
    }
    flavorDimensions += "installation"
    productFlavors {
        create("dev") {
            dimension = "installation"
            applicationId = "dev.animusstudio.alkion.dev"
            manifestPlaceholders["oidcRedirectScheme"] = "dev.animusstudio.alkion.dev"
            if (isolatedBodyPreview) {
                applicationId = "dev.animusstudio.alkion.bodypreview.dev"
                manifestPlaceholders["alkionLabel"] = "Body renderer preview"
            } else {
                manifestPlaceholders["alkionLabel"] = "Alkion Dev"
            }
        }
        create("supported") {
            dimension = "installation"
            applicationId = "com.animusbase.alkion"
            manifestPlaceholders["oidcRedirectScheme"] = "com.animusbase.alkion"
            manifestPlaceholders["alkionLabel"] = "Alkion"
        }
    }
}
kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}
dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
flutter { source = "../.." }
