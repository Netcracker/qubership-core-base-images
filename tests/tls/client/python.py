import os
import ssl
from urllib.error import URLError
from urllib.request import urlopen

expect_untrusted = os.environ.get("EXPECT_UNTRUSTED") == "1"
try:
    with urlopen(os.environ["URL"], timeout=5) as response:
        assert response.status == 200
        assert response.read() == b"OK"
except URLError as error:
    # The verify codes of OpenSSL for a chain that no trusted CA signed: X509_V_ERR_SELF_SIGNED_CERT_IN_CHAIN (19),
    # X509_V_ERR_UNABLE_TO_GET_ISSUER_CERT_LOCALLY (20), and X509_V_ERR_UNABLE_TO_VERIFY_LEAF_SIGNATURE (21)
    if not expect_untrusted or not isinstance(error.reason, ssl.SSLCertVerificationError) \
            or error.reason.verify_code not in (19, 20, 21):
        raise
else:
    assert not expect_untrusted, "HTTPS succeeded before the CA was imported"
