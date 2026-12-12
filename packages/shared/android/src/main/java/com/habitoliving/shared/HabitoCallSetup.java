package com.habitoliving.shared;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.ActivityManager;
import android.content.ActivityNotFoundException;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.os.PowerManager;
import android.provider.Settings;
import android.util.Log;
import android.view.WindowManager;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import java.util.HashMap;
import java.util.Locale;
import java.util.Map;

import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Channel "habito/call_setup": what the first-run call setup screen (CallReadiness in Dart)
 * cannot do with permission_handler / flutter_callkit_incoming alone.
 *
 * - Battery: whether the app is exempt from battery optimisation (Doze / App Standby) and not
 *   "Restricted" by the user, and the system dialog / settings page to exempt it. Without the
 *   exemption many phones delay or drop the high-priority FCM message that rings a call while
 *   the app is closed.
 * - Auto-start: Xiaomi, OPPO, realme, OnePlus, vivo, iQOO, Huawei, Honor, ASUS and others block
 *   a swiped-away app from being started by FCM until the user allows "Auto-start" / "Background
 *   start" for it. There is no API to read that switch, so the screen opens the vendor page and
 *   the person confirms.
 * - Lock screen: lets the app's call screen show over the lock screen while a call is live
 *   (an answered call opens the app, which would otherwise wait behind the PIN).
 */
final class HabitoCallSetup implements MethodChannel.MethodCallHandler {
    private static final String TAG = "HabitoCallSetup";

    private final Context context;
    @Nullable
    private Activity activity;

    HabitoCallSetup(@NonNull Context context) {
        this.context = context.getApplicationContext();
    }

    void setActivity(@Nullable Activity activity) {
        this.activity = activity;
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        try {
            switch (call.method) {
                case "deviceInfo":
                    result.success(deviceInfo());
                    break;
                case "isIgnoringBatteryOptimizations":
                    result.success(isIgnoringBatteryOptimizations());
                    break;
                case "isBackgroundRestricted":
                    result.success(isBackgroundRestricted());
                    break;
                case "requestIgnoreBatteryOptimizations":
                    result.success(requestIgnoreBatteryOptimizations());
                    break;
                case "openBatterySettings":
                    result.success(openBatterySettings());
                    break;
                case "hasAutostartSettings":
                    result.success(autostartIntents().length > 0);
                    break;
                case "openAutostartSettings":
                    result.success(openAutostartSettings());
                    break;
                case "openNotificationSettings":
                    result.success(openNotificationSettings());
                    break;
                case "openAppSettings":
                    result.success(openAppDetails());
                    break;
                case "setShowWhenLocked":
                    Boolean on = call.argument("on");
                    result.success(setShowWhenLocked(on != null && on));
                    break;
                default:
                    result.notImplemented();
            }
        } catch (Exception e) {
            Log.w(TAG, call.method + " failed", e);
            result.error("call_setup_failed", e.getMessage(), null);
        }
    }

    private Map<String, Object> deviceInfo() {
        Map<String, Object> info = new HashMap<>();
        info.put("manufacturer", Build.MANUFACTURER == null ? "" : Build.MANUFACTURER.toLowerCase(Locale.ROOT));
        info.put("brand", Build.BRAND == null ? "" : Build.BRAND.toLowerCase(Locale.ROOT));
        info.put("model", Build.MODEL == null ? "" : Build.MODEL);
        info.put("sdkInt", Build.VERSION.SDK_INT);
        return info;
    }

    // ------------------------------------------------------------------ battery

