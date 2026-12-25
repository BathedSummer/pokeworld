// PokeWorld · USUM 导入层 · :usum-importer 模块（Godot Android library 插件）
//
// 未实测（本机无 gradle / 无 godot-lib.aar / services.gradle.org 不可达），详见 docs/usum/qa/g2-android.md。
//
// 源码集：
//   src/main/java          Android 插件 / 导入任务 / SAF 辅助（本模块交付物）
//   ../java/importer/usum-core/src/main/java   usum-core（只读引用，不复制）
//   src/test/java          纯 JDK 单测（compile-check.ps1 会用 javac 直接跑，不依赖 JUnit）
//   src/compileStub/java   仅 compile-check.ps1 使用的 Godot API 桩 —— 不在任何 Gradle sourceSet 里，不进 AAR
plugins {
    id("com.android.library")
}

// 允许用 flatDir 解析本地 godot-lib.aar（见下方依赖的备选写法）
repositories {
    flatDir {
        dirs("libs")
    }
}

android {
    namespace = "pokeworld.android.usum"
    compileSdk = 36
    // buildToolsVersion 不固定，让 AGP 选择已安装的版本（本机有 36.0.0 / 37.0.0）

    defaultConfig {
        // SAF ACTION_OPEN_DOCUMENT / takePersistableUriPermission 在 API 19+，minSdk 26 足够宽松
        minSdk = 26
        // library 模块不写 targetSdk（由宿主 app 决定）；导出时 Godot 模板的 targetSdk 须 >= 36 才会用到本模块的 compileSdk
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs(
                "src/main/java",
                // usum-core：与 java/importer 共用同一份源码（路径相对 android/ 根，即 rootProject）
                rootProject.file("../java/importer/usum-core/src/main/java")
            )
        }
    }

    buildFeatures {
        buildConfig = false
    }
}

dependencies {
    // Godot 4.x Android 插件 API：GodotPlugin / @UsedByGodot / Godot。
    // 宿主 app（Godot 导出的 APK）在运行时已包含这些类，所以用 compileOnly，不打进 AAR。
    //
    // 主写法：把与导出模板同版本的 godot-lib.aar 放到 android/usum-importer/libs/godot-lib.aar
    // （来源：Godot 导出模板目录下的 android_source.zip / godot-lib.<version>.<mono|template_release>.aar，
    //  详见 android/README.md）。本仓库不提交该文件。
    compileOnly(files("libs/godot-lib.aar"))

    // 备选 A：若 AGP 拒绝本地 .aar 的直接文件依赖，改用 flatDir 写法（上面的 repositories 已配好）：
    // compileOnly(name = "godot-lib", ext = "aar")
    //
    // 备选 B：gradle 能访问 Maven Central / 镜像时，可用官方构件（版本号须与导出模板一致）：
    // compileOnly("org.godotengine:godot:4.8.0.stable")
}
