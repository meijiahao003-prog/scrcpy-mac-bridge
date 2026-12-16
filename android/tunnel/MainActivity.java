package local.scrcpy.secure;

import android.app.Activity;
import android.app.NotificationManager;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.*;
import android.provider.Settings;
import android.view.View;
import android.widget.*;
import local.scrcpy.common.PairStore;

public final class MainActivity extends Activity {
    private final Handler handler = new Handler(Looper.getMainLooper());
    private static final int INK=0xff1e2550, MUTED=0xff505973, ACCENT=0xff304bc1;
    private static final String NOTICES="local.scrcpy.phone";
    private NotificationEntry notices;
    private TextView state, details;
    private Button toggle;
    private boolean starting;
    private String problem;
    private final Runnable update=new Runnable() {
        public void run() { paint(); handler.postDelayed(this,1200); }
    };
    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        int bg=0xfff2f5ff;
        getWindow().setStatusBarColor(bg);
        getWindow().setNavigationBarColor(bg);
        ScrollView scroll=new ScrollView(this);
        scroll.setSystemUiVisibility(View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
        scroll.setFitsSystemWindows(true);
        scroll.setBackgroundColor(bg);
        LinearLayout body=column(20);
        scroll.addView(body);
        LinearLayout mast=new LinearLayout(this);
        mast.setOrientation(LinearLayout.HORIZONTAL);
        mast.setGravity(android.view.Gravity.CENTER_VERTICAL);
        android.widget.ImageView mark=new android.widget.ImageView(this);
        mark.setImageResource(R.mipmap.ic_launcher);
        mark.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        LinearLayout.LayoutParams dims=new LinearLayout.LayoutParams(dp(54),dp(54));
        dims.setMarginEnd(dp(13));
        mast.addView(mark,dims);
        text(mast,"月涵",27,INK,true,0);
        add(body,mast,10);
        text(body,"连接 Mac 上的「日曜」",16,MUTED,false,8);
        LinearLayout card=column(18);
        card.setBackground(round(0xffffffff,18));
        add(body,card,22);
        state=text(card,"",19,ACCENT,true,0);
        details=text(card,"",15,MUTED,false,7);
        toggle=button(card,"启动加密连接",true);
        toggle.setOnClickListener(v->{
            problem=null;
            if (LinkService.running) {
                stopService(new Intent(this,LinkService.class)); handler.postDelayed(this::paint,350);
            } else startChecked();
        });
        text(body,"功能管理",17,INK,true,22);
        LinearLayout panel=column(4);
        panel.setBackground(round(0xffffffff,18));
        add(body,panel,9);
        notices=new NotificationEntry(panel);
        button(body,"连接状态通知设置",false).setOnClickListener(v->notificationSettings());
        text(body,"连接与隐私",17,INK,true,22);
        text(body,"请让手机与 Mac 连入同一可信 Wi-Fi。首次配对时，等日曜显示加密 Wi-Fi 双向验证成功再拔线。若重启手机或系统结束服务，请在这里重新启动。",15,MUTED,false,7);
        text(body,"在上方「通知同步」中管理「月涵通知」的使用权。它独立运行，没有联网权限，系统应用管理中会单独显示。",15,MUTED,false,8);
        text(body,"停止加密连接不会关闭原有的 ADB 5555 端口。离开可信网络前，请从日曜菜单关闭无线调试。",15,0xff854a14,false,10);
        setContentView(scroll);
    }
    private final class NotificationEntry {
        final LinearLayout row;
        final ImageView icon;
        final TextView caption;
        NotificationEntry(LinearLayout parent) {
            row=new LinearLayout(MainActivity.this);
            row.setGravity(android.view.Gravity.CENTER_VERTICAL);
            row.setPadding(dp(13),dp(15),dp(13),dp(15));
            android.util.TypedValue style=new android.util.TypedValue();
            if(getTheme().resolveAttribute(android.R.attr.selectableItemBackground,style,true))
                row.setBackgroundResource(style.resourceId);
            row.setFocusable(true);
            icon=new ImageView(MainActivity.this);
            row.addView(icon,new LinearLayout.LayoutParams(dp(41),dp(41)));
            LinearLayout label=column(0);
            LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(0,-2,1);
            lp.setMarginStart(dp(12)); lp.setMarginEnd(dp(8));
            row.addView(label,lp);
            text(label,"通知同步",17,INK,true,0);
            caption=text(label,"",14,MUTED,false,4);
            TextView arrow=new TextView(MainActivity.this);
            arrow.setText("›"); arrow.setTextSize(25); arrow.setTextColor(MUTED);
            arrow.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            row.addView(arrow);
            row.setOnClickListener(v->open());
            add(parent,row,0);
        }
        boolean refresh() {
            PackageManager pm=getPackageManager();
            String issue=null;
            icon.setImageResource(R.mipmap.ic_launcher);
            try {
                ApplicationInfo info=pm.getApplicationInfo(NOTICES,0);
                if(pm.checkSignatures(getPackageName(),NOTICES)!=PackageManager.SIGNATURE_MATCH)
                    issue="签名不匹配，无法打开";
                else if(!info.enabled) issue="组件已停用，请检查系统设置";
                else icon.setImageDrawable(info.loadIcon(pm));
            } catch(PackageManager.NameNotFoundException e) { issue="未安装配套组件"; }
            catch(RuntimeException e) { issue="暂时无法核实组件"; }
            caption.setText(issue==null ? "管理通知使用权，发送测试提醒" : issue);
            caption.setTextColor(issue==null ? MUTED : 0xff8b5114);
            row.setContentDescription("通知同步，"+caption.getText());
            return issue==null;
        }
        void open() {
            if(!refresh()){ toast(caption.getText().toString()); return; }
            try { startActivity(new Intent().setClassName(NOTICES,NOTICES+".MainActivity")); }
            catch(RuntimeException e) { toast("无法打开通知管理，请检查「月涵通知」"); }
        }
    }
    private void toast(String msg) { Toast.makeText(this,msg,Toast.LENGTH_SHORT).show(); }
    private void notificationSettings() {
        try { startActivity(new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE,getPackageName())); }
        catch (RuntimeException e) { toast("请在系统设置中允许月涵显示连接状态通知"); }
    }
    private void startChecked() {
        if (PairStore.trustedTLS(getNoBackupFilesDir()) == null) { paint(); return; }
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{android.Manifest.permission.POST_NOTIFICATIONS},1); return;
        }
        if (!getSystemService(NotificationManager.class).areNotificationsEnabled()) {
            problem="请在「连接状态通知设置」中允许通知，返回后再点启动。";
            paint();
            notificationSettings();
            return;
        }
        try {
            startForegroundService(new Intent(this,LinkService.class));
            starting=true;
            toggle.setEnabled(false);
            handler.postDelayed(()->{ starting=false; paint(); },900);
        } catch (RuntimeException e) { problem="系统暂时不允许启动，请保持应用在前台重试。"; paint(); }
    }
    @Override public void onRequestPermissionsResult(int id,String[] permissions,int[] grants) {
        super.onRequestPermissionsResult(id,permissions,grants);
        if(id==1 && grants.length>0 && grants[0]==PackageManager.PERMISSION_GRANTED) startChecked();
        else { problem="请允许本应用显示连接状态通知。"; paint(); }
    }
    @Override protected void onResume(){
        super.onResume();
        notices.refresh();
        handler.post(update);
    }
    @Override protected void onPause(){handler.removeCallbacks(update); super.onPause();}
    private void paint(){
        boolean on=LinkService.running;
        boolean paired=on || PairStore.trustedTLS(getNoBackupFilesDir())!=null;
        toggle.setEnabled(paired && !starting);
        toggle.setAlpha(paired ? 1f : .45f);
        if (!paired) {
            state.setText("等待 USB 配对");
            state.setTextColor(0xff8b5114);
            details.setText("用 USB 数据线连接 Mac，在「日曜」中完成配对。只授权你信任的电脑。配对后，回到这里启动加密连接。");
            return;
        }
        state.setText(on ? "加密服务已开启" : "加密服务未启动");
        state.setTextColor(on ? ACCENT : 0xff8b5114);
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
        Button b=new Button(this);b.setText(s);b.setAllCaps(false);b.setTextSize(16);b.setTextColor(main?0xffffffff:ACCENT);
        b.setBackground(round(main?ACCENT:0xffe5ebff,12));b.setMinHeight(dp(50));add(l,b,14);return b;
    }
}
