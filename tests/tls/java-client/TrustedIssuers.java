import java.security.KeyStore;
import java.security.cert.X509Certificate;
import javax.net.ssl.TrustManager;
import javax.net.ssl.TrustManagerFactory;
import javax.net.ssl.X509TrustManager;

// Prints the subject of each CA that the default trust manager of the JVM trusts, one per line. The default trust
// manager reads the keystore the JVM picks: javax.net.ssl.trustStore, then jssecacerts, then cacerts.
public class TrustedIssuers {
    public static void main(String[] args) throws Exception {
        TrustManagerFactory factory = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
        factory.init((KeyStore) null);
        for (TrustManager manager : factory.getTrustManagers()) {
            if (manager instanceof X509TrustManager x509) {
                for (X509Certificate issuer : x509.getAcceptedIssuers()) {
                    System.out.println(issuer.getSubjectX500Principal().getName());
                }
            }
        }
    }
}
