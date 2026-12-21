import java.io.File
import java.net.URI
import java.util.Base64

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

// Private release-mode testing reuses only the disposable debug certificate.
// Never read inherited key.properties or production signing files.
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

// Browser callback is disabled unless the optional connection build opts in.
val animusEnabled = providers.environmentVariable("ALKION_ANIMUS_NATIVE").orNull == "1"
// The new sync connection (plan 2026-12-21-sync-connection, D2/D7): with
// ALKION_SYNC=1 the build may reach a server address typed at run time, also
// over plain HTTP, in every mode. Off, nothing below changes. It never
// combines with the build-time Animus connection or its private HTTP routes.
val syncEnabled = providers.environmentVariable("ALKION_SYNC").orNull == "1"
require(!syncEnabled || (!animusEnabled &&
    providers.environmentVariable("ALKION_ANIMUS_PRIVATE_HTTP").orNull != "1" &&
    providers.environmentVariable("ALKION_ANIMUS_LOOPBACK_HTTP").orNull != "1")) {
    "ALKION_SYNC=1 cannot be combined with the Animus connection options"
}
val animusLoopbackHttp =
    providers.environmentVariable("ALKION_ANIMUS_LOOPBACK_HTTP").orNull == "1"
if (animusLoopbackHttp) {
    require(animusEnabled && gradle.startParameter.taskNames.all {
        it == "assembleDevDebug" || it == ":app:assembleDevDebug"
    }) { "Animus loopback HTTP is available only in explicit dev/debug connection builds" }
}

// Both compiler setup and native build must explicitly select this debug policy.
// Decode only setup locators; never print Dart-define values in errors.
val animusPrivateHttp = providers.environmentVariable("ALKION_ANIMUS_PRIVATE_HTTP").orNull == "1"
val connectionDefines = try {
    val pairs = providers.gradleProperty("dart-defines").orNull.orEmpty()
        .split(',').filter { it.isNotEmpty() }.map {
            String(Base64.getDecoder().decode(it), Charsets.UTF_8).split('=', limit = 2)
        }.filter { it.size == 2 && it[0].startsWith("ALKION_ANIMUS_") }
    require(pairs.map { it[0] }.toSet().size == pairs.size)
    pairs.associate { it[0] to it[1] }
} catch (_: Exception) {
    throw GradleException("Invalid connection build setup")
}
val privateHttpDart = connectionDefines["ALKION_ANIMUS_ALLOW_PRIVATE_HTTP"] == "true"
val privateHttpResources = file("../../build/private-animus-http/res")
if (animusPrivateHttp || privateHttpDart) {
    val tasks = gradle.startParameter.taskNames
    require(animusPrivateHttp && privateHttpDart && animusEnabled && !animusLoopbackHttp &&
        !localReleaseTest && tasks.size == 1 && tasks.single() in
        setOf("assembleDevDebug", ":app:assembleDevDebug")) {
        "Private HTTP requires matching setup and only the explicit Dev/debug APK task"
    }
    require(connectionDefines["ALKION_ANIMUS_ENABLED"] == "true" &&
        connectionDefines["ALKION_ANIMUS_ALLOW_LOOPBACK_HTTP"] != "true" &&
        connectionDefines["ALKION_ANIMUS_ENROLLMENT_FLOW"].isNullOrEmpty() &&
        connectionDefines["ALKION_ANIMUS_REDIRECT_URI"] == "dev.animusstudio.alkion.dev:/oauth2redirect") {
        "Private HTTP connection setup is incomplete or incompatible"
    }
    fun privateHost(key: String, issuer: Boolean): String {
        val text = connectionDefines[key] ?: throw GradleException("Missing connection origin")
        val uri = try { URI(text) } catch (_: Exception) { throw GradleException("Invalid connection origin") }
        val host = uri.host.orEmpty()
        val hostPattern = Regex("^[a-z0-9]+(?:[.-][a-z0-9-]+)*$")
        require(uri.scheme == "http" && hostPattern.matches(host) && uri.rawUserInfo == null &&
            uri.rawQuery == null && uri.rawFragment == null && uri.port in -1..65535 && uri.port != 0 &&
            uri.rawAuthority == host + (if (uri.port == -1) "" else ":${uri.port}") &&
            (if (issuer) Regex("^/application/o/[A-Za-z0-9_-]+/$").matches(uri.rawPath.orEmpty())
             else uri.rawPath.isNullOrEmpty() || uri.rawPath == "/")) {
            "Invalid private HTTP connection origin"
        }
        return host
    }
    val hosts = setOf(privateHost("ALKION_ANIMUS_API_ORIGIN", false),
        privateHost("ALKION_ANIMUS_ISSUER", true))
    val xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n" +
        "<network-security-config><base-config cleartextTrafficPermitted=\"false\"/>" +
        "<domain-config cleartextTrafficPermitted=\"true\">" +
        hosts.joinToString("") { "<domain includeSubdomains=\"false\">$it</domain>" } +
        "</domain-config></network-security-config>\n"
    val output = File(privateHttpResources, "xml/animus_private_http_network_security_config.xml")
    output.parentFile.mkdirs()
    output.writeText(xml)
}

