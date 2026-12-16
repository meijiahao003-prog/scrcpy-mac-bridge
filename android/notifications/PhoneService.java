package local.scrcpy.phone;

import android.app.Notification;
import android.app.NotificationManager;
import android.app.Person;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.os.Process;
import android.os.SystemClock;
import android.service.notification.NotificationListenerService;
import android.service.notification.StatusBarNotification;
import android.util.Base64;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** Forwards new posts only. Never fetch or replay active notifications on connection. */
public final class PhoneService extends NotificationListenerService {
    private final PhoneChannel channel = new PhoneChannel();
    private final LinkedHashMap<String, Long> recent = new LinkedHashMap<>();
    private static final long DUPLICATE_MS = 3500;

    @Override public void onListenerConnected() {
        recent.clear();
        TapRegistry.attach(this);
        channel.start(this);
    }

    @Override public void onListenerDisconnected() {
        TapRegistry.detach(this);
        channel.stop();
        recent.clear();
    }

    @Override public void onDestroy() {
        TapRegistry.detach(this);
        channel.stop();
        recent.clear();
        super.onDestroy();
    }

    @Override public void onNotificationRemoved(StatusBarNotification sbn, RankingMap ranks, int reason) {
        if (sbn != null) TapRegistry.revoke(sbn.getKey());
    }

    @Override public void onNotificationPosted(StatusBarNotification sbn, RankingMap ranks) {
        if (sbn == null || !Process.myUserHandle().equals(sbn.getUser())) return;
        // Even an update filtered out below invalidates the old click target.
        TapRegistry.revoke(sbn.getKey());
        if (!channel.connected()) return;
        try {
            forward(sbn, ranks);
        } catch (RuntimeException ignored) {
            // Discard malformed extras without logging the app's private payload.
        }
    }

    private void forward(StatusBarNotification sbn, RankingMap ranks) {
        Notification n = sbn.getNotification();
        if (n == null || n.extras == null || sbn.isOngoing()
                || (n.flags & (Notification.FLAG_FOREGROUND_SERVICE | Notification.FLAG_GROUP_SUMMARY)) != 0
                || Notification.CATEGORY_PROGRESS.equals(n.category)
                || Notification.CATEGORY_TRANSPORT.equals(n.category)
                || n.extras.containsKey(Notification.EXTRA_MEDIA_SESSION)) return;

        Bundle extras = n.extras;
        boolean messaging = extras.containsKey(Notification.EXTRA_MESSAGES);
        boolean message = messaging || Notification.CATEGORY_MESSAGE.equals(n.category)
                || Notification.CATEGORY_EMAIL.equals(n.category);
        String pkg = sbn.getPackageName();
        boolean test = ("com.android.shell".equals(pkg) || getPackageName().equals(pkg)) && sbn.getTag() != null
                && sbn.getTag().startsWith("mirror_notify_check_");
        if (!test && !message) {
            if (extras.getBoolean(Notification.EXTRA_PROGRESS_INDETERMINATE, false)
                    || extras.getInt(Notification.EXTRA_PROGRESS_MAX, 0) > 0) return;
            Ranking rank = new Ranking();
            if (ranks != null && ranks.getRanking(sbn.getKey(), rank)
                    && rank.getImportance() >= NotificationManager.IMPORTANCE_NONE
                    && rank.getImportance() < NotificationManager.IMPORTANCE_DEFAULT) return;
        }

        String sender = text(extras.getCharSequence(Notification.EXTRA_TITLE));
        String body = text(extras.getCharSequence(Notification.EXTRA_TEXT));
        String big = text(extras.getCharSequence(Notification.EXTRA_BIG_TEXT));
        if (body.isEmpty() || big.length() > body.length()) body = big;
        if (messaging) {
            try {
                Notification.Style style = Notification.Builder.recoverBuilder(this, n).getStyle();
                if (style instanceof Notification.MessagingStyle) {
                    List<Notification.MessagingStyle.Message> messages =
                            ((Notification.MessagingStyle) style).getMessages();
                    if (!messages.isEmpty()) {
                        Notification.MessagingStyle.Message latest = messages.get(messages.size() - 1);
                        Person person = latest.getSenderPerson();
                        String who = person == null ? "" : text(person.getName());
                        if (!who.isEmpty()) sender = who;
                        String line = text(latest.getText());
                        if (!line.isEmpty()) body = line;
                    }
                }
            } catch (RuntimeException ignored) {
                // Retain the title and preview supplied by the app.
            }
        }
        if (body.isEmpty()) {
            CharSequence[] lines = extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES);
            if (lines != null && lines.length > 0) body = text(lines[lines.length - 1]);
        }
        if (sender.isEmpty() && body.isEmpty()) return;
        if (duplicate(sbn.getKey(), sender, body)) return;
        String label = test ? "月涵通知" : appLabel(pkg);
        if (!channel.connected()) return;
        String route = TapRegistry.issue(this, sbn);
        if (!channel.send(sbn.getKey(), pkg, label, sender, body, test, route)) {
            TapRegistry.revoke(sbn.getKey());
        }
    }

    private String appLabel(String pkg) {
        try {
            PackageManager pm = getPackageManager();
            String label = text(pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)));
            if (!label.isEmpty()) return label;
        } catch (PackageManager.NameNotFoundException | RuntimeException ignored) {
            // Package visibility can restrict name lookup on Android 11 and later.
        }
        if ("com.tencent.mm".equals(pkg)) return "微信";
        if ("com.tencent.mobileqq".equals(pkg)) return "QQ";
        if ("com.android.mms".equals(pkg)) return "信息";
        if ("com.tencent.wework".equals(pkg)) return "企业微信";
        if ("com.alibaba.android.rimet".equals(pkg)) return "钉钉";
        if ("com.ss.android.lark".equals(pkg)) return "飞书";
        return pkg;
    }

    private static String text(CharSequence value) {
        if (value == null) return "";
        String s = value.toString().trim();
        int end = s.offsetByCodePoints(0, Math.min(200, s.codePointCount(0, s.length())));
        return s.substring(0, end);
    }

    private boolean duplicate(String key, String sender, String body) {
        String hash;
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            for (String field : new String[]{key, sender, body}) {
                md.update(field.getBytes(StandardCharsets.UTF_8));
                md.update((byte) 0);
            }
            hash = Base64.encodeToString(md.digest(), Base64.NO_WRAP);
        } catch (NoSuchAlgorithmException ignored) {
            return false;
        }
        long now = SystemClock.elapsedRealtime();
        Iterator<Map.Entry<String, Long>> it = recent.entrySet().iterator();
        while (it.hasNext()) {
            if (now - it.next().getValue() < DUPLICATE_MS) break;
            it.remove();
        }
        if (recent.containsKey(hash)) return true;
        if (recent.size() >= 128) recent.remove(recent.keySet().iterator().next());
        recent.put(hash, now);
        return false;
    }
}
