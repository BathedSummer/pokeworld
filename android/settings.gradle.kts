// PokeWorld · USUM 导入层 · Godot Android library 工程（Gradle settings）
//
// 说明：本工程只含一个 module（usum-importer）。usum-core 不是独立 module，
// 而是由 usum-importer/build.gradle.kts 以 source set 方式只读引用
// ../java/importer/usum-core/src/main/java（单一事实来源，不复制源码、不提交 jar）。
//
// 现状（见 docs/usum/qa/g2-android.md）：本机没有 gradle，本文件未实际执行过。

pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "pokeworld-usum-importer"

include(":usum-importer")