// A one-off synthetic device artifact, never a product flavor or release identity.
val isolatedBodyPreview =
    providers.environmentVariable("ALKION_ISOLATED_BODY_PREVIEW").orNull == "1"
require(!animusEnabled || (!isolatedBodyPreview &&
    providers.environmentVariable("ALKION_BODY_PREVIEW_OFFLINE").orNull != "1")) {
    "An offline preview cannot enable an Animus connection"
}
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

gradle.taskGraph.whenReady {
    if (allTasks.any { it.name.contains("Release", ignoreCase = true) }) {
        val requestedTasks = gradle.startParameter.taskNames
        val onlyDevApk = requestedTasks.size == 1 && requestedTasks.single() in
            setOf("assembleDevRelease", ":app:assembleDevRelease")
        val forbiddenAppTasks = allTasks.filter {
            // AGP includes this empty lifecycle helper in the dev APK graph.
            val emptyVariantPreparation =
                it.name == "preSupportedReleaseBuild" && it.actions.isEmpty()
            it.project == project &&
                it.name.contains("SupportedRelease", ignoreCase = true) &&
                !emptyVariantPreparation
        }
        if (!localReleaseTest || !onlyDevApk || forbiddenAppTasks.isNotEmpty()) {
            throw GradleException(
                "Release tasks require the opt-in local dev APK test route; " +
                    "production signing and bundles remain unavailable. " +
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
        applicationId = "dev.animusstudio.alkion"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["oidcRedirectScheme"] = "dev.animusstudio.alkion"
        manifestPlaceholders["alkionAnimusEnabled"] = (animusEnabled || syncEnabled).toString()
        // Aggregate body timing log (stage times, frame and message counts
        // only) in release mode: honored only for the opt-in local release
        // test APK, off by default. Debug builds always log it.
        buildConfigField("boolean", "BODY_TIMING", (localReleaseTest &&
            providers.environmentVariable("ALKION_BODY_TIMING").orNull == "1").toString())
        manifestPlaceholders["alkionNetworkSecurityConfig"] = when {
            syncEnabled -> "@xml/sync_network_security_config"
            animusPrivateHttp -> "@xml/animus_private_http_network_security_config"
            animusLoopbackHttp -> "@xml/animus_loopback_network_security_config"
            else -> "@xml/network_security_config"
        }
        if (localReleaseTest || localProfileTest) {
            ndk.abiFilters.clear()
            ndk.abiFilters.add("arm64-v8a")
        }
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
    // Generated private inputs are included only by explicit local build opt-in.
    // Default/public builds contain the generic runtime and truthful absent-art UI.
    if (providers.environmentVariable("ALKION_PRIVATE_BODY_ASSETS").orNull == "1") {
        val bodyAssets = file("../../build/private-character-body/assets")
        require(File(bodyAssets, "body_models/staged.json").isFile) {
            "Stage explicit private body assets before enabling ALKION_PRIVATE_BODY_ASSETS"
        }
        sourceSets.getByName("main").assets.srcDir(bodyAssets)
    }
    buildFeatures {
        buildConfig = true
    }
    buildTypes {
        getByName("release") {
            if (localReleaseTest) {
                signingConfig = signingConfigs.getByName("debug")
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
            applicationIdSuffix = ".dev"
            manifestPlaceholders["oidcRedirectScheme"] = "dev.animusstudio.alkion.dev"
            if (isolatedBodyPreview) {
                applicationId = "dev.animusstudio.alkion.bodypreview"
                manifestPlaceholders["alkionLabel"] = "Body renderer preview"
            } else {
                manifestPlaceholders["alkionLabel"] = "Alkion Dev"
            }
        }
        create("supported") {
            dimension = "installation"
            manifestPlaceholders["alkionLabel"] = "Alkion"
        }
    }
    if (animusPrivateHttp) {
        sourceSets.getByName("dev").res.srcDir(privateHttpResources)
    }
    if (syncEnabled) {
        // INTERNET, cleartext and its network security config; all build types.
        for (flavor in listOf("dev", "supported")) {
            sourceSets.getByName(flavor).manifest.srcFile("src/syncConnection/AndroidManifest.xml")
            sourceSets.getByName(flavor).res.srcDir("src/syncConnection/res")
        }
    }
    if (animusEnabled) {
        sourceSets.getByName("dev").manifest.srcFile("src/animusConnection/AndroidManifest.xml")
        sourceSets.getByName("supported").manifest.srcFile("src/animusConnection/AndroidManifest.xml")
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
