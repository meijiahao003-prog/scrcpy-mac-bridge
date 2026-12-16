package local.scrcpy.secure;

import android.app.Activity;
import android.app.NotificationManager;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.*;
import android.provider.Settings;
import android.view.View;
import android.widget.*;

public final class MainActivity extends Activity {
    private final Handler handler = new Handler(Looper.getMainLooper());
    private static final int INK=0xff142e35, MUTED=0xff445e61, TEAL=0xff00665c;
    private TextView state, details;
    private Button toggle;
    private String problem;
    private final Runnable update=new Runnable() {
        public void run() { paint(); handler.postDelayed(this,1200); }
    };
    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        int bg=0xfff1f7f5;
        getWindow().setStatusBarColor(bg);
        getWindow().setNavigationBarColor(bg);
        ScrollView scroll=new ScrollView(this);
        scroll.setSystemUiVisibility(View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
        scroll.setFitsSystemWindows(true);
        scroll.setBackgroundColor(bg);
        LinearLayout body=column(20);
        scroll.addView(body);
        text(body,"投屏加密连接",28,INK,true,10);
        text(body,"让已绑定的 Mac 通过加密 Wi-Fi 连接投屏、收通知和使用键盘。",16,MUTED,false,8);
        LinearLayout card=column(18);
        card.setBackground(round(0xffffffff,18));
        add(body,card,22);
        state=text(card,"",19,TEAL,true,0);
        details=text(card,"",15,MUTED,false,7);
        toggle=button(card,"启动加密连接",true);
        toggle.setOnClickListener(v->{
            problem=null;
            if (LinkService.running) {
                stopService(new Intent(this,LinkService.class)); handler.postDelayed(this::paint,350);
            } else startChecked();
        });
        button(card,"通知显示设置",false).setOnClickListener(v->{
            try { startActivity(new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE,getPackageName())); }
            catch (RuntimeException ignored) {}
        });
        text(body,"如何连接",17,INK,true,22);
        text(body,"启动后保持这台手机与 Mac 处于同一可信 Wi-Fi。首次通过 USB 绑定后可拔线。请保留运行通知。若重启手机或系统结束服务，请回到此处重新启动。",15,MUTED,false,7);
        text(body,"隐私与访问",17,INK,true,20);
        text(body,"连接只转发给本机调试服务。此应用没有通知读取权限，不记录按键、画面或消息。收到通知的授权由单独的「投屏通知助手」管理。",15,MUTED,false,7);
        text(body,"本机原来的 ADB 5555 仍在局域网监听。停止加密连接不会关闭该端口。离开可信网络前可从 Mac 菜单关闭无线调试。",15,0xff854a14,false,10);
        button(body,"打开投屏通知助手",false).setOnClickListener(v->{
            try { startActivity(new Intent().setClassName("local.scrcpy.phone","local.scrcpy.phone.MainActivity")); }
            catch (RuntimeException ignored) { Toast.makeText(this,"请检查投屏通知助手是否已安装",Toast.LENGTH_SHORT).show(); }
        });
        setContentView(scroll);
    }
    private void startChecked() {
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{android.Manifest.permission.POST_NOTIFICATIONS},1); return;
        }
        if (!getSystemService(NotificationManager.class).areNotificationsEnabled()) {
            problem="请点下方「通知显示设置」允许通知，返回后再点启动。";
            paint();
            try { startActivity(new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE,getPackageName())); }
            catch (RuntimeException ignored) {}
            return;
        }
        try {
            startForegroundService(new Intent(this,LinkService.class));
            toggle.setEnabled(false);
            handler.postDelayed(()->{ toggle.setEnabled(true); paint(); },900);
        } catch (RuntimeException e) { problem="系统暂时不允许启动，请保持应用在前台重试。"; paint(); }
    }
    @Override public void onRequestPermissionsResult(int id,String[] permissions,int[] grants) {
        super.onRequestPermissionsResult(id,permissions,grants);
        if(id==1 && grants.length>0 && grants[0]==PackageManager.PERMISSION_GRANTED) startChecked();
        else { problem="请允许本应用显示连接状态通知。"; paint(); }
    }
    @Override protected void onResume(){super.onResume(); handler.post(update);}
    @Override protected void onPause(){handler.removeCallbacks(update); super.onPause();}
    private void paint(){
        boolean on=LinkService.running;
        state.setText(on ? "加密服务已开启" : "加密服务未启动");
        state.setTextColor(on ? TEAL : 0xff8b5114);
        details.setText(problem!=null ? problem : on ? LinkService.status : "仅接受证书匹配的 Mac 连接。启动后显示常驻通知。");
        toggle.setText(on ? "停止加密连接" : "启动加密连接");
    }
    private int dp(int x){return Math.round(x*getResources().getDisplayMetrics().density);}
    private LinearLayout column(int inset){LinearLayout col=new LinearLayout(this); col.setOrientation(LinearLayout.VERTICAL); int p=dp(inset); col.setPadding(p,p,p,p);return col;}
    private void add(LinearLayout parent,View v,int t){LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-1,-2);p.topMargin=dp(t);parent.addView(v,p);}
    private GradientDrawable round(int color,int r){GradientDrawable d=new GradientDrawable();d.setColor(color);d.setCornerRadius(dp(r));return d;}
    private TextView text(LinearLayout l,String s,int size,int color,boolean bold,int top) {
        TextView t=new TextView(this);t.setText(s);t.setTextSize(size);t.setTextColor(color);t.setLineSpacing(0,1.12f);
        if (bold)t.setTypeface(Typeface.DEFAULT,Typeface.BOLD);add(l,t,top);return t;
    }
    private Button button(LinearLayout l,String s,boolean main){
        Button b=new Button(this);b.setText(s);b.setAllCaps(false);b.setTextSize(16);b.setTextColor(main?0xffffffff:TEAL);
        b.setBackground(round(main?TEAL:0xffdcefea,12));b.setMinHeight(dp(50));add(l,b,14);return b;
    }
}
