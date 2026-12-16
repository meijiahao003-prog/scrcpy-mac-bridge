package local.scrcpy.phone;

import android.app.Activity;
import android.app.KeyguardManager;
import android.app.PendingIntent;
import android.os.Build;
import android.os.Process;
import android.os.SystemClock;
import android.service.notification.StatusBarNotification;

import java.security.SecureRandom;
import java.util.LinkedHashMap;

/** In-memory capabilities for original notification taps. No notification text or fill-in intents. */
final class TapRegistry {
    private static final SecureRandom random = new SecureRandom();
    private static final String HEX = "0123456789abcdef";
    private static final LinkedHashMap<String, Entry> entries = new LinkedHashMap<>();
    private static PhoneService service;

    private static final class Entry {
        final String key, pkg;
        final long postTime, expires;
        final PendingIntent target;

        Entry(StatusBarNotification sbn, PendingIntent target) {
            key = sbn.getKey();
            pkg = sbn.getPackageName();
            postTime = sbn.getPostTime();
            expires = SystemClock.elapsedRealtime() + 600_000L;
            this.target = target;
        }
    }

    static synchronized void attach(PhoneService listener) {
        entries.clear();
        service = listener;
    }

    static synchronized void detach(PhoneService listener) {
        if (service == listener) {
            entries.clear();
            service = null;
        }
    }

    static synchronized void revoke(String key) {
        entries.values().removeIf(e -> e.key.equals(key));
    }

    private static PendingIntent target(StatusBarNotification sbn) {
        if (Build.VERSION.SDK_INT < 31 || sbn == null || sbn.getNotification() == null
                || !Process.myUserHandle().equals(sbn.getUser())) return null;
        PendingIntent p = sbn.getNotification().contentIntent;
        if (p == null || !p.isActivity() || !sbn.getUser().equals(p.getCreatorUserHandle())
                || p.getCreatorUid() != sbn.getUid() || !sbn.getPackageName().equals(p.getCreatorPackage())) {
            return null;
        }
        return p;
    }

    static synchronized String issue(PhoneService listener, StatusBarNotification sbn) {
        if (service != listener) return "";
        PendingIntent p;
        try { p = target(sbn); } catch (RuntimeException ignored) { return ""; }
        if (p == null) return "";
        long now = SystemClock.elapsedRealtime();
        entries.values().removeIf(e -> e.expires <= now);
        if (entries.size() >= 128) entries.remove(entries.keySet().iterator().next());
        byte[] bytes = new byte[16];
        random.nextBytes(bytes);
        StringBuilder id = new StringBuilder(32);
        for (byte b : bytes) id.append(HEX.charAt((b & 255) >>> 4)).append(HEX.charAt(b & 15));
        String token = id.toString();
        entries.put(token, new Entry(sbn, p));
        return token;
    }

    static synchronized boolean valid(String token) {
        if (service == null || token == null || token.length() != 32) return false;
        Entry e = entries.get(token);
        if (e == null) return false;
        if (e.expires > SystemClock.elapsedRealtime()) return true;
        entries.remove(token);
        return false;
    }

    static synchronized boolean open(String token, Activity owner) {
        if (!valid(token) || owner == null || owner.isFinishing() || owner.isDestroyed()
                || !owner.hasWindowFocus()) return false;
        try {
            KeyguardManager lock = owner.getSystemService(KeyguardManager.class);
            if (lock == null || lock.isKeyguardLocked() || lock.isDeviceLocked()) return false;
            Entry e = entries.remove(token);
            StatusBarNotification[] active = service.getActiveNotifications(new String[]{e.key});
            if (active == null || active.length != 1) return false;
            StatusBarNotification sbn = active[0];
            if (sbn == null || !e.key.equals(sbn.getKey()) || !e.pkg.equals(sbn.getPackageName())
                    || e.postTime != sbn.getPostTime() || !e.target.equals(target(sbn))
                    || e.expires <= SystemClock.elapsedRealtime() || !owner.hasWindowFocus()
                    || lock.isKeyguardLocked() || lock.isDeviceLocked()) return false;
            e.target.send();
            return true;
        } catch (PendingIntent.CanceledException | RuntimeException ignored) {
            return false;
        }
    }
}
