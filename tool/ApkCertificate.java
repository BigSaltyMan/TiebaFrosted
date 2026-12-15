import com.android.apksig.ApkVerifier;
import java.io.File;
import java.security.MessageDigest;
import java.util.HexFormat;

// Use the SDK verifier directly so localized CLI output cannot alter the check.
public final class ApkCertificate {
    public static void main(String[] args) throws Exception {
        var result = new ApkVerifier.Builder(new File(args[0])).build().verify();
        if (!result.isVerified()) {
            throw new SecurityException("APK verification failed: " + result.getErrors());
        }
        var signers = result.getSignerCertificates();
        if (signers.size() != 1) {
            throw new SecurityException("Expected one APK signer, got " + signers.size());
        }
        var sha256 = MessageDigest.getInstance("SHA-256");
        System.out.println(HexFormat.of().formatHex(sha256.digest(signers.get(0).getEncoded())));
    }
}
