package local.scrcpy.secure;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Intent;
import android.os.IBinder;
import android.os.SystemClock;

import java.io.Closeable;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.util.ArrayList;
import java.util.Enumeration;
import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.RejectedExecutionException;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocket;
import local.scrcpy.common.PairStore;

/** A user-started, visible mutual TLS bridge with exactly one fixed destination. */
public final class LinkService extends Service {
    public static volatile String status = "未启动";
    public static volatile boolean running = false;
    private static final int PORT = 38673;
    private static final int NOTICE = 38673;
    private static final String CHANNEL = "secure-link-v1";
    private static final String STOP = "local.scrcpy.secure.STOP";
    private static final int LIMIT = 5;
    private final Set<Peer> peers = new HashSet<>();
    private final ExecutorService workers = Executors.newFixedThreadPool(2 * LIMIT);
    private volatile boolean ended;
    private volatile ServerSocket listener;
    private NotificationManager manager;
    private Thread supervisor;
    private String trustedMac;
    private String last = "";

    @Override public IBinder onBind(Intent intent) { return null; }

    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent == null || STOP.equals(intent.getAction()) || ended) {
            shutdown("已停止");
            stopSelf();
            return START_NOT_STICKY;
        }
        if (supervisor != null) return START_NOT_STICKY;
        trustedMac = PairStore.trustedTLS(getNoBackupFilesDir());
        if (trustedMac == null) {
            shutdown("请先通过 USB 在日曜中配对");
            stopSelf();
            return START_NOT_STICKY;
        }
        manager = getSystemService(NotificationManager.class);
        try {
            manager.createNotificationChannel(new NotificationChannel(CHANNEL,
                    "月涵 · 加密连接", NotificationManager.IMPORTANCE_LOW));
            if (!visible()) {
                shutdown("请先允许本应用显示通知");
                stopSelf();
                return START_NOT_STICKY;
            }
            startForeground(NOTICE, notice("正在启动加密连接…"));
            running = true;
            status = "正在启动加密连接…";
            supervisor = new Thread(this::serve, "MirrorLink");
            supervisor.start();
        } catch (RuntimeException failed) {
            shutdown("启动失败，请检查通知权限");
            stopSelf();
        }
        return START_NOT_STICKY;
    }

    private boolean visible() {
        NotificationChannel c = manager.getNotificationChannel(CHANNEL);
        return manager.areNotificationsEnabled() && c != null
                && c.getImportance() != NotificationManager.IMPORTANCE_NONE;
    }

    private Notification notice(String text) {
        int flags = PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE;
        PendingIntent open = PendingIntent.getActivity(this, 1,
                new Intent(this,MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),flags);
        PendingIntent stop = PendingIntent.getService(this, 2,
                new Intent(this,LinkService.class).setAction(STOP),flags);
        return new Notification.Builder(this, CHANNEL)
                .setSmallIcon(R.drawable.moon_status)
                .setContentTitle("月涵 · 加密连接已开启")
                .setContentText(text).setContentIntent(open)
                .setCategory(Notification.CATEGORY_SERVICE)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setShowWhen(false).setOngoing(true).setOnlyAlertOnce(true)
                .addAction(new Notification.Action.Builder(
                        android.R.drawable.ic_media_pause,"停止服务",stop).build()).build();
    }

    private synchronized void update(String text) {
        if (ended || text.equals(last)) return;
        manager.notify(NOTICE, notice(text));
        last = status = text;
    }

    private static InetAddress address() {
        try {
            NetworkInterface wifi = NetworkInterface.getByName("wlan0");
            if (wifi == null || !wifi.isUp()) return null;
            Enumeration<InetAddress> addresses = wifi.getInetAddresses();
            while (addresses.hasMoreElements()) {
                InetAddress ip = addresses.nextElement();
                if (ip instanceof Inet4Address && ip.isSiteLocalAddress()) return ip;
            }
        } catch (Exception unavailable) { /* Wait for a private Wi-Fi address. */ }
        return null;
    }

    private void serve() {
        try {
            final SSLContext context = TunnelIdentity.context(trustedMac);
            while (!ended) {
                if (!visible()) { shutdown("请先允许本应用显示通知"); stopSelf(); return; }
                InetAddress ip = address();
                if (ip == null) {
                    update("等待连接到私有 Wi-Fi");
                    Thread.sleep(2000);
                    continue;
                }
                try (ServerSocket server = new ServerSocket()) {
                    listener = server;
                    server.setReuseAddress(true);
                    server.bind(new InetSocketAddress(ip,PORT), LIMIT);
                    server.setSoTimeout(1500);
                    long checkAt = 0;
                    while (!ended) {
                        long now = SystemClock.elapsedRealtime();
                        if (now >= checkAt) {
                            if (!ip.equals(address()) || !visible()) break;
                            int active = review(now);
                            update(active > 0 ? "已连接配对的 Mac · TLS 1.3"
                                    : "等待配对的 Mac · " + ip.getHostAddress() + ":" + PORT);
                            checkAt = now + 1200;
                        }
                        try {
                            Socket raw = server.accept();
                            accept(raw,context,ip);
                        } catch (SocketTimeoutException ignored) { /* Recheck network and peers. */ }
                    }
                } catch (java.io.IOException busy) {
                    update("暂时无法监听加密端口，正在重试");
                    if (!ended) Thread.sleep(2500);
                } finally {
                    listener = null;
                    dropAll();
                }
            }
        } catch (Exception failure) {
            if (!ended) { shutdown("加密服务无法启动，请检查设备证书与时间"); stopSelf(); }
        }
    }

    private synchronized void accept(Socket raw, SSLContext context, InetAddress ip) {
        if (ended || peers.size() >= LIMIT || !raw.getInetAddress().isSiteLocalAddress()) {
            close(raw);
            return;
        }
        Peer peer = new Peer(raw);
        peers.add(peer);
        try { workers.execute(() -> peer.relay(context,ip)); }
        catch (RejectedExecutionException stopped) { peer.finish(); }
    }

    private synchronized int review(long now) {
        int active = 0;
        for (Peer peer : new ArrayList<>(peers)) {
            if ((!peer.connected && now - peer.start > 9_000L)
                    || (peer.outbound > 0 && now - peer.outbound > 35_000L)
                    || (peer.inbound > 0 && now - peer.inbound > 35_000L)) peer.finish();
            else if (peer.connected) active++;
        }
        return active;
    }

    private synchronized void dropAll() {
        for (Peer peer : new ArrayList<>(peers)) peer.finish();
    }

    private synchronized void shutdown(String text) {
        if (ended) return;
        ended = true;
        running = false;
        status = text;
        close(listener);
        dropAll();
        workers.shutdownNow();
        if (supervisor != null) supervisor.interrupt();
        stopForeground(STOP_FOREGROUND_REMOVE);
    }

    @Override public void onDestroy() { shutdown("已停止"); super.onDestroy(); }

    private static void close(Closeable socket) {
        if (socket != null) try { socket.close(); } catch (Exception ignored) {}
    }

    private final class Peer {
        final long start = SystemClock.elapsedRealtime();
        final Socket raw;
        final Socket local = new Socket();
        volatile boolean connected;
        volatile long outbound, inbound;
        Peer(Socket raw) { this.raw = raw; }
        void finish() {
            synchronized (LinkService.this) { peers.remove(this); }
            close(raw);
            close(local);
        }

        void relay(SSLContext context, InetAddress ip) {
            try {
                raw.setTcpNoDelay(true);
                raw.setKeepAlive(true);
                raw.setSoTimeout(6000);
                try (SSLSocket tls = (SSLSocket) context.getSocketFactory()
                        .createSocket(raw, raw.getInetAddress().getHostAddress(),raw.getPort(), true)) {
                    tls.setUseClientMode(false);
                    tls.setEnabledProtocols(new String[]{"TLSv1.3"});
                    tls.setNeedClientAuth(true);
                    tls.setSoTimeout(6000);
                    tls.startHandshake();
                    TunnelIdentity.checkSession(tls, trustedMac);
                    if (ended || !ip.equals(address()) || !visible() || raw.isClosed()) return;
                    tls.setSoTimeout(0);
                    local.setTcpNoDelay(true);
                    local.connect(new InetSocketAddress("127.0.0.1",5555),1600);
                    connected = true;
                    workers.execute(() -> pump(local,tls,true));
                    pump(tls,local,false);
                }
            } catch (Exception ignored) { /* Reject without reporting remote data. */ }
            finally { finish(); }
        }

        void pump(Socket source, Socket destination, boolean out) {
            try {
                InputStream input = source.getInputStream();
                OutputStream output = destination.getOutputStream();
                byte[] block = new byte[16 * 1024];
                int size;
                while (!ended && (size = input.read(block)) != -1) {
                    if (out) outbound = SystemClock.elapsedRealtime();
                    else inbound = SystemClock.elapsedRealtime();
                    output.write(block,0,size);
                    if (out) outbound = 0;
                    else inbound = 0;
                }
            } catch (Exception ignored) { /* No reconnect or replay. */ }
            finally { finish(); }
        }
    }
}
