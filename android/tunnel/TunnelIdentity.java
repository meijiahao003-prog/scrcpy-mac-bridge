package local.scrcpy.secure;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;

import java.math.BigInteger;
import java.net.Socket;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.security.Principal;
import java.security.PrivateKey;
import java.security.SecureRandom;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.security.spec.ECGenParameterSpec;
import java.util.Date;
import javax.net.ssl.KeyManager;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLEngine;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509ExtendedKeyManager;
import javax.net.ssl.X509TrustManager;
import javax.security.auth.x500.X500Principal;
import local.scrcpy.common.PairStore;

/** The phone key stays in Android Keystore. Enrollment exports only the DER digest. */
public final class TunnelIdentity {
    private static final String ALIAS = "local.scrcpy.secure.server.v2";
    private static final String KS = "AndroidKeyStore";
    private TunnelIdentity() {}

    private static synchronized KeyStore.PrivateKeyEntry identity() throws Exception {
        KeyStore store = KeyStore.getInstance(KS);
        store.load(null);
        if (!store.containsAlias(ALIAS)) {
            long now = System.currentTimeMillis();
            KeyPairGenerator gen = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, KS);
            gen.initialize(new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN | KeyProperties.PURPOSE_VERIFY)
                .setAlgorithmParameterSpec(new ECGenParameterSpec("secp256r1"))
                // Conscrypt computes the TLS transcript hash before delegating the
                // ECDSA signature. SHA-256 is also needed for the self-signed leaf.
                .setDigests(KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_NONE)
                .setCertificateSerialNumber(new BigInteger(127, new SecureRandom()).add(BigInteger.ONE))
                .setCertificateSubject(new X500Principal("CN=Local Mirror Phone"))
                .setCertificateNotBefore(new Date(now - 86_400_000L))
                .setCertificateNotAfter(new Date(now + 3650L * 86_400_000L))
                .build());
            gen.generateKeyPair();
        }
        KeyStore.PrivateKeyEntry entry = (KeyStore.PrivateKeyEntry) store.getEntry(ALIAS, null);
        X509Certificate leaf = (X509Certificate) entry.getCertificate();
        leaf.checkValidity();
        leaf.verify(leaf.getPublicKey());
        return entry;
    }

    private static String sha256(X509Certificate certificate) throws Exception {
        byte[] value = MessageDigest.getInstance("SHA-256").digest(certificate.getEncoded());
        final String digits = "0123456789abcdef";
        StringBuilder result = new StringBuilder(64);
        for (byte b : value) result.append(digits.charAt((b >>> 4) & 15)).append(digits.charAt(b & 15));
        return result.toString();
    }

    public static String pin() {
        try { return sha256((X509Certificate) identity().getCertificate()); }
        catch (Exception failure) { return ""; }
    }

    private static void verifyMac(X509Certificate leaf, String digest) throws CertificateException {
        if (leaf == null) throw new CertificateException();
        try {
            leaf.checkValidity();
            if (!sha256(leaf).equals(digest)) throw new CertificateException();
        } catch (Exception rejected) { throw new CertificateException(); }
    }

    static void checkSession(SSLSocket socket, String digest) throws Exception {
        if (!"TLSv1.3".equals(socket.getSession().getProtocol())) throw new CertificateException();
        verifyMac((X509Certificate) socket.getSession().getPeerCertificates()[0], digest);
    }

    static SSLContext context(String digest) throws Exception {
        if (!PairStore.validDigest(digest)) throw new CertificateException();
        KeyStore.PrivateKeyEntry entry = identity();
        X509Certificate leaf = (X509Certificate) entry.getCertificate();
        X509ExtendedKeyManager km = new X509ExtendedKeyManager() {
            private String choose(String type) { return "EC".equals(type) ? ALIAS : null; }
            @Override public String chooseServerAlias(String type, Principal[] issuers, Socket s) { return choose(type); }
            @Override public String chooseEngineServerAlias(String type, Principal[] issuers, SSLEngine e) { return choose(type); }
            @Override public String[] getServerAliases(String type, Principal[] issuers) {
                return choose(type) == null ? null : new String[]{ ALIAS };
            }
            @Override public String[] getClientAliases(String type, Principal[] issuers) { return null; }
            @Override public String chooseClientAlias(String[] types, Principal[] issuers, Socket s) { return null; }
            @Override public X509Certificate[] getCertificateChain(String alias) {
                return ALIAS.equals(alias) ? new X509Certificate[]{ leaf } : null;
            }
            @Override public PrivateKey getPrivateKey(String alias) {
                return ALIAS.equals(alias) ? entry.getPrivateKey() : null;
            }
        };
        X509TrustManager tm = new X509TrustManager() {
            @Override public void checkClientTrusted(X509Certificate[] chain, String authType) throws CertificateException {
                if (chain == null || chain.length == 0) throw new CertificateException();
                verifyMac(chain[0], digest);
            }
            @Override public void checkServerTrusted(X509Certificate[] chain, String authType) throws CertificateException {
                throw new CertificateException();
            }
            @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
        };
        SSLContext ctx = SSLContext.getInstance("TLSv1.3");
        ctx.init(new KeyManager[]{km}, new TrustManager[]{tm}, null);
        return ctx;
    }
}
