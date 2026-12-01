import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import javax.net.ssl.SSLHandshakeException;

// Connects to URL with the default SSLContext of the JVM. With EXPECT_UNTRUSTED=1, the handshake must fail.
public class TlsClient {
    public static void main(String[] args) throws Exception {
        boolean expectUntrusted = "1".equals(System.getenv("EXPECT_UNTRUSTED"));
        HttpClient client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
        HttpRequest request = HttpRequest.newBuilder(URI.create(System.getenv("URL")))
                .timeout(Duration.ofSeconds(5)).build();
        try {
            HttpResponse<String> response = client.send(request, HttpResponse.BodyHandlers.ofString());
            if (expectUntrusted) {
                throw new AssertionError("HTTPS succeeded, while the CA must not be trusted");
            }
            if (response.statusCode() != 200 || !"OK".equals(response.body())) {
                throw new AssertionError("Unexpected response: " + response.statusCode() + " " + response.body());
            }
            System.out.println("Java: connection OK");
        } catch (SSLHandshakeException e) {
            if (!expectUntrusted) {
                throw e;
            }
            System.out.println("Java: rejected as expected: " + e.getMessage());
        }
    }
}
