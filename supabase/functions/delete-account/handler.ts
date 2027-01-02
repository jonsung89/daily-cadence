// The steps of deleting an account. `index.ts` says what it does and why.

import { type AppleKey, disconnectApple } from "./apple.ts";
import { deleteAllFiles } from "./files.ts";

const BUCKETS = ["note-media", "note-backgrounds", "profile-images"] as const;

// deno-lint-ignore no-explicit-any
type Client = any;

export interface Setup {
  /// Acts as the caller.
  userClient: (authHeader: string) => Client;
  /// Acts as the service role.
  adminClient: () => Client;
  /// Missing until the key is saved with the project.
  appleKey?: AppleKey;
  fetch?: typeof fetch;
}

export async function deleteAccount(req: Request, setup: Setup): Promise<Response> {
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return json({ error: "Missing Authorization header" }, 401);

  // The caller's own token says who is asking. The service role can't.
  const userClient = setup.userClient(authHeader);
  const { data: userData, error: userError } = await userClient.auth.getUser();
  if (userError || !userData?.user) return json({ error: "Invalid session" }, 401);
  const user = userData.user;

  // 1. Apple, while nothing is gone yet, so the person can try again. Apps up
  //    to build 10 send no code, and neither does someone who chose to go on
  //    without this step. Their account is deleted all the same.
  const code = await appleCode(req);
  if (code) {
    try {
      if (!setup.appleKey) throw new Error("the Apple key isn't set");
      const apple = (user.identities ?? []).find((identity: { provider: string }) => identity.provider === "apple");
      const appleUserId = apple?.identity_data?.sub;
      if (!appleUserId) throw new Error("the account has no Apple sign-in");
      await disconnectApple(setup.appleKey, code, appleUserId, setup.fetch);
    } catch (error) {
      console.error(`disconnecting Apple: ${message(error)}`);
      return json({ error: "Apple sign-in wasn't disconnected", code: "apple_not_disconnected" }, 502);
    }
  }

  // 2. Notes, through the user's own session: the policies let them delete
  //    their notes, and only theirs.
  const { error: notesError } = await userClient.from("notes").delete().eq("user_id", user.id);
  if (notesError) return json({ error: `deleting notes failed: ${notesError.message}` }, 500);

  // 3. Files. The account stays if any of them does.
  const admin = setup.adminClient();
  const removed: Record<string, number> = {};
  try {
    for (const bucket of BUCKETS) removed[bucket] = await deleteAllFiles(admin, bucket, user.id);
  } catch (error) {
    console.error(message(error));
    return json({ error: message(error), removed }, 500);
  }

  // 4. The account, which takes the rest of the rows with it.
  const { error: deleteError } = await admin.auth.admin.deleteUser(user.id);
  if (deleteError) return json({ error: `auth delete failed: ${deleteError.message}`, removed }, 500);

  // 5. Another phone may have finished an upload in the meantime.
  for (const bucket of BUCKETS) {
    try {
      removed[bucket] += await deleteAllFiles(admin, bucket, user.id);
    } catch (error) {
      console.error(`last look: ${message(error)}`);
    }
  }
  return json({ ok: true, removed });
}

async function appleCode(req: Request): Promise<string | undefined> {
  const body = await req.json().catch(() => undefined);
  const code = body?.apple_code;
  return typeof code === "string" && code.length > 0 ? code : undefined;
}

function message(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}
