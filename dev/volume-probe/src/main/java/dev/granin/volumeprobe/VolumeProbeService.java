package dev.granin.volumeprobe;

import android.accessibilityservice.AccessibilityService;
import android.util.Log;
import android.view.KeyEvent;
import android.view.accessibility.AccessibilityEvent;

public final class VolumeProbeService extends AccessibilityService {
    private static final String TAG = "GraninVolumeProbe";

    @Override
    protected void onServiceConnected() {
        Log.i(TAG, "service connected");
    }

    @Override
    protected boolean onKeyEvent(KeyEvent event) {
        if (event.getKeyCode() != KeyEvent.KEYCODE_VOLUME_DOWN) {
            return false;
        }

        long elapsedMs = event.getEventTime() - event.getDownTime();
        if (event.getAction() == KeyEvent.ACTION_DOWN) {
            if (event.getRepeatCount() == 0) {
                Log.i(TAG, "down");
            } else {
                Log.i(TAG, "repeat count=" + event.getRepeatCount() + " elapsedMs=" + elapsedMs);
            }
        } else if (event.getAction() == KeyEvent.ACTION_UP) {
            Log.i(TAG, "up elapsedMs=" + elapsedMs + " canceled=" + event.isCanceled());
        }
        return false;
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent event) {
    }

    @Override
    public void onInterrupt() {
    }
}
