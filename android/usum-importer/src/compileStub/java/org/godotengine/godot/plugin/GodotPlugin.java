package org.godotengine.godot.plugin;

import android.app.Activity;
import android.content.Intent;

import org.godotengine.godot.Godot;

// ============================================================================
// COMPILE STUB — 仅用于无 godot-lib.aar 时的 javac 编译检查，不随 AAR 发布，
// 也不参与真实 Gradle 构建（src/compileStub 不是 main 的 sourceSet）。
//
// 真实类型（Godot 4.x Android 插件 v2，见 godot-lib.aar / 官方文档）：
//   org.godotengine.godot.plugin.GodotPlugin  (abstract)
//     - public GodotPlugin(Godot godot)   ← Godot 4.x 构造函数
//     - public abstract String getPluginName()
//     - public Activity getActivity()
//     - public void onMainActivityResult(int requestCode, int resultCode, Intent data)
//     - protected void onGodotSetupCompleted() / onGodotMainLoopStarted()（本插件未重写，避免可见性差异）
//
// 下面的签名按公开文档抄录，仅保证插件源码能通过类型检查；真实 API 以 godot-lib.aar 为准。
// ============================================================================

/** 桩：Godot 4 GodotPlugin 的最小公开接口。 */
public abstract class GodotPlugin {

    public GodotPlugin(Godot godot) {
    }

    /** 插件名（GDScript 侧经 Engine.get_singleton(名字) 访问）。 */
    public abstract String getPluginName();

    /** 当前 Activity；在 Godot 就绪前可能为 null。 */
    public Activity getActivity() {
        return null;
    }

    /** GodotActivity 转发过来的 startActivityForResult 结果。 */
    public void onMainActivityResult(int requestCode, int resultCode, Intent data) {
    }
}
