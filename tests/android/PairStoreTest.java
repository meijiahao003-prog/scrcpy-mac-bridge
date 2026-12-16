import local.scrcpy.common.PairStore;

import java.io.File;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.GeneralSecurityException;
import java.security.KeyPairGenerator;
import java.security.spec.ECGenParameterSpec;
import java.util.Arrays;
import java.util.Base64;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.FutureTask;

/** JDK-only enrollment checks. All records and keys are temporary. */
public final class PairStoreTest {
    private static int count;

    private static void require(boolean valid) {
        if (!valid) throw new AssertionError("Pairing check failed: " + (count + 1));
        count++;
    }

    private static String key(String name) throws GeneralSecurityException {
        KeyPairGenerator generator = KeyPairGenerator.getInstance("EC");
        generator.initialize(new ECGenParameterSpec(name));
        return Base64.getEncoder().encodeToString(generator.generateKeyPair().getPublic().getEncoded());
    }

    private static String digest(char digit) {
        char[] chars = new char[64];
        Arrays.fill(chars, digit);
        return new String(chars);
    }

    private static void rejectKey(File dir, String value) throws Exception {
        try {
            PairStore.bindNotifications(dir, value, false);
            throw new AssertionError("Accepted an invalid notification key");
        } catch (GeneralSecurityException | IllegalArgumentException expected) {
            require(PairStore.trustedNotifications(dir) == null);
        }
    }

    private static void run(File dir, String spki) throws Exception {
        String a = digest('a'), b = digest('b');
        String other = key("secp256r1");
        require(PairStore.trustedTLS(dir) == null);
        require(PairStore.trustedNotifications(dir) == null);
        for (String bad : new String[]{null, "", a.substring(1), digest('A'), digest('z'), a + "\n"}) {
            try {
                PairStore.bindTLS(dir, bad, false);
                throw new AssertionError("Accepted an invalid certificate digest");
            } catch (IllegalArgumentException expected) {
                require(PairStore.trustedTLS(dir) == null);
            }
        }
        byte[] invalidPoint = Base64.getDecoder().decode(spki);
        Arrays.fill(invalidPoint, invalidPoint.length - 64, invalidPoint.length, (byte) 0);
        for (String bad : new String[]{null, "", spki.substring(1), spki + "\n", key("secp384r1"),
                Base64.getEncoder().encodeToString(invalidPoint)}) rejectKey(dir, bad);

        require(PairStore.bindTLS(dir, a, true));
        require(PairStore.bindNotifications(dir, spki, true));
        require(dir.list().length == 0);
        require(PairStore.bindTLS(dir, a, false));
        require(PairStore.trustedNotifications(dir) == null);
        require(PairStore.bindNotifications(dir, spki, false));
        for (boolean checkOnly : new boolean[]{true, false}) {
            require(PairStore.bindTLS(dir, a, checkOnly));
            require(!PairStore.bindTLS(dir, b, checkOnly));
            require(PairStore.bindNotifications(dir, spki, checkOnly));
            require(!PairStore.bindNotifications(dir, other, checkOnly));
            require(a.equals(PairStore.trustedTLS(dir)));
            require(Arrays.equals(Base64.getDecoder().decode(spki), PairStore.trustedNotifications(dir).getEncoded()));
        }

        // Simulate an interrupted initial write. Do not release data or silently replace the original.
        for (File record : dir.listFiles()) Files.write(record.toPath(), new byte[0]);
        require(PairStore.trustedTLS(dir) == null);
        require(PairStore.trustedNotifications(dir) == null);
        require(!PairStore.bindTLS(dir, b, false));
        require(!PairStore.bindNotifications(dir, other, false));
        for (File record : dir.listFiles()) Files.delete(record.toPath());

        CountDownLatch gate = new CountDownLatch(1);
        FutureTask<Boolean> first = new FutureTask<>(() -> { gate.await(); return PairStore.bindTLS(dir, a, false); });
        FutureTask<Boolean> second = new FutureTask<>(() -> { gate.await(); return PairStore.bindTLS(dir, b, false); });
        new Thread(first).start();
        new Thread(second).start();
        gate.countDown();
        require(first.get() != second.get());
        require((first.get() ? a : b).equals(PairStore.trustedTLS(dir)));
    }

    public static void main(String[] args) throws Exception {
        Path tmp = Files.createTempDirectory("pair-store-");
        try {
            run(tmp.toFile(), args.length == 1 ? args[0] : key("secp256r1"));
            System.out.println("PairStore tests passed: " + count);
        } finally {
            for (File record : tmp.toFile().listFiles()) Files.delete(record.toPath());
            Files.delete(tmp);
        }
    }
}
