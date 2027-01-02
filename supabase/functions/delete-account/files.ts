// Deletes everything a user has in Storage.

const PAGE = 1000;

// deno-lint-ignore no-explicit-any
type Client = any;

/// Deletes every file under `{userId}/` and returns how many. Throws when
/// Storage refuses, so the account is never deleted with files left behind:
/// without the account, nobody could find or remove them.
export async function deleteAllFiles(client: Client, bucket: string, userId: string): Promise<number> {
  return await deleteFolder(client, bucket, userId);
}

async function deleteFolder(client: Client, bucket: string, folder: string): Promise<number> {
  let total = 0;
  const folders = new Set<string>();
  // Storage lists one page at a time. What is listed gets deleted, so the
  // next page is at the top again. Folders stay listed while they hold
  // files, so those are skipped over.
  while (true) {
    const { data, error } = await client.storage.from(bucket)
      .list(folder, { limit: PAGE, offset: folders.size, sortBy: { column: "name", order: "asc" } });
    if (error) throw new Error(`listing ${bucket} failed: ${error.message}`);
    if (!data || data.length === 0) break;

    const entries = data as { id: string | null; name: string }[];
    // A folder is listed without an id.
    const files = entries.filter((entry) => entry.id !== null);
    const found = entries.filter((entry) => entry.id === null && !folders.has(entry.name));
    for (const entry of found) folders.add(entry.name);

    if (files.length > 0) {
      const { data: gone, error: removeError } = await client.storage.from(bucket)
        .remove(files.map((file) => `${folder}/${file.name}`));
      if (removeError) throw new Error(`deleting from ${bucket} failed: ${removeError.message}`);
      // Storage answers without an error when it deleted nothing.
      if (!gone || gone.length === 0) throw new Error(`deleting from ${bucket} removed nothing`);
      total += gone.length;
    } else if (found.length === 0) {
      break;
    }
  }
  for (const name of folders) total += await deleteFolder(client, bucket, `${folder}/${name}`);
  return total;
}
