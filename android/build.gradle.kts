// PokeWorld · USUM 导入层 · Godot Android library 工程（root build script）
//
// 版本说明（未在本机实测，见 docs/usum/qa/g2-android.md）：
//   - AGP 8.11.1：支持 compileSdk 36（android-36），要求 Gradle 8.13+、运行 Gradle 的 JDK 17–21。
//   - 本机只有 Android Studio 自带的 JBR 25（javac 25.0.4.1）；Gradle 8.x 不支持用 JDK 25 运行，
//     构建时请把 org.gradle.java.home 指向 JDK 17 或 21（或用 Android Studio 的 Gradle JDK 设置）。
//   - 构建前需按 android/README.md 把与 Godot 版本一致的 godot-lib.aar 放到
//     android/usum-importer/libs/godot-lib.aar（本仓库不提交任何 jar/aar）。
plugins {
    id("com.android.library") version "8.11.1" apply false
}
