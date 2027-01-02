// Supabase Edge Function: `delete-account`
//
// Deletes the caller's account and everything they stored (Apple Review
// Guideline 5.1.1(v)). The app calls it with
// `AppSupabase.client.functions.invoke("delete-account")`.
//
//   1. Ends the link with the person's Apple Account, when the app sends
//      `{ "apple_code": … }`.
//   2. Deletes their notes, as them. A note type they made can't be deleted
//      while a note has it (`notes.type_id` is ON DELETE RESTRICT), so step 4
//      would fail.
//   3. Deletes their files through the Storage API. Deleting the rows of
//      `storage.objects` would leave the files themselves.
//   4. Deletes the account. The other tables follow by ON DELETE CASCADE.
//
// A step that fails ends it there with the account still in place, and asking
// again picks up what is left.
//
// Needs these secrets for step 1: APPLE_TEAM_ID, APPLE_KEY_ID,
// APPLE_CLIENT_ID (the bundle id) and APPLE_PRIVATE_KEY (the .p8 file's text,
// from a key with Sign in with Apple turned on).

import { createClient } from "jsr:@supabase/supabase-js@2";
import { deleteAccount } from "./handler.ts";

const URL = Deno.env.get("SUPABASE_URL")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const auth = { persistSession: false, autoRefreshToken: false };

Deno.serve((req) =>
  deleteAccount(req, {
    userClient: (authHeader) =>
      createClient(URL, ANON_KEY, { global: { headers: { Authorization: authHeader } }, auth }),
    adminClient: () => createClient(URL, SERVICE_ROLE_KEY, { auth }),
    appleKey: appleKey(),
  })
);

function appleKey() {
  const teamId = Deno.env.get("APPLE_TEAM_ID");
  const keyId = Deno.env.get("APPLE_KEY_ID");
  const clientId = Deno.env.get("APPLE_CLIENT_ID");
  const privateKey = Deno.env.get("APPLE_PRIVATE_KEY");
  return teamId && keyId && clientId && privateKey ? { teamId, keyId, clientId, privateKey } : undefined;
}
