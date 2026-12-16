package local.scrcpy.phone;

import android.content.Context;
import android.net.LocalServerSocket;
import android.net.LocalSocket;
import android.util.Base64;
import org.json.JSONObject;
import java.io.*;
import java.net.SocketTimeoutException;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.spec.*;
import java.util.concurrent.*;
import javax.crypto.*;
import javax.crypto.spec.*;
import local.scrcpy.common.PairStore;

final class PhoneChannel {
    private static final String ADDRESS = "local.scrcpy.phone.alerts.v1";
    private static volatile PhoneChannel active;
    private volatile LocalServerSocket server;
    private volatile LocalSocket client;
    private volatile BlockingQueue<String> events;

    synchronized void start(Context context) {
        active = this;
        pairingUpdated(context);
    }
    static void pairingUpdated(Context context) {
        PhoneChannel channel = active;
        if (channel != null) channel.open(context);
    }
    private synchronized void open(Context context) {
        if (active != this || server != null) return;
        PublicKey pinned = PairStore.trustedNotifications(context.getNoBackupFilesDir());
        if (pinned == null) return;
        try {
            LocalServerSocket s = new LocalServerSocket(ADDRESS);
            server = s;
            new Thread(() -> listen(s, pinned), "PhoneAlerts").start();
        } catch (IOException ignored) {}
    }
    synchronized void stop() {
        if (this == active) active = null;
        LocalServerSocket s = server;
        server = null;
        events = null;
        close(client);
        if (s != null) try { s.close(); } catch (IOException ignored) {}
    }
    private static void close(LocalSocket s) {
        if (s != null) try { s.close(); } catch (IOException ignored) {}
    }
    boolean connected() { return events != null; }

    private void listen(LocalServerSocket current, PublicKey pinned) {
        while (server == current) {
            LocalSocket socket = null;
            try {
                socket = current.accept();
                if (current != server) return;
                if (socket.getPeerCredentials().getUid() != 2000) continue;
                client = socket;
                socket.setSoTimeout(5000);
                serve(socket, current, pinned);
            } catch (Exception ignored) {
                // No event payloads or exception data are written to logs.
                if (socket == null) android.os.SystemClock.sleep(500);
            } finally {
                if (socket != null && socket == client) {
                    events = null;
                    client = null;
                }
                close(socket);
            }
        }
    }
    private static byte[] utf(String v) { return v.getBytes(StandardCharsets.UTF_8); }
    private static String b64(byte[] v) { return Base64.encodeToString(v,Base64.NO_WRAP); }
    private static byte[] mac(byte[] key, byte[] data) throws Exception {
        Mac h = Mac.getInstance("HmacSHA256");
        h.init(new SecretKeySpec(key,"HmacSHA256"));
        return h.doFinal(data);
    }
    private void serve(LocalSocket socket, LocalServerSocket source, PublicKey pinned) throws Exception {
        KeyPairGenerator gen = KeyPairGenerator.getInstance("EC");
        gen.initialize(new ECGenParameterSpec("secp256r1"));
        KeyPair ephemeral = gen.generateKeyPair();
        KeyAgreement dh = KeyAgreement.getInstance("ECDH");
        dh.init(ephemeral.getPrivate());
        dh.doPhase(pinned,true);
        byte[] key = mac(mac(utf("local.scrcpy.alerts.v1"),dh.generateSecret()), utf("notify\u0001"));
        byte[] hello = ephemeral.getPublic().getEncoded();
        OutputStream out = socket.getOutputStream();
        out.write(utf("HELLO "+b64(hello)+"\n"));
        out.flush();
        byte[] response = new byte[32];
        new DataInputStream(socket.getInputStream()).readFully(response);
        if (!MessageDigest.isEqual(mac(key,hello),response) || server != source) return;
        BlockingQueue<String> q = new ArrayBlockingQueue<>(32);
        events = q;
        try {
            String msg = "ready";
            while (server == source && client == socket) {
                Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
                cipher.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(key,"AES"));
                byte[] iv = cipher.getIV();
                if (iv.length != 12) return;
                byte[] ciphertext = cipher.doFinal(utf(msg));
                byte[] packet = new byte[12+ciphertext.length];
                System.arraycopy(iv,0,packet,0,12);
                System.arraycopy(ciphertext,0,packet,12,ciphertext.length);
                out.write(utf(b64(packet)+"\n"));
                out.flush();
                msg = q.poll(4,TimeUnit.SECONDS);
                if (msg == null) msg = "ping";
            }
        } finally { if (events == q) events = null; q.clear(); }
    }
    boolean send(String key,String pkg,String name,String sender,String body,boolean test,String route) {
        BlockingQueue<String> q = events;
        if (q == null) return false;
        try {
            JSONObject data = new JSONObject();
            data.put("key",b64(MessageDigest.getInstance("SHA-256").digest(utf(key))));
            data.put("app",name);
            data.put("sender",sender);
            data.put("body",body);
            data.put("test",test);
            if (!route.isEmpty()) data.put("route",route);
            return q.offer(data.toString());
        } catch (Exception ignored) { return false; }
    }
    static boolean sendTest() {
        PhoneChannel link = active;
        return link != null && link.send("self-test","local.scrcpy.phone","月涵通知","手机测试","手机与 Mac 已连接，通知预览可以使用。",true,"");
    }
}
