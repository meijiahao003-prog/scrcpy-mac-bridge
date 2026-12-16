package local.scrcpy.common;

import java.io.File;
import java.io.IOException;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.nio.file.FileAlreadyExistsException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.security.AlgorithmParameters;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.PublicKey;
import java.security.interfaces.ECPublicKey;
import java.security.spec.ECFieldFp;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.ECParameterSpec;
import java.security.spec.ECPoint;
import java.security.spec.EllipticCurve;
import java.security.spec.X509EncodedKeySpec;
import java.util.Arrays;
import java.util.Base64;

/** One public trust record per APK, in its own private no-backup directory. */
public final class PairStore {
    private static final String TLS = "paired-tls.sha256";
    private static final String NOTIFY = "paired-notify.spki";
    private PairStore() {}

    // A failed or interrupted write must never allow a different client to enroll.
    private static synchronized boolean bind(File dir, String name, String value, boolean checkOnly) throws IOException {
        Path path = dir.toPath().resolve(name);
        byte[] data = value.getBytes(StandardCharsets.US_ASCII);
        if (checkOnly) return Files.notExists(path) || Arrays.equals(data, Files.readAllBytes(path));
        try {
            Files.write(path, data, StandardOpenOption.WRITE, StandardOpenOption.CREATE_NEW,
                    StandardOpenOption.SYNC);
        } catch (FileAlreadyExistsException exists) {
            // The original record is immutable. Identical retries are safe.
        }
        return Arrays.equals(data, Files.readAllBytes(path));
    }

    public static boolean validDigest(String value) {
        return value != null && value.length() == 64 && value.matches("[0-9a-f]{64}");
    }

    public static boolean bindTLS(File dir, String value, boolean checkOnly) throws IOException {
        if (!validDigest(value)) throw new IllegalArgumentException();
        return bind(dir, TLS, value, checkOnly);
    }

    public static String trustedTLS(File dir) {
        try {
            String value = new String(Files.readAllBytes(dir.toPath().resolve(TLS)), StandardCharsets.US_ASCII);
            return validDigest(value) ? value : null;
        } catch (IOException | RuntimeException unavailable) { return null; }
    }

    private static PublicKey decode(String value) throws GeneralSecurityException {
        // CryptoKit emits a canonical uncompressed P-256 SubjectPublicKeyInfo.
        if (value == null || value.length() != 124) throw new GeneralSecurityException();
        byte[] der = Base64.getDecoder().decode(value);
        if (der.length != 91 || !value.equals(Base64.getEncoder().encodeToString(der)))
            throw new GeneralSecurityException();
        ECPublicKey key = (ECPublicKey) KeyFactory.getInstance("EC")
                .generatePublic(new X509EncodedKeySpec(der));
        AlgorithmParameters params = AlgorithmParameters.getInstance("EC");
        params.init(new ECGenParameterSpec("secp256r1"));
        ECParameterSpec p256 = params.getParameterSpec(ECParameterSpec.class);
        ECParameterSpec spec = key.getParams();
        if (!Arrays.equals(der, key.getEncoded()) || !spec.getCurve().equals(p256.getCurve())
                || !spec.getGenerator().equals(p256.getGenerator())
                || !spec.getOrder().equals(p256.getOrder()) || spec.getCofactor() != p256.getCofactor())
            throw new GeneralSecurityException();
        // Some providers accept an off-curve point until the first key agreement.
        ECPoint point = key.getW();
        if (ECPoint.POINT_INFINITY.equals(point)) throw new GeneralSecurityException();
        EllipticCurve curve = p256.getCurve();
        BigInteger mod = ((ECFieldFp) curve.getField()).getP();
        BigInteger x = point.getAffineX(), y = point.getAffineY();
        if (x.signum() < 0 || x.compareTo(mod) >= 0 || y.signum() < 0 || y.compareTo(mod) >= 0
                || !y.pow(2).mod(mod).equals(x.pow(3).add(curve.getA().multiply(x)).add(curve.getB()).mod(mod)))
            throw new GeneralSecurityException();
        return key;
    }

    public static boolean bindNotifications(File dir, String value, boolean checkOnly)
            throws IOException, GeneralSecurityException {
        decode(value);
        return bind(dir, NOTIFY, value, checkOnly);
    }

    public static PublicKey trustedNotifications(File dir) {
        try {
            return decode(new String(Files.readAllBytes(dir.toPath().resolve(NOTIFY)), StandardCharsets.US_ASCII));
        } catch (IOException | GeneralSecurityException | RuntimeException unavailable) { return null; }
    }
}