    private boolean isIgnoringBatteryOptimizations() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true;
        PowerManager pm = (PowerManager) context.getSystemService(Context.POWER_SERVICE);
        return pm == null || pm.isIgnoringBatteryOptimizations(context.getPackageName());
    }

    /** Android 9+: the person set Battery to "Restricted" for this app (FCM can't start it). */
    private boolean isBackgroundRestricted() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return false;
        ActivityManager am = (ActivityManager) context.getSystemService(Context.ACTIVITY_SERVICE);
        return am != null && am.isBackgroundRestricted();
    }

    /**
     * The system "Let app always run in background?" dialog. Needs
     * REQUEST_IGNORE_BATTERY_OPTIMIZATIONS in the manifest (this plugin declares it); falls back
     * to the list of apps in battery settings, then to the app's info page.
     */
    @SuppressLint("BatteryLife")
    private boolean requestIgnoreBatteryOptimizations() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false;
        if (isIgnoringBatteryOptimizations() && !isBackgroundRestricted()) return true;
        if (!isIgnoringBatteryOptimizations()) {
            Intent ask = new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:" + context.getPackageName()));
            if (start(ask)) return true;
        }
        return openBatterySettings();
    }

    /**
     * "Restricted" (Android 9+) can only be lifted on the app's own battery page, which lives
     * under App info; the battery optimisation list is the next best thing.
     */
    private boolean openBatterySettings() {
        if (isBackgroundRestricted() && openAppDetails()) return true;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
                && start(new Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))) {
            return true;
        }
        return openAppDetails();
    }

    // ---------------------------------------------------------------- auto-start

    /** Vendor auto-start / background-start pages, most likely first, for this phone's maker. */
    private Intent[] autostartIntents() {
        String maker = (Build.MANUFACTURER + " " + Build.BRAND).toLowerCase(Locale.ROOT);
        if (maker.contains("xiaomi") || maker.contains("redmi") || maker.contains("poco")) {
            return new Intent[]{
                    component("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"),
                    component("com.miui.securitycenter", "com.miui.powercenter.PowerSettings"),
            };
        }
        if (maker.contains("oppo") || maker.contains("realme") || maker.contains("oneplus")) {
            return new Intent[]{
                    component("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity"),
                    component("com.coloros.safecenter", "com.coloros.safecenter.startupapp.StartupAppListActivity"),
                    component("com.oppo.safe", "com.oppo.safe.permission.startup.StartupAppListActivity"),
                    component("com.oneplus.security", "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity"),
                    component("com.coloros.oppoguardelf", "com.coloros.powermanager.fuelgaue.PowerUsageModelActivity"),
            };
        }
        if (maker.contains("vivo") || maker.contains("iqoo")) {
            return new Intent[]{
                    component("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"),
                    component("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager"),
                    component("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity"),
            };
        }
        if (maker.contains("huawei")) {
            return new Intent[]{
                    component("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
                    component("com.huawei.systemmanager", "com.huawei.systemmanager.optimize.process.ProtectActivity"),
            };
        }
        if (maker.contains("honor")) {
            return new Intent[]{
                    component("com.hihonor.systemmanager", "com.hihonor.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
                    component("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
            };
        }
        if (maker.contains("asus")) {
            Intent asus = component("com.asus.mobilemanager", "com.asus.mobilemanager.entry.FunctionActivity");
            asus.setData(Uri.parse("mobilemanager://function/entry/AutoStart"));
            return new Intent[]{asus, component("com.asus.mobilemanager", "com.asus.mobilemanager.autostart.AutoStartActivity")};
        }
        if (maker.contains("letv") || maker.contains("leeco")) {
            return new Intent[]{component("com.letv.android.letvsafe", "com.letv.android.letvsafe.AutobootManageActivity")};
        }
        if (maker.contains("nokia") || maker.contains("hmd")) {
            return new Intent[]{component("com.evenwell.powersaving.g3", "com.evenwell.powersaving.g3.exception.PowerSaverExceptionActivity")};
        }
        if (maker.contains("samsung")) {
            // No auto-start switch; "Never sleeping apps" lives on the battery page.
            return new Intent[]{
                    component("com.samsung.android.lool", "com.samsung.android.sm.battery.ui.BatteryActivity"),
                    component("com.samsung.android.lool", "com.samsung.android.sm.ui.battery.BatteryActivity"),
            };
        }
        return new Intent[0];
    }

    /** "oem" when a vendor page opened, "app" when only App info could, "none" otherwise. */
    private String openAutostartSettings() {
        for (Intent intent : autostartIntents()) {
            if (start(intent)) return "oem";
        }
        return openAppDetails() ? "app" : "none";
    }

    private static Intent component(String pkg, String cls) {
        Intent intent = new Intent();
        intent.setComponent(new ComponentName(pkg, cls));
        return intent;
    }

    // ------------------------------------------------------------- settings pages

    private boolean openNotificationSettings() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent intent = new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS);
            intent.putExtra(Settings.EXTRA_APP_PACKAGE, context.getPackageName());
            if (start(intent)) return true;
        }
        return openAppDetails();
    }

    private boolean openAppDetails() {
        Intent intent = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", context.getPackageName(), null));
        return start(intent);
    }

    /** Starts [intent] from the activity when there is one; false when nothing can open it. */
    private boolean start(Intent intent) {
        Activity a = activity;
        try {
            if (a != null) {
                a.startActivity(intent);
            } else {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                context.startActivity(intent);
            }
            return true;
        } catch (ActivityNotFoundException | SecurityException e) {
            return false;
        } catch (Exception e) {
            Log.w(TAG, "could not open " + intent, e);
            return false;
        }
    }

    // --------------------------------------------------------------- lock screen

    /** Shows the app's window over the lock screen (and wakes the screen) while [on]. */
    @SuppressWarnings("deprecation")
    private boolean setShowWhenLocked(boolean on) {
        final Activity a = activity;
        if (a == null) return false;
        a.runOnUiThread(() -> {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                a.setShowWhenLocked(on);
                a.setTurnScreenOn(on);
            } else {
                int flags = WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED
                        | WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON;
                if (on) a.getWindow().addFlags(flags);
                else a.getWindow().clearFlags(flags);
            }
        });
        return true;
    }
}
