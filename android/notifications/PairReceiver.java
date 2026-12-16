package local.scrcpy.phone;

import android.app.KeyguardManager;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.os.UserManager;
import local.scrcpy.common.PairStore;

/** An authorized shell supplies only the Mac notification public key. DUMP is enforced by the manifest. */
public final class PairReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context context, Intent intent) {
        if (!isOrderedBroadcast()) return;
        setResult(1, "unavailable", null);
        try {
            if (!"local.scrcpy.phone.PAIR".equals(intent.getAction())
                    || !new ComponentName(context, PairReceiver.class).equals(intent.getComponent())
                    || !context.getSystemService(UserManager.class).isSystemUser()) return;
            KeyguardManager lock = context.getSystemService(KeyguardManager.class);
            if (lock == null || lock.isDeviceLocked() || lock.isKeyguardLocked()) {
                setResult(3, "locked", null);
                return;
            }
            boolean check = intent.hasExtra("check") && intent.getBooleanExtra("check", true);
            if (!PairStore.bindNotifications(context.getNoBackupFilesDir(), intent.getStringExtra("notify"), check)) {
                setResult(2, "conflict", null);
                return;
            }
            if (!check) PhoneChannel.pairingUpdated(context);
            setResult(-1, "paired", null);
        } catch (Exception failure) { /* Keep the generic failure result. */ }
    }
}
