package com.habitoliving.shared;

import android.content.Context;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.media.Ringtone;
import android.media.RingtoneManager;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.os.VibratorManager;
import android.util.Log;

import androidx.annotation.NonNull;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Rings for an incoming call while the app's own call screen is open (CallRinger in Dart,
 * channel "habito/call_ringer"). Behaves like the phone's dialer:
 * - normal mode: the phone's default ringtone on the ring stream, looping, plus vibration;
 * - vibrate mode: vibration only;
 * - silent mode: nothing.
 * When the app is in the background or closed, flutter_callkit_incoming rings instead.
 *
 * Also hosts channel "habito/call_setup" (HabitoCallSetup): battery / auto-start checks and
 * settings pages for the first-run call setup screen, and showing the call over the lock screen.
 */
public class HabitoRingerPlugin implements FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private static final String TAG = "HabitoRinger";
    private static final long[] VIBRATION = {0, 1000, 1000};

    private MethodChannel channel;
    private Context context;
    private Ringtone ringtone;
    private Vibrator vibrator;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private Runnable loop;
    private MethodChannel setupChannel;
    private HabitoCallSetup setup;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "habito/call_ringer");
        channel.setMethodCallHandler(this);
        setup = new HabitoCallSetup(context);
        setupChannel = new MethodChannel(binding.getBinaryMessenger(), "habito/call_setup");
        setupChannel.setMethodCallHandler(setup);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        stop();
        channel.setMethodCallHandler(null);
        channel = null;
        if (setupChannel != null) setupChannel.setMethodCallHandler(null);
        setupChannel = null;
        setup = null;
        context = null;
    }

    // The background FCM engine has no activity; the setup channel then opens settings pages
    // with FLAG_ACTIVITY_NEW_TASK and cannot change the lock-screen flags.
    @Override
    public void onAttachedToActivity(@NonNull ActivityPluginBinding binding) {
        if (setup != null) setup.setActivity(binding.getActivity());
    }

    @Override
    public void onDetachedFromActivityForConfigChanges() {
        if (setup != null) setup.setActivity(null);
    }

    @Override
    public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding binding) {
        if (setup != null) setup.setActivity(binding.getActivity());
    }

    @Override
    public void onDetachedFromActivity() {
        if (setup != null) setup.setActivity(null);
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        switch (call.method) {
            case "start":
                start();
                result.success(null);
                break;
            case "stop":
                stop();
                result.success(null);
                break;
            default:
                result.notImplemented();
        }
    }

    private void start() {
        stop();
        if (context == null) return;
        AudioManager audio = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        int mode = audio == null ? AudioManager.RINGER_MODE_NORMAL : audio.getRingerMode();
        if (mode == AudioManager.RINGER_MODE_SILENT) return;
        if (mode == AudioManager.RINGER_MODE_NORMAL) playRingtone();
        vibrate();
    }

    private void playRingtone() {
        try {
            Uri uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE);
            ringtone = RingtoneManager.getRingtone(context, uri);
            if (ringtone == null) return;
            ringtone.setAudioAttributes(new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build());
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                ringtone.setLooping(true);
                ringtone.play();
            } else {
                ringtone.play();
                // No setLooping before Android 9: restart it when it finishes.
                loop = new Runnable() {
                    @Override
                    public void run() {
                        if (ringtone == null) return;
                        if (!ringtone.isPlaying()) ringtone.play();
                        handler.postDelayed(this, 1000);
                    }
                };
                handler.postDelayed(loop, 1000);
            }
        } catch (Exception e) {
            Log.w(TAG, "ringtone failed", e);
        }
    }

    @SuppressWarnings("deprecation")
    private void vibrate() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                VibratorManager manager = (VibratorManager) context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE);
                vibrator = manager == null ? null : manager.getDefaultVibrator();
            } else {
                vibrator = (Vibrator) context.getSystemService(Context.VIBRATOR_SERVICE);
            }
            if (vibrator == null || !vibrator.hasVibrator()) return;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createWaveform(VIBRATION, 0));
            } else {
                vibrator.vibrate(VIBRATION, 0);
            }
        } catch (Exception e) {
            Log.w(TAG, "vibration failed", e);
        }
    }

    private void stop() {
        if (loop != null) {
            handler.removeCallbacks(loop);
            loop = null;
        }
        if (ringtone != null) {
            try {
                ringtone.stop();
            } catch (Exception ignored) {
            }
            ringtone = null;
        }
        if (vibrator != null) {
            try {
                vibrator.cancel();
            } catch (Exception ignored) {
            }
            vibrator = null;
        }
    }
}
