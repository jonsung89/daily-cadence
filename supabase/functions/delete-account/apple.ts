// Ends the link between someone's Apple Account and DailyCadence.
//
// Apple only takes a token, and we don't keep any. The app asks the person to
// confirm with Apple and sends the one-time code it gets (good for five
// minutes). The code buys a token and the token is revoked.
//
// https://developer.apple.com/documentation/signinwithapplerestapi/revoke-tokens

const APPLE = "https://appleid.apple.com";

export interface AppleKey {
  teamId: string;
  keyId: string;
  /// The app's bundle id.
  clientId: string;
  /// The whole .p8 file.
  privateKey: string;
}

/// Throws if the code isn't from `appleUserId` or Apple doesn't confirm.
export async function disconnectApple(
  key: AppleKey,
  code: string,
  appleUserId: string,
  send: typeof fetch = fetch,
): Promise<void> {
  const secret = await clientSecret(key);
  const common = { client_id: key.clientId, client_secret: secret };

  const answer = await post(send, "/auth/token", { ...common, code, grant_type: "authorization_code" });
  const tokens = await answer.json() as { refresh_token?: string; id_token?: string };
  if (!tokens.refresh_token || !tokens.id_token) throw new Error("Apple sent no token");
  // Straight from Apple over https, so the signature needs no check. The
  // phone can be signed in to another Apple Account than this one.
  if (subject(tokens.id_token) !== appleUserId) throw new Error("the code is for another Apple Account");

  await post(send, "/auth/revoke", {
    ...common,
    token: tokens.refresh_token,
    token_type_hint: "refresh_token",
  });
}

async function post(send: typeof fetch, path: string, form: Record<string, string>): Promise<Response> {
  const response = await send(APPLE + path, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(form).toString(),
    signal: AbortSignal.timeout(15_000),
  });
  if (!response.ok) {
    const reason = await response.json().then((body) => body?.error, () => undefined);
    throw new Error(`Apple ${path} answered ${response.status} ${reason ?? ""}`.trim());
  }
  return response;
}

/// https://developer.apple.com/documentation/accountorganizationaldatasharing/creating-a-client-secret
async function clientSecret(key: AppleKey): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const text = new TextEncoder();
  const unsigned = [
    { alg: "ES256", kid: key.keyId },
    { iss: key.teamId, iat: now, exp: now + 300, aud: APPLE, sub: key.clientId },
  ].map((part) => base64url(text.encode(JSON.stringify(part)))).join(".");

  const der = atob(key.privateKey.replace(/\\n/g, "\n").replace(/-----[^-]+-----/g, "").replace(/\s/g, ""));
  const signer = await crypto.subtle.importKey(
    "pkcs8",
    Uint8Array.from(der, (c) => c.charCodeAt(0)),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, signer, text.encode(unsigned));
  return `${unsigned}.${base64url(new Uint8Array(signature))}`;
}

function subject(idToken: string): string | undefined {
  const payload = idToken.split(".")[1] ?? "";
  return JSON.parse(atob(payload.replace(/-/g, "+").replace(/_/g, "/"))).sub;
}

function base64url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}
