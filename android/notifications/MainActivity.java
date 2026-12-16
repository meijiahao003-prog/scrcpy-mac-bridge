package local.scrcpy.phone;

import android.app.Activity;
import android.app.NotificationManager;
import android.content.ActivityNotFoundException;
import android.content.ComponentName;
import android.content.Intent;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;
import local.scrcpy.common.PairStore;

public final class MainActivity extends Activity {
    private static final int INK = 0xff1e2550, MUTED = 0xff505973, ACCENT = 0xff304bc1;
    private ComponentName listener;
    private TextView state;
    private Button manage, test;
    private boolean granted;
    private final Runnable pairingCheck = this::refresh;

    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        listener = new ComponentName(this, PhoneService.class);
        ScrollView page = new ScrollView(this);
        page.setBackgroundColor(0xfff2f5ff);
        page.setFitsSystemWindows(true);
        page.setSystemUiVisibility(View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
                | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
        getWindow().setStatusBarColor(0xfff2f5ff);
        getWindow().setNavigationBarColor(0xfff2f5ff);

        LinearLayout body = column(20);
        page.addView(body);
        TextView back=text(body,"‹  返回月涵",16,ACCENT,true,0);
        back.setMinHeight(dp(48));
        back.setGravity(android.view.Gravity.CENTER_VERTICAL);
        back.setFocusable(true);
        back.setOnClickListener(v->finish());
        LinearLayout mast=new LinearLayout(this);
        mast.setOrientation(LinearLayout.HORIZONTAL);
        mast.setGravity(android.view.Gravity.CENTER_VERTICAL);
        android.widget.ImageView mark=new android.widget.ImageView(this);
        mark.setImageResource(R.mipmap.ic_launcher);
        mark.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        LinearLayout.LayoutParams dims=new LinearLayout.LayoutParams(dp(54),dp(54));
        dims.setMarginEnd(dp(13));
        mast.addView(mark,dims);
        text(mast,"通知同步",27,INK,true,0);
        add(body,mast,10);
        text(body, "在 Mac 的「日曜」接收提醒，点击后打开对应页面。", 16, MUTED, false, 6);
        LinearLayout card = column(18);
        card.setBackground(round(0xffffffff, 20));
        add(body, card, 24);
        state = text(card, "", 19, ACCENT, true, 0);
        state.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        text(card, "在系统设置中选择「月涵通知」，允许读取通知后返回这里。", 15, MUTED, false, 8);
        manage = button(card, "打开通知使用权设置", true);
        manage.setOnClickListener(v -> openSettings());
        test = button(card, "向 Mac 发送测试提醒", false);
        test.setOnClickListener(v -> sendSample());
        text(body, "点击通知会打开哪里？", 17, INK, true, 24);
        text(body, "使用原应用提供的通知入口。有些应用只打开消息列表。锁屏时请在手机上验证，助手不读取密码。", 15, MUTED, false, 8);
        text(body, "哪些内容会显示？", 17, INK, true, 24);
        text(body, "系统授权后，助手可以读取手机通知。Mac 助手在前台或后台开启同步时，助手通过本机调试连接向 Mac 发送应用名、发送人和消息预览。应用隐藏的正文无法显示。", 15, MUTED, false, 8);
        text(body, "助手不申请联网权限，不保存通知历史。预览可能出现在 Mac 锁定屏幕和通知中心，请留意隐私。", 15, MUTED, false, 10);
        text(body, "如何关闭？", 17, INK, true, 22);
        text(body, "在 Mac 菜单栏点日曜的手机图标，取消「同步手机通知」即可暂停。要撤销手机授权，请点上方设置按钮，关闭「月涵通知」的通知使用权。", 15, MUTED, false, 8);
        setContentView(page);
    }

    @Override protected void onResume() {
        super.onResume();
        refresh();
    }

    @Override protected void onPause() {
        state.removeCallbacks(pairingCheck);
        super.onPause();
    }

    private void refresh() {
        granted = getSystemService(NotificationManager.class).isNotificationListenerAccessGranted(listener);
        boolean paired = PairStore.trustedNotifications(getNoBackupFilesDir()) != null;
        manage.setEnabled(granted || paired);
        manage.setAlpha(granted || paired ? 1f : .45f);
        manage.setText(granted ? "管理通知使用权" : "打开通知使用权设置");
        test.setEnabled(granted && paired);
        test.setAlpha(granted && paired ? 1f : .45f);
        if (!paired) {
            state.setText("请先在日曜中通过 USB 配对");
            state.setTextColor(0xff9b5112);
            state.postDelayed(pairingCheck, 1200);
            return;
        }
        state.setText(granted ? "已允许读取通知" : "等待通知使用权");
        state.setTextColor(granted ? ACCENT : 0xff9b5112);
    }

    private void openSettings() {
        if (Build.VERSION.SDK_INT >= 30 && launch(new Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, listener.flattenToString()))) return;
        if (launch(new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))) return;
        Toast.makeText(this, "请在手机设置中搜索「通知使用权」或「通知访问权限」。", Toast.LENGTH_LONG).show();
        launch(new Intent(Settings.ACTION_SETTINGS));
    }

    private boolean launch(Intent intent) {
        try { startActivity(intent); return true; }
        catch (ActivityNotFoundException | SecurityException e) { return false; }
    }

    private void sendSample() {
        if (!granted) return;
        test.setEnabled(false);
        new Thread(() -> {
            boolean posted = false;
            try { posted = DemoActivity.post(this); } catch (RuntimeException ignored) {}
            final boolean sent = posted || PhoneChannel.sendTest();
            runOnUiThread(() -> {
                if (isFinishing() || isDestroyed()) return;
                test.setEnabled(granted);
                Toast.makeText(this, sent ? "已提交测试提醒，请查看 Mac 通知中心。"
                        : "请先打开 Mac 投屏，开启「同步手机通知」后再试。", Toast.LENGTH_LONG).show();
            });
        }, "notice-test").start();
    }

    private int dp(int value) { return Math.round(getResources().getDisplayMetrics().density * value); }
    private LinearLayout column(int inset) {
        LinearLayout c = new LinearLayout(this);
        c.setOrientation(LinearLayout.VERTICAL);
        int p = dp(inset);
        c.setPadding(p,p,p,p);
        return c;
    }
    private GradientDrawable round(int color, int radius) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(color);
        d.setCornerRadius(dp(radius));
        return d;
    }
    private void add(LinearLayout parent, View view, int top) {
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, -2);
        params.topMargin = dp(top);
        parent.addView(view, params);
    }
    private TextView text(LinearLayout parent, String value, int size, int color, boolean bold, int top) {
        TextView t = new TextView(this);
        t.setText(value);
        t.setTextSize(size);
        t.setTextColor(color);
        if (bold) t.setTypeface(Typeface.DEFAULT_BOLD);
        t.setLineSpacing(0, 1.12f);
        add(parent, t, top);
        return t;
    }
    private Button button(LinearLayout parent, String label, boolean filled) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        b.setTextSize(16);
        b.setTextColor(filled ? 0xffffffff : ACCENT);
        b.setBackground(round(filled ? ACCENT : 0xffe5ebff, 12));
        b.setMinHeight(dp(50));
        b.setPadding(dp(12),dp(10),dp(12),dp(10));
        add(parent, b, filled ? 18 : 10);
        return b;
    }
}
