package local.scrcpy.phone;

import android.app.*;
import android.content.*;
import android.os.Bundle;
import android.view.Gravity;
import android.widget.TextView;

/** A local, app-owned sample destination, with no real contacts or messages. */
public final class DemoActivity extends Activity {
    static boolean post(Context context) {
        NotificationManager manager = context.getSystemService(NotificationManager.class);
        if (!manager.areNotificationsEnabled()) {
            android.util.Log.i("MirrorSample","notifications_disabled");
            return false;
        }
        String channel="sample-v1";
        manager.createNotificationChannel(new NotificationChannel(channel,"本机跳转测试", NotificationManager.IMPORTANCE_DEFAULT));
        Intent target = new Intent(context,DemoActivity.class).addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent open = PendingIntent.getActivity(context,741,target,PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        Notification n = new Notification.Builder(context,channel)
                .setSmallIcon(android.R.drawable.ic_dialog_email)
                .setCategory(Notification.CATEGORY_MESSAGE)
                .setContentTitle("跳转测试 · 示例会话")
                .setContentText("请点这条 Mac 提醒，验证投屏和会话跳转。")
                .setTimeoutAfter(120000L).setAutoCancel(true).setContentIntent(open).build();
        manager.notify("mirror_notify_check_chat",741,n);
        android.util.Log.i("MirrorSample","sample_posted");
        return true;
    }
    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        if (state == null) dismissSample();
        TextView text = new TextView(this);
        text.setGravity(Gravity.CENTER);
        text.setTextSize(20);
        text.setPadding(36,36,36,36);
        text.setTextColor(0xff0b504a);
        text.setBackgroundColor(0xfff2f7f6);
        text.setText("已打开示例会话\n\n这条测试仅在本机运行。\n没有向联系人发送消息。");
        setContentView(text);
    }
    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        // Android may reuse this task on subsequent taps without invoking onCreate.
        dismissSample();
    }
    private void dismissSample() {
        getSystemService(NotificationManager.class).cancel("mirror_notify_check_chat",741);
    }
}
