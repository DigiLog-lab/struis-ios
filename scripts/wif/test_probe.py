import base64
import json
import unittest

from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import padding, rsa

from probe import Issuer, matrix


def decode(s):
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


class ProbeTests(unittest.TestCase):
    def test_signature_and_expiry(self):
        issuer = Issuer()
        jwk, = issuer.jwks()["keys"]
        self.assertEqual(set(jwk), {"kid", "kty", "use", "alg", "n", "e"})
        key = rsa.RSAPublicNumbers(int.from_bytes(decode(jwk["e"]), "big"),
                                  int.from_bytes(decode(jwk["n"]), "big")).public_key()
        raw = issuer.issue("idp-1", "svc-2", "test")
        self.assertLessEqual(len(matrix(raw)), 185)
        head, body, sig = json.loads(raw)["jwt"].split(".")
        key.verify(decode(sig), f"{head}.{body}".encode(), padding.PKCS1v15(), hashes.SHA256())
        self.assertEqual(json.loads(decode(head))["kid"], jwk["kid"])
        claims = json.loads(decode(body))
        self.assertEqual(claims["exp"] - claims["iat"], 300)
        self.assertEqual(claims["sub"], "struis-testflight-probe")
        self.assertNotEqual(raw, issuer.issue("idp-1", "svc-2", "test"))

    def test_invalid_fields(self):
        with self.assertRaises(ValueError):
            Issuer().issue("https://example.invalid", "svc", "test")
