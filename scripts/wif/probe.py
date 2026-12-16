"""Local interactive issuer for a temporary TestFlight probe. No network or disk I/O."""
import base64
import json
import re
import secrets
import time

import qrcode
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import padding, rsa

ISSUER = "https://wif-test.digiloglab.com"
SUBJECT = "struis-testflight-probe"
AUDIENCE = "https://api.openai.com/v1"


def encode(data):
    return base64.urlsafe_b64encode(data).decode().rstrip("=")


def segment(obj):
    return encode(json.dumps(obj, separators=(",", ":")).encode())


class Issuer:
    def __init__(self):
        self.key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        self.kid = secrets.token_hex(12)

    def jwks(self):
        numbers = self.key.public_key().public_numbers()
        return {"keys": [{"kty": "RSA", "use": "sig", "alg": "RS256", "kid": self.kid,
                          "n": encode(numbers.n.to_bytes(256, "big")), "e": "AQAB"}]}

    def issue(self, provider, account, model):
        if not all(re.fullmatch(r"[A-Za-z0-9_.-]{1,128}", value) for value in (provider, account, model)):
            raise ValueError("IDかモデル名を確認してください。")
        now = int(time.time())
        head = segment({"kid": self.kid, "alg": "RS256", "typ": "JWT"})
        body = segment({"iss": ISSUER, "aud": AUDIENCE, "sub": SUBJECT,
                        "iat": now, "exp": now + 300, "jti": secrets.token_hex(12)})
        signing_input = f"{head}.{body}".encode()
        sig = self.key.sign(signing_input, padding.PKCS1v15(), hashes.SHA256())
        return json.dumps(dict(provider=provider, account=account, model=model,
                               jwt=f"{head}.{body}.{encode(sig)}"), separators=(",", ":"))


def matrix(ticket):
    qr = qrcode.QRCode(error_correction=qrcode.constants.ERROR_CORRECT_M, border=4)
    qr.add_data(ticket)
    return qr.get_matrix()


def main():
    import tkinter as tk

    issuer = Issuer()
    root = tk.Tk()
    root.title("Struis TestFlight • WIF")
    tk.Label(root, text=f"Issuer  {ISSUER}\nAudience  {AUDIENCE}\nSubject  {SUBJECT}\n公開鍵（JWKS）").pack()
    public = tk.Text(root, height=7, width=72)
    public.insert("1.0", json.dumps(issuer.jwks()))
    public.configure(state="disabled")
    public.pack()
    fields = []
    for label in ("Identity provider ID", "Service account ID", "Model"):
        row = tk.Frame(root)
        row.pack(fill="x")
        tk.Label(row, text=label, width=22).pack(side="left")
        field = tk.Entry(row, width=46)
        field.pack(side="left")
        fields.append(field)
    status = tk.StringVar()
    tk.Label(root, textvariable=status).pack()

    def display():
        try:
            pixels = matrix(issuer.issue(*(f.get().strip() for f in fields)))
        except ValueError as error:
            status.set(str(error))
            return
        status.set("有効期限内は再利用できます。画面を共有しないでください。")
        view = tk.Toplevel(root)
        view.title("5分間有効 • 撮影・保存・共有禁止")
        size = min(7, (view.winfo_screenheight()-130)//len(pixels), (view.winfo_screenwidth()-50)//len(pixels))
        canvas = tk.Canvas(view, width=size*len(pixels), height=size*len(pixels), bg="white")
        canvas.pack()
        for y, row in enumerate(pixels):
            for x, dark in enumerate(row):
                if dark:
                    canvas.create_rectangle(x*size, y*size, (x+1)*size, (y+1)*size, fill="black", outline="")
        view.after(295000, view.destroy)
        view.grab_set()

    tk.Button(root, text="5分間の検証用QRコードを表示する", command=display).pack()
    root.mainloop()


if __name__ == "__main__":
    main()
