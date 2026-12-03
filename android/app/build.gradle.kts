plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.compose.compiler)
}

// Same release identity as the other Cornerstone phone apps.
val keystorePath = System.getenv("KBP_RELEASE_KEYSTORE_PATH")
val keystorePassword = System.getenv("KBP_RELEASE_KEYSTORE_PASSWORD")
val keyAliasName = System.getenv("KBP_RELEASE_KEY_ALIAS")
val keyPasswordValue = System.getenv("KBP_RELEASE_KEY_PASSWORD")
val releaseSigningReady = listOf(keystorePath, keystorePassword, keyAliasName, keyPasswordValue).all { !it.isNullOrBlank() }

android {
    namespace = "com.cornerstone.dictation"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.cornerstone.dictation"
        minSdk = 24
        targetSdk = 36
        versionCode = 1
        versionName = "1.0.0"
    }
    signingConfigs {
        create("release") {
            if (releaseSigningReady) {
                storeFile = file(keystorePath!!)
                storePassword = keystorePassword!!
                keyAlias = keyAliasName!!
                keyPassword = keyPasswordValue!!
            }
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            if (releaseSigningReady) signingConfig = signingConfigs.getByName("release")
        }
    }
    buildFeatures { compose = true }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_11; targetCompatibility = JavaVersion.VERSION_11 }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.material3)
    implementation(libs.okhttp)
    testImplementation(libs.junit)
    testImplementation(libs.okhttp.mockwebserver)
    testImplementation(libs.json)
}
