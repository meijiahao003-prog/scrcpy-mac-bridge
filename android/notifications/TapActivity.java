package local.scrcpy.phone;

import android.app.Activity;
import android.app.KeyguardManager;
import android.graphics.Color;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.widget.TextView;
import android.widget.Toast;

/** User-initiated bridge. The system owns all authentication, including cancellation. */
public final class TapActivity extends Activity {
    private final Handler main = new Handler(Looper.getMainLooper());
    private String token;
    private KeyguardManager lock;
    private boolean requesting, completed, resumed;
    private final Runnable proceed = this::advance;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        token = getIntent().getStringExtra("route");
        // Do not retain the token in recents or surface any chat data on the lock screen.
        getIntent().removeExtra("route");
        lock = getSystemService(KeyguardManager.class);
        if (lock == null || !TapRegistry.valid(token)) { unavailable(); return; }
        setShowWhenLocked(true);
        setTurnScreenOn(true);
        TextView v = new TextView(this);
        v.setGravity(Gravity.CENTER);
        v.setTextSize(18);
        v.setTextColor(Color.WHITE);
        v.setBackgroundColor(0xff132a30);
        v.setText(lock.isDeviceLocked() ? "请在手机上完成系统解锁\n解锁后自动打开通知" : "正在打开通知…");
        setContentView(v);
        main.postDelayed(() -> { if (!completed) { completed=true; finish(); } },60000);
    }
    @Override protected void onNewIntent(android.content.Intent intent) {
        super.onNewIntent(intent);
        token = intent.getStringExtra("route");
        intent.removeExtra("route");
        if (!TapRegistry.valid(token)) { unavailable(); return; }
        main.post(proceed);
    }
    @Override protected void onResume() { super.onResume(); resumed = true; main.post(proceed); }
    @Override protected void onPause() { resumed = false; super.onPause(); }
    @Override public void onWindowFocusChanged(boolean focus) {
        super.onWindowFocusChanged(focus);
        if (focus) main.post(proceed);
    }
    private void advance() {
        if (completed || isFinishing() || isDestroyed() || !resumed) return;
        if (!TapRegistry.valid(token)) { unavailable(); return; }
        if (!lock.isDeviceLocked() && !lock.isKeyguardLocked()) {
            if (!hasWindowFocus()) { main.removeCallbacks(proceed); main.postDelayed(proceed,180); return; }
            completed = true;
            if (!TapRegistry.open(token,this)) unavailable(); else finish();
            return;
        }
        if (requesting) return;
        requesting=true;
        lock.requestDismissKeyguard(this,new KeyguardManager.KeyguardDismissCallback() {
            @Override public void onDismissSucceeded() {
                main.postDelayed(proceed,200);
                main.postDelayed(proceed,800);
            }
            @Override public void onDismissError() { if (!completed) { completed=true; finish(); } }
            @Override public void onDismissCancelled() { if (!completed) { completed=true; finish(); } }
        });
    }
    private void unavailable() {
        completed = true;
        Toast.makeText(this,"通知已更新、已清除或已过期，请在手机上查看。",Toast.LENGTH_SHORT).show();
        finish();
    }
    @Override protected void onDestroy() {
        main.removeCallbacksAndMessages(null);
        super.onDestroy();
    }
}
